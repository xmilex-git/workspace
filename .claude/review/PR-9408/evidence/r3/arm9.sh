#!/bin/bash
# arm9.sh <label> <port> <tmp suffix>: one build, its own DB and port: load, differential, parallel, memory check (head-debug), instructions (release)
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408; L=$1
export CUBRID=$R/runtime/$L/CUBRID CUBRID_DATABASES=$R/db-$L CUBRID_TMP=$R/t$3 CUBRID_MSG_LANG=en_US CUBRID_LANG=en_US.utf8
export PATH=$CUBRID/bin:/usr/bin:/bin LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib
CTL=/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh; DB=r9408$3
strip () { sed -E 's/\([0-9.]+ sec\)( Committed\. \([0-9.]+ sec\))?//g'; }
mkdir -p $CUBRID_DATABASES $CUBRID_TMP $R/out9; cd $CUBRID_DATABASES || exit 1
sed -i "s/^cubrid_port_id=.*/cubrid_port_id=$2/" $CUBRID/conf/cubrid.conf
if [ ! -e $CUBRID_DATABASES/databases.txt ]; then
  cubrid createdb --db-volume-size=512M --log-volume-size=256M $DB en_US.utf8 > $R/out9/$L.create 2>&1 || exit 1
  csql -S -u dba $DB -i $R/schema9.sql > $R/out9/$L.schema 2>&1
fi
t0=$SECONDS; bash $CTL start $DB | /usr/bin/grep RESULT
csql -e -u dba $DB -i $R/p9.sql 2>&1 | strip > $R/out9/$L.p9 & csql -e -u dba $DB -i $R/par9.sql > $R/out9/$L.par9 2>&1; wait
if [ $L = head-debug ]; then
  bash $CTL stop $DB | /usr/bin/grep RESULT; echo use_system_malloc=yes >> $CUBRID/conf/cubrid.conf
  MALLOC_CHECK_=3 MALLOC_PERTURB_=165 bash $CTL start $DB | /usr/bin/grep RESULT
  tr '\0' '\n' < /proc/$(pgrep -f "cub_server $DB" | head -1)/environ | /usr/bin/grep MALLOC
  csql -e -u dba $DB -i $R/p9.sql 2>&1 | strip > $R/out9/$L.mem.p9; sed -i '/use_system_malloc/d' $CUBRID/conf/cubrid.conf
fi
bash $CTL stop $DB | /usr/bin/grep -E 'RESULT|MASTER'; echo "$L $((SECONDS - t0))s"
case $L in *release)
  ins () { printf '%s\n' "$1" > $R/out9/$L.i.sql; perf stat -x, -e instructions:u -o $R/out9/$L.stat csql -S -u dba $DB -i $R/out9/$L.i.sql > $R/out9/$L.i.out 2>&1; awk -F, '/instructions/{print $1}' $R/out9/$L.stat; }
  e=$(ins "select 1;")
  while IFS='|' read -r w u; do for tb in big; do n=$(ins "prepare q from 'select /*+ no_parallel */ count(*) from $tb where $w'; execute q using $u;"); echo "$L | $w | $u | $(((n - e) / 400000)) ins/row | $(/usr/bin/grep -E '^ +[0-9]+ *$' $R/out9/$L.i.out | tr -d ' ')"; done; done < $R/shapes9
  n=$(ins "prepare q from 'select /*+ no_parallel */ count(*) from bnull where i > 1000 / ?'; execute q using 0;"); echo "$L | bnull i > 1000 / ? | 0 | $(((n - e) / 200000)) ins/row";; esac
ls $CUBRID/log/server/*.err | xargs /usr/bin/grep -ciE 'assert|internal error|corrupt'; find $CUBRID_DATABASES $CUBRID -name 'core*' -type f | head
