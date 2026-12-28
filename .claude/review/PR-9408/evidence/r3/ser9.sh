#!/bin/bash
# ser9.sh <label> <suffix>: the differential again without parallel scans, tdel made again; three rounds of instructions on release
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408; L=$1
export CUBRID=$R/runtime/$L/CUBRID CUBRID_DATABASES=$R/db-$L CUBRID_TMP=$R/t$2 CUBRID_MSG_LANG=en_US CUBRID_LANG=en_US.utf8
export PATH=$CUBRID/bin:/usr/bin:/bin LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib
CTL=/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh; DB=r9408$2
cd $CUBRID_DATABASES || exit 1
printf 'parallelism=1\nmax_parallel_workers=1\n' >> $CUBRID/conf/cubrid.conf
one () {  # <out> [malloc env]
  bash $CTL start $DB | /usr/bin/grep RESULT
  csql -u dba $DB -c "drop table tdel; create table tdel as select * from t where id <= 5000; update statistics on tdel;" > /dev/null 2>&1
  csql -e -u dba $DB -i $R/p9.sql 2>&1 | sed -E 's/\([0-9.]+ sec\)( Committed\. \([0-9.]+ sec\))?//g' > $R/out9/$L.$1; bash $CTL stop $DB | /usr/bin/grep -E 'RESULT|MASTER'; }
one ser
[ $L = head-debug ] && { echo use_system_malloc=yes >> $CUBRID/conf/cubrid.conf; export MALLOC_CHECK_=3 MALLOC_PERTURB_=165; one ser.mem; unset MALLOC_CHECK_ MALLOC_PERTURB_; }
case $L in *release)
  ins () { printf '%s\n' "$1" > $R/out9/$L.i.sql; perf stat -x, -e instructions:u -o $R/out9/$L.stat csql -S -u dba $DB -i $R/out9/$L.i.sql > $R/out9/$L.i.out 2>&1; awk -F, '/instructions/{print $1}' $R/out9/$L.stat; }
  for r in 1 2 3; do e=$(ins "select 1;")
  while IFS='|' read -r w u; do n=$(ins "prepare q from 'select count(*) from big where $w'; execute q using $u;"); echo "$L | $r | $w | $u | $(((n - e) / 400000)) ins/row"; done < $R/shapes9
  done;; esac
sed -i '/^parallelism=1$/d; /^max_parallel_workers=1$/d; /use_system_malloc/d' $CUBRID/conf/cubrid.conf
/usr/bin/grep -ciE 'assert|internal error|corrupt' $CUBRID/log/server/*_latest.err; find $CUBRID_DATABASES $CUBRID $CUBRID_TMP -name 'core*' -type f | head
