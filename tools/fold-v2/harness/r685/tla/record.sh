#!/bin/bash
# record.sh <scenario>...: runs of the instrumented build (~/optdebug/CUBRID-tla685) for SlotLendTrace. The server
# runs on one CPU (one core, one slot pool) with max_request_concurrency=1 and no PL server; every scenario's
# events are copied to tla/raw-<scenario>.log and renamed by names.py into docs/tla/CBRD-27430-slot/traces/.
#   lend     a lock waiter's slot is taken by the daemon, a third session runs, the waiter takes a slot back
#   sleep    three statements sleep on one slot: stall slots, then the shrink
#   kept     a lock wait shorter than the daemon's threshold: the slot is kept (tried until the event appears)
#   timeout  a lock wait that times out after the slot was taken, and one that times out with it
#   retry    three sessions run 8 short statements each on one slot: young waiters are woken without a slot
#   intr     (server restarted with CUBRID_TLA_NO_EXPAND=1) a waiting request's csql gets SIGINT
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r685; T=$R/tla
INST=$HOME/optdebug/CUBRID-tla685; OUT=/home/cubrid/dev/workspace/docs/tla/CBRD-27430-slot/traces
export R685TMP=/home/cubrid/.r685ttmp BASECONF=/home/cubrid/dev/workspace/.git_ignored_dir/conf/r685t.conf
export CUBRID_TLA_TRACE_FILE=$T/trace.log
mkdir -p $OUT
start() { EXTRA_CONF="stored_procedure=no" bash $R/setup.sh x $INST 34 1 4000 | tail -1; sleep 1; : > $CUBRID_TLA_TRACE_FILE; }
stop() { bash $R/stop.sh $INST | head -1; }
. $R/env.sh $INST
q() { csql -u dba $DB -c "$1" > $T/out-$2.txt 2>&1; }
holder() { (echo "update t set v=v+1 where id=1;"; sleep $1; echo "commit;") | csql -u dba --no-auto-commit $DB > $T/out-holder.txt 2>&1; }
save() { sleep 2; cp $CUBRID_TLA_TRACE_FILE $T/raw-$1.log; python3 $T/names.py $T/raw-$1.log > $OUT/$1.log && echo "saved $1: $(wc -l < $OUT/$1.log) events, $(cut -d' ' -f3 $OUT/$1.log | sort | uniq -c | tr -s ' ' | tr '\n' ';')"; : > $CUBRID_TLA_TRACE_FILE; }
for sc in "$@"; do
  case $sc in
  lend) start
    holder 3 & sleep 1; q "update t set v=v+1 where id=1" b & sleep 1; q "select 1" c; wait; save lend; stop ;;
  sleep) start
    for i in 1 2 3; do q "select sleep(v+2) from t where id=2" s$i & done; wait; save sleep; stop ;;
  kept) start
    for n in $(seq 1 12); do echo "update t set v=v+1 where id=1;"; done > $T/upd.sql
    csql -u dba $DB -i $T/upd.sql > $T/out-k1.txt 2>&1 & csql -u dba $DB -i $T/upd.sql > $T/out-k2.txt 2>&1; wait
    save kept; stop ;;
  timeout) EXTRA_CONF="stored_procedure=no
lock_timeout=1s" bash $R/setup.sh x $INST 34 1 4000 | tail -1; sleep 1; : > $CUBRID_TLA_TRACE_FILE
    holder 3 & sleep 1; q "update t set v=v+1 where id=1" t1; wait; save timeout
    stop ;;
  retry) start
    for n in $(seq 1 8); do echo "select count(*) from t where id >= 1;"; done > $T/short.sql
    for i in 1 2 3; do csql -u dba $DB -i $T/short.sql > $T/out-r$i.txt 2>&1 & done; wait; save retry; stop ;;
  intr) CUBRID_TLA_NO_EXPAND=1 EXTRA_CONF="stored_procedure=no" bash $R/setup.sh x $INST 34 1 4000 | tail -1; sleep 1; : > $CUBRID_TLA_TRACE_FILE
    q "select sleep(v+5) from t where id=2" i1 & sleep 1
    csql -u dba $DB -c "select count(*) from t" > $T/out-i2.txt 2>&1 & P=$!
    sleep 1; kill -INT $P; s=$(date +%s%N); wait $P; echo "interrupted csql ended rc=$? $(( ($(date +%s%N) - s) / 1000000 )) ms after the signal: $(tail -2 $T/out-i2.txt | tr '\n' ' ' | cut -c1-160)"
    wait; save intr; stop ;;
  esac
done
