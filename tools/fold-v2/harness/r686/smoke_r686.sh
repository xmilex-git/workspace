#!/bin/bash
# smoke_r686.sh <install> [W1 W2 S1 S2 ...] — the request-boundary probes of map ticket #686; the server is up
# (setup.sh). Prints OBS lines (ok / FAIL) and the numbers behind them as INFO lines.
#   W1  A: savepoint, update row 1, rollback to it, update row 2, hold 10 s. B waits on row 1: it goes on at the end
#       of A's second update (the deferred wake of the request end), not at A's commit
#   W2  B waited 4 s on A in one statement; its next statement waits on A with the whole lock timeout (6 s) again
#   W3  as W1, but A's second row write is the UPDATE of a PL/CSQL procedure that then spins for seconds: B goes on
#       at the end of that nested request, not at the end of A's statement
#   S1  statdump Num_network_requests grows by the statements of a session
#   H1  the private heap of a session's thread is as large after 10000 statements and one GROUP BY over 100000
#       rows of 200 bytes (which leaves 5668816 bytes when the request end does not clear it) as after one (gdb reads
#       hl_lea_heap_footprint of the heap SHOW THREADS names; not under use_system_malloc, which has no such heap)
#   S2  SHOW THREADS names the request of a running session and tells it from an idle one
H=/home/cubrid/dev/workspace/tools/fold-v2/harness/r686
INST=$1; shift; EXPS=${*:-W1 W2 W3 S1 S2 H1}
. $H/env.sh "$INST"
TAG=${TAGSUFFIX:+$TAGSUFFIX-}$TAG
ms() { echo $(( $(date +%s%N) / 1000000 )); }
v() { if [ "$2" -$3 "$4" ]; then echo "OBS $1 ok"; else echo "OBS $1 FAIL"; fi; echo "INFO $1 value=$2 limit=$3 $4"; }
nreq() { cubrid statdump $DB 2>/dev/null | /usr/bin/grep -E "Num_network_requests " | tr -dc '0-9'; }
reset() { csql -u dba $DB -c "update t set v=0" > /dev/null 2>&1; }
for EXP in $EXPS; do
  O=$R686/out-$TAG-$EXP; mkdir -p $O
  reset
  case $EXP in
  W1)
    ( (echo "savepoint sp1;"; echo "update t set v=v+1 where id=1;"; sleep 4; echo "rollback to savepoint sp1;"
       echo "update t set v=v+1 where id=2;"; sleep 10; echo "commit;") | csql -u dba --no-auto-commit $DB > $O/a.out 2>&1 ) &
    sleep 2
    s=$(ms); csql -u dba $DB -c "update t set v=v+10 where id=1" > $O/b.out 2>&1; e=$(( $(ms) - s ))
    wait
    v "W1 B goes on at the end of A's next row write" $e lt 6000
    v "W1 B updated the row" $(/usr/bin/grep -c -E '^1 row affected|1 row affected' $O/b.out) ge 1
    csql -u dba $DB -c "select id, v from t order by id" > $O/rows.out 2>&1
    echo "INFO W1 rows: $(/usr/bin/grep -E '^ +[0-9]+ +[0-9]+' $O/rows.out | tr -s ' ' | tr '\n' ';') errors a=$(/usr/bin/grep -c ERROR $O/a.out) b=$(/usr/bin/grep -c ERROR $O/b.out)"
    ;;
  W2)
    ( (echo "savepoint sp1;"; echo "update t set v=v+1 where id=1;"; sleep 5; echo "rollback to savepoint sp1;"
       echo "update t set v=v+1 where id=2;"; sleep 14; echo "commit;") | csql -u dba --no-auto-commit $DB > $O/a.out 2>&1 ) &
    sleep 1
    s=$(ms)
    (echo "set transaction lock timeout 6;"; echo "update t set v=v+10 where id=1;"; echo "update t set v=v+10 where id=2;"; echo "rollback;") \
      | csql -u dba --no-auto-commit $DB > $O/b.out 2>&1
    e=$(( $(ms) - s ))
    wait
    v "W2 the second statement waits the whole lock timeout" $e ge 9500
    v "W2 the second statement ends in a lock timeout" $(/usr/bin/grep -c -i -E 'timed out|timeout' $O/b.out) ge 1
    echo "INFO W2 b: $(/usr/bin/grep -E 'ERROR|affected' $O/b.out | cut -c1-110 | tr '\n' ';')"
    ;;
  W3)
    csql -u dba $DB -c "create or replace procedure r686_upd(n int) as x int := 0; begin update t set v=v+1 where id=2; for i in 1..n loop x := x + 1; end loop; end;" > $O/create.out 2>&1
    s0=$(ms); csql -u dba $DB -c "call r686_upd(${W3_SPIN:-400000000})" > $O/spin.out 2>&1; spin=$(( $(ms) - s0 )); reset
    ( (echo "savepoint sp1;"; echo "update t set v=v+1 where id=1;"; sleep 4; echo "rollback to savepoint sp1;"
       echo "call r686_upd(${W3_SPIN:-400000000});"; echo "commit;") | csql -u dba --no-auto-commit $DB > $O/a.out 2>&1 ) &
    sleep 2
    s=$(ms); csql -u dba $DB -c "update t set v=v+10 where id=1" > $O/b.out 2>&1; e=$(( $(ms) - s ))
    wait
    echo "INFO W3 the function alone takes ${spin} ms; B waited $e ms (2000 before A's rollback); errors a=$(/usr/bin/grep -c ERROR $O/a.out) b=$(/usr/bin/grep -c ERROR $O/b.out)"
    v "W3 the procedure runs long enough to tell" $spin ge 3000
    v "W3 B goes on at the end of the nested request" $(( e - 2000 )) lt $(( spin / 2 ))
    ;;
  H1)
    if /usr/bin/grep -q '^use_system_malloc=yes' $CUBRID/conf/cubrid.conf; then echo "INFO H1 skipped: use_system_malloc=yes"; continue; fi
    spid=$(for p in $(pgrep -u $USER -x cub_server); do tr '\0' '\n' < /proc/$p/environ | /usr/bin/grep -q "^CUBRID=$CUBRID\$" && echo $p; done | head -1)
    foot() { # the footprint of the private heap of the thread that runs transaction $1
      local h=$(csql -u dba $DB -c "show threads" 2>/dev/null | awk -v t=$1 '$4 == t {for (i = 5; i <= NF; i++) if ($i ~ /^.0x/) {gsub(/\x27/, "", $i); print $i; exit}}')
      gdb -p $spid -batch -ex "p (unsigned long) hl_lea_heap_footprint ($h)" 2>/dev/null | /usr/bin/grep -E '^\$1' | tr -dc '0-9\n' | sed 's/^1//'
    }
    ( (echo "select 'mark0';"; sleep 15
       for i in $(seq 1 ${H1_N:-10000}); do echo "select v from t where id = $(( i % 3 + 1 ));"; done
       echo "select count(*) from (select level l, lpad(cast(level as varchar), 200, 'x') s from db_root connect by level <= 100000) x group by mod(l, 1000) order by 1 limit 1;"
       echo "select 'mark1';"; sleep 20) | csql -u dba $DB > $O/session.out 2>&1 ) &
    for i in $(seq 1 30); do /usr/bin/grep -q mark0 $O/session.out && break; sleep 1; done
    sleep 2
    # the session connected first on a server just started: transaction 1
    tr=$(csql -u dba $DB -c "show threads" 2>/dev/null | awk '$4 == 1 && $5 == "\x27SERVER\x27" {print $4; exit}')
    f1=$(foot $tr)
    for i in $(seq 1 600); do /usr/bin/grep -q mark1 $O/session.out && break; sleep 1; done
    sleep 2; f2=$(foot $tr)
    wait
    echo "INFO H1 transaction $tr server pid $spid footprint after 1 statement $f1 after ${H1_N:-10000} more and a large GROUP BY $f2 statements done=$(/usr/bin/grep -c 'Result of SELECT' $O/session.out)"
    v "H1 the footprint was read" ${f1:-0} gt 0
    v "H1 the private heap did not grow" ${f2:-0} le ${f1:-0}
    ;;
  S1)
    # the counter moves only while a statdump watches
    cubrid statdump -i 1 -c $DB > $O/watch.out 2>&1 & wp=$!
    last() { /usr/bin/grep -E "Num_network_requests " $O/watch.out | tail -1 | tr -dc '0-9'; }
    sleep 3; n0=$(last); sleep 4; n1=$(last)
    for i in $(seq 1 20); do echo "select $i;"; done | csql -u dba $DB > $O/many.out 2>&1
    sleep 4; n2=$(last); kill $wp; wait $wp 2>/dev/null
    v "S1 the 20 statements of a session are 20 requests at least" $(( (n2 - n1) - (n1 - n0) )) ge 20
    echo "INFO S1 Num_network_requests idle $n0 $n1 after the session $n2"
    ;;
  S2)
    ( (echo "select 1;"; sleep 8) | csql -u dba $DB > $O/idle.out 2>&1 ) &
    ( csql -u dba $DB -c "select sleep(v+6) from t where id=1" > $O/run.out 2>&1 ) &
    sleep 3
    csql -u dba $DB -c "show threads" > $O/threads.out 2>&1
    wait
    # a thread of a user transaction (Tran_index > 0) with this status and request
    pairs() { awk -v st="'$1'" -v rq="$2" '$4 ~ /^[0-9]+$/ && $4 > 0 && $6 == st && $8 == rq' $O/threads.out | wc -l; }
    v "S2 the sleeping statement shows its request" $(pairs WAIT "'QM_QUERY_EXECUTE'") eq 1
    v "S2 the session that runs SHOW THREADS shows its request" $(pairs RUN "'QM_QUERY_EXECUTE'") eq 1
    v "S2 the idle session is not a running thread" $(pairs RUN NULL) eq 0
    echo "INFO S2 threads with a transaction: $(awk '$4 ~ /^[0-9]+$/ && $4 > 0 {print $5, $6, $7, $8}' $O/threads.out | sort | uniq -c | tr '\n' ';')"
    ;;
  esac
done
echo "INFO fingerprint $(sha256sum $CUBRID/lib/libcubrid.so.11.5 | cut -c1-12) asserts=$(cat $CUBRID/log/server/*.err 2>/dev/null | /usr/bin/grep -c -i 'assert') cores=$(ls $CUBRID_DATABASES/$DB/core* $CUBRID/core* 2>/dev/null | wc -l)"
