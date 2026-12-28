# usage: bash r2.sh setup|start|stats|queries|stop
WS=/home/cubrid/dev/workspace
R=$WS/.git_ignored_dir/scratch/pr8968/run
export CUBRID=$HOME/optdebug/CUBRID-pr8968-r2
export PATH=$CUBRID/bin:$PATH
export LD_LIBRARY_PATH=$CUBRID/lib
export CUBRID_DATABASES=$R/dbs
DB=pr8968r2
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
mkdir -p $CUBRID_DATABASES
[ "$(command -v cubrid)" = "$CUBRID/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
case $1 in
setup)
  (cd $WS && CONF=$WS/.git_ignored_dir/conf/pr8968r2.conf CUBRID=$CUBRID just conf > $R/conf.log 2>&1); echo "conf rc=$?"
  grep -E '^(cubrid_port_id|parallelism|max_plan_cache_entries|parallel_scan_page_threshold|data_buffer_size)=' $CUBRID/conf/cubrid.conf | tr '\n' ' '; echo
  cd $CUBRID_DATABASES && cubrid createdb --db-volume-size=256M --log-volume-size=256M $DB en_US.utf8 > $R/createdb.log 2>&1; echo "createdb rc=$?"
  csql -u dba -S $DB -i $R/setup_u.sql > $R/setup_u.out 2>&1; echo "setup_u rc=$?"
  csql -u dba -S $DB -i $R/setup_p.sql > $R/setup_p.out 2>&1; echo "setup_p rc=$?"
  ;;
start|stop) $CTL $1 $DB 2>&1 | grep -E 'RESULT|MASTER|error|Error' | head -5 ;;
stats)
  for i in 1 2 3; do
    csql -u dba $DB -i $R/s.sql > /dev/null 2>&1
    cubrid plandump $DB 2>/dev/null | grep -E '^(Lookups|Hits|Fix|Unfix):' > $R/st0.txt
    csql -u dba $DB -i $R/s_trace.sql > $R/st$i.out 2>&1
    cubrid plandump $DB 2>/dev/null | grep -E '^(Lookups|Hits|Fix|Unfix):' > $R/st1.txt
    echo "run $i: $(paste $R/st0.txt $R/st1.txt | awk '{printf "%s delta=%d  ", $1, $4-$2}') $(grep -m1 -o 'parallel workers: [0-9]*' $R/st$i.out) count=$(grep -A2 'count' $R/st$i.out | sed -n 3p | tr -s ' ')"
  done
  ;;
queries)
  for q in q_hj q_prune; do
    for i in 1 2; do
      csql -u dba $DB -i $R/$q.sql > $R/$q-$i.out 2>&1
      echo "$q run $i: $(grep -A2 -i 'count' $R/$q-$i.out | sed -n 3p | tr -s ' ') | $(grep -m1 -o 'parallel workers: [0-9]*' $R/$q-$i.out)"
    done
  done
  ;;
esac
