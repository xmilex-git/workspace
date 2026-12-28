# usage: bash server.sh head|base start|stop [extra conf line...]
. "$(dirname "$0")/env.sh" "$1"; ACT=$2; shift 2
if [ "$ACT" = start ]; then
  C=$WS/.git_ignored_dir/conf/pr8968${V:0:1}.conf
  cp $C $R/$V/session.conf
  for l in "$@"; do echo "$l" >> $R/$V/session.conf; done
  (cd $WS && CONF=$R/$V/session.conf CUBRID=$CUBRID just conf > $R/$V/conf.log 2>&1)
  grep -E '^(cubrid_port_id|parallelism|max_plan_cache_entries|parallel_scan_page_threshold|data_buffer_size)=' $CUBRID/conf/cubrid.conf | tr '\n' ' '; echo
  [ "$(command -v cubrid)" = "$CUBRID/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
fi
$CTL $ACT $DB 2>&1 | grep -E 'RESULT|error|Error' | head -5
