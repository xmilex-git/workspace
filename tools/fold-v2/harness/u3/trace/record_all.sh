#!/bin/bash
# record_all.sh <instrumented install>: every recorded run of the trace validation, one after the other
WS=/home/cubrid/dev/workspace; U=$WS/.git_ignored_dir/scratch/fold-v2/u3; I="${1:?install}"
cd $WS || exit 2
export SUB=10.89.170
for sc in ${SCENARIOS:-basic failover restarts memlimit waits escalate}; do
  case $sc in
    memlimit) x="ha_apply_max_mem_size=${MEM:-8}" ;;
    escalate) x="ha_max_process_dereg_confirm=10" ;;
    *) x="" ;;
  esac
  EXTRA_HA="$x" bash $U/trace/trace_u3.sh "$I" $sc > $U/trace/$sc.out 2>&1
  echo "$sc rc=$? $(/usr/bin/grep -c '^NOTE' $U/trace/$sc.out) notes; $(tail -n 1 $U/trace/$sc.out)"
done
