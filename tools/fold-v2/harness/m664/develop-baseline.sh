#!/bin/bash
# develop-baseline.sh: m664/smoke with FOLD=0 on a copy of the develop 7ccb5bc867 optdebug install (CAS brokers) and
# a database that install creates; its OBS lines are what the fold run is compared with (m664/smoke-develop.log).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; I=$S/m664/inst-dev; D=$S/m664/db-dev
export LD_LIBRARY_PATH=$I/lib:$I/cci/lib
if [ ! -e $D/foldv2s0 ]; then
  (cd $WS && CONF=$WS/.git_ignored_dir/conf/foldv2s0.conf CUBRID=$I just conf > $S/m664/dev-conf.out 2>&1) || { echo "conf failed"; exit 2; }
  mkdir -p $D/foldv2s0 && (cd $D/foldv2s0 && CUBRID=$I CUBRID_DATABASES=$D PATH=$I/bin:$PATH cubrid createdb --db-volume-size=128M --log-volume-size=64M foldv2s0 en_US.utf8 < /dev/null > ../createdb.log 2>&1); echo "createdb rc=$?"
fi
FOLD=0 TAG=develop bash $S/m664/smoke/smoke_m664.sh $I $D foldv2s0 > $S/m664/smoke-develop.log 2>&1; echo "rc=$?"
cat $S/m664/smoke-develop.log
