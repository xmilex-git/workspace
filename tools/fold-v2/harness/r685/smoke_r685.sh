#!/bin/bash
# smoke_r685.sh <install or copy name> [E1 E2 E3 E5 E7 ...] — the concurrency-slot probes of map ticket #685.
# The server is started by setup.sh on 2 CPUs with max_request_concurrency=2 (E3: also max_request_worker=2).
# Prints OBS lines: a verdict per check (ok / FAIL) and the numbers behind it as INFO lines.
#   E1  6 statements that sleep 8 s on 2 slots: none waits for another to end (stall slots), slots go back to 2
#   E2  2 lock waiters hold both slots: a third statement runs while the lock is held (the daemon lends the slots)
#   E3  4 lock waiters and max_request_worker=2: the holder's commit and the waiters (develop: timeouts after ~180 s)
#   E5  4 PL/CSQL calls that spin in the PL server: the session's slot is released while it waits for the answer
#   E7  6 CPU-bound statements on 2 slots: INFO only (slots during and after)
R685=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r685
NAME=$1; shift; EXPS=${*:-E1 E2 E5}
case $NAME in /*) INST=$NAME; TAG=$(basename $(dirname $NAME))-$(basename $NAME);; *) INST=$R685/$NAME; TAG=$NAME;; esac
TAG=${TAGSUFFIX:+$TAGSUFFIX-}$TAG
. $R685/env.sh "$INST"
ms() { echo $(( $(date +%s%N) / 1000000 )); }
v() { if [ "$2" -$3 "$4" ]; then echo "OBS $1 ok"; else echo "OBS $1 FAIL"; fi; echo "INFO $1 value=$2 limit=$3 $4"; }
stat() { cubrid statdump $DB 2>/dev/null | /usr/bin/grep -E "Num_request_$1 " | tr -dc '0-9'; }
run() { local s=$(ms); csql -u dba $DB -c "$2" > $O/$1.out 2>&1; echo "$(( $(ms) - s )) $? $(/usr/bin/grep -c ERROR $O/$1.out)" > $O/$1.res; }
elapsed() { cut -d' ' -f1 $O/$1.res; }
errs() { cat $O/$1.res 2>/dev/null | cut -d' ' -f3; }
for EXP in $EXPS; do
  O=$R685/out-$TAG-$EXP; mkdir -p $O; rm -f $O/*.res $O/*.out
  run base "select 1"
  case $EXP in
  E1)
    for i in 1 2 3 4 5 6; do run s$i "select sleep(v+8) from t where id=2" & done
    sleep 2; run third "select 1"
    during=$(stat concurrency_total); busy=$(stat concurrency_busy)
    wait; sleep 3
    max=0; for i in 1 2 3 4 5 6; do e=$(elapsed s$i); [ $e -gt $max ] && max=$e; done
    v "E1 no sleeper waits for another" $max lt 9000
    v "E1 a new statement starts while all slots sleep" $(elapsed third) lt 1500
    v "E1 slots grew while they slept" $during ge 6
    v "E1 the sleepers hold slots" $busy ge 6
    v "E1 slots are back afterwards" $(stat concurrency_total) eq 2
    ;;
  E2)
    ( (echo "update t set v=v+1 where id=1;"; sleep 8; echo "commit;") | csql -u dba --no-auto-commit $DB > $O/holder.out 2>&1 ) &
    sleep 1
    run w1 "update t set v=v+1 where id=1" &
    run w2 "update t set v=v+1 where id=1" &
    sleep 2; run third "select count(*) from t"
    total=$(stat concurrency_total)
    wait
    v "E2 a statement runs while lock waiters hold every slot" $(elapsed third) lt 1500
    echo "INFO E2 slots_during=$total"
    v "E2 the waiters end without an error" $(( $(errs w1) + $(errs w2) )) eq 0
    ;;
  E3)
    T0=$(ms)
    ( (echo "update t set v=v+1 where id=1;"; sleep 5; echo "commit;") | csql -u dba --no-auto-commit $DB > $O/holder.out 2>&1; echo $(( $(ms) - T0 )) > $O/holder.ms ) &
    sleep 1
    for i in 1 2 3 4; do run w$i "update t set v=v+1 where id=1" & done
    wait
    n=0; for i in 1 2 3 4; do n=$(( n + $(errs w$i) )); done
    echo "INFO E3 holder_done_ms=$(cat $O/holder.ms) waiters_with_error=$n not_enough_threads_lines=$(cat $CUBRID/log/server/*.err 2>/dev/null | /usr/bin/grep -c 'not enough active threads')"
    ;;
  E5)
    csql -u dba $DB -c "create or replace function spin(n int) return int as x int := 0; begin for i in 1..n loop x := x + 1; end loop; return x; end;" > $O/create.out 2>&1
    for i in 1 2 3 4; do run p$i "select spin(300000000)" & done
    sleep 3; busy=$(stat concurrency_busy); total=$(stat concurrency_total); run third "select 1"
    wait
    n=0; for i in 1 2 3 4; do n=$(( n + $(errs p$i) )); done
    v "E5 a session waiting for the PL server holds no slot" $busy le 1
    echo "INFO E5 slots_during=$total"
    v "E5 a statement runs meanwhile" $(elapsed third) lt 1500
    v "E5 the calls end without an error" $n eq 0
    echo "INFO E5 call_ms=$(elapsed p1) $(elapsed p2) $(elapsed p3) $(elapsed p4)"
    ;;
  E7)
    for i in 1 2 3 4 5 6; do run c$i "with recursive c(n) as (select 1 union all select n+1 from c where n < 1500000) select count(*) from c" & done
    sleep 2; during=$(stat concurrency_total)
    wait; sleep 3
    echo "INFO E7 cpu_ms=$(for i in 1 2 3 4 5 6; do elapsed c$i; done | tr '\n' ' ') slots_during=$during slots_after=$(stat concurrency_total)"
    ;;
  esac
done
echo "INFO fingerprint $(sha256sum $CUBRID/lib/libcubrid.so.11.5 | cut -c1-12) asserts=$(cat $CUBRID/log/server/*.err 2>/dev/null | /usr/bin/grep -c -i 'assert')"
