#!/bin/bash
# record.sh <scenario>...: runs of the slot-instrumented build (~/optdebug/CUBRID-cf744tla) for SlotLendTrace,
# after the r685 recorder (df8f885a^ tools/fold-v2/harness/r685/tla/record.sh). The server runs on one CPU (one core,
# one slot pool) with max_request_concurrency=1 and no PL server; each scenario's events are renamed by names.py
# into docs/tla/CBRD-27430-slot/traces/.
set -u
WS=/home/cubrid/dev/workspace; T=$WS/.git_ignored_dir/scratch/ws744/stla; R=$T/run
INST=$HOME/optdebug/CUBRID-cf744tla; OUT=$WS/docs/tla/CBRD-27430-slot/traces
CTL=$WS/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
export CUBRID=$INST PATH="$INST/bin:/usr/bin:/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:$INST/cci/lib"
export CUBRID_DATABASES=$R/db CUBRID_TMP=$WS/.git_ignored_dir/scratch/ws744/st
DB=slotdb; mkdir -p $R/db $CUBRID_TMP $OUT; touch $R/db/databases.txt
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid"; exit 2; }
export CUBRID_TLA_TRACE_FILE=$R/trace.log
conf () { /usr/bin/grep -v -E '^(stored_procedure|max_request_concurrency|max_request_worker|lock_timeout)=' $WS/.git_ignored_dir/conf/ws744db.conf > $INST/conf/cubrid.conf
  printf "stored_procedure=no\nmax_request_concurrency=${MRC:-1}\nmax_request_worker=4000\n%s\n" "${1:-}" >> $INST/conf/cubrid.conf; }
if ! /usr/bin/grep -q "^$DB" $R/db/databases.txt; then
  conf; mkdir -p $R/db/$DB && (cd $R/db/$DB && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > $R/createdb.out 2>&1)
  (cd $R && csql -S -u dba $DB -c "create table t (id int primary key, v int); insert into t values (1,0),(2,0),(3,0);" >> $R/createdb.out 2>&1)
fi
start () { conf "${1:-}"; (cd $R && taskset -c 40 bash $CTL start $DB > $R/start.out 2>&1); /usr/bin/grep -E '^RESULT' $R/start.out; sleep 1; : > $CUBRID_TLA_TRACE_FILE; }
stop () { (cd $R && bash $CTL stop $DB > $R/stop.out 2>&1); /usr/bin/grep -E '^RESULT' $R/stop.out; sleep 2; }
q () { (cd $R && csql -u dba $DB -c "$1" > $R/out-$2.txt 2>&1); }
holder () { (echo "update t set v=v+1 where id=1;"; sleep $1; echo "commit;") | (cd $R && csql -u dba --no-auto-commit $DB > $R/out-holder.txt 2>&1); }
save () { sleep 2; cp $CUBRID_TLA_TRACE_FILE $R/raw-$1.log; python3 $T/orig/names.py $R/raw-$1.log > $OUT/$1.log && echo "saved $1: $(wc -l < $OUT/$1.log) events, $(cut -d' ' -f3,6 $OUT/$1.log | sed 's/ [pw]=[sd0-9]*//' | sort | uniq -c | tr -s ' ' | tr '\n' ';')"; : > $CUBRID_TLA_TRACE_FILE; }
for sc in "$@"; do
  case $sc in
  lend) start
    holder 3 & sleep 1; q "update t set v=v+1 where id=1" b & sleep 1; q "select 1" c; wait; save lend; stop ;;
  temp) start
    # the holder's lock waiter loses its slot; a sleeper takes the free slot; the granted waiter takes a temporary one
    holder 3 & sleep 1; q "update t set v=v+1 where id=1" b & sleep 1; q "select sleep(v+4) from t where id=2" s & wait; save temp; stop ;;
  sleep) start
    for i in 1 2 3; do q "select sleep(v+2) from t where id=2" s$i & done; wait; save sleep; stop ;;
  kept) start
    for n in $(seq 1 12); do echo "update t set v=v+1 where id=1;"; done > $R/upd.sql
    (cd $R && csql -u dba $DB -i $R/upd.sql > $R/out-k1.txt 2>&1) & (cd $R && csql -u dba $DB -i $R/upd.sql > $R/out-k2.txt 2>&1); wait
    save kept; stop ;;
  timeout) start "lock_timeout=1s"
    holder 3 & sleep 1; q "update t set v=v+1 where id=1" t1; wait; save timeout; stop ;;
  retry) start
    for n in $(seq 1 8); do echo "select count(*) from t where id >= 1;"; done > $R/short.sql
    for i in 1 2 3; do (cd $R && csql -u dba $DB -i $R/short.sql > $R/out-r$i.txt 2>&1) & done; wait; save retry; stop ;;
  esac
done
echo "cores: $(ls $INST/log/coredump 2>/dev/null | wc -l)"
