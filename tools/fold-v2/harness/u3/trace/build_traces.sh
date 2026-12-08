#!/bin/bash
# build_traces.sh <Name>=<run dir> ...: the recorded runs (both nodes of each) become the traces, data modules and
# cfgs of docs/tla/CBRD-27430-U3
WS=/home/cubrid/dev/workspace; U=$WS/.git_ignored_dir/scratch/fold-v2/u3; D=$WS/docs/tla/CBRD-27430-U3
cd $WS || exit 2
mkdir -p $D/traces
args=(); names=()
for a in "$@"; do n=${a%%=*}; r=${a#*=}; args+=( "${n}N1=$r:1" "${n}N2=$r:2" ); names+=( "${n}N1:hanode2" "${n}N2:hanode1" ); done
rm -f $D/traces/*.log
python3 $U/trace/mktrace.py $D/traces "${args[@]}" > $U/trace/mktrace.out || exit 1
python3 $U/trace/mkreject.py $D/traces > $U/trace/mkreject.out || exit 1
for m in HaGroupImpl ApplySlots ApplyOwner CopyLogFd; do
  t=()
  for f in $D/traces/*.$m.log; do [ -s "$f" ] || continue; b=$(basename $f .$m.log); t+=( "$b=$f" ); done
  (cd $D && tools_rel=$WS/tools/tla/trace2tla; a=(); for x in "${t[@]}"; do a+=( "${x%%=*}=traces/$(basename ${x#*=})" ); done; $tools_rel ${m}TraceData "${a[@]}" > ${m}TraceData.tla) || exit 1
done
rm -f $D/*Trace.witness-trace-*.cfg $D/*Trace.reject-*.cfg
# a later server process of a node has an ApplySlots run of its own (<Name>N<k>P<n>)
for f in $D/traces/*P[0-9].ApplySlots.log; do [ -s "$f" ] || continue; b=$(basename $f .ApplySlots.log); case $b in *N1P*) names+=( "$b:hanode2" );; *) names+=( "$b:hanode1" );; esac; done
python3 $U/trace/mkcfgs.py $D "${names[@]}" RejectDroppedQSend:hanode1 RejectEndBeforeStart:hanode1 RejectStopBeforeDereg:hanode1 RejectPromotedEarly:hanode2 RejectWriteBeforeCheck:hanode1 RejectLookupCopy:hanode1
ls $D/*Trace.*.cfg | wc -l
