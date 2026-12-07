#!/bin/bash
# usage: mkcfg.sh <spec dir> <name> <Run operator> <t1,t2,t3> [reject]: a witness-trace cfg (or a reject cfg) of one run
d=$1; name=$2; run=$3; tr=$(echo "$4" | sed 's/\([a-z0-9]\+\)/"\1"/g; s/,/, /g')
if [ "${5:-}" = reject ]; then
  f=$d/ClassLockFpTrace.reject-$name.cfg
  printf '%s\n' '\* expect: pass' '\* deadlock-off: the trace spec stops where the corrupted run leaves the spec; that stop is the rejection' > $f
else
  f=$d/ClassLockFpTrace.witness-trace-$name.cfg
  printf '%s\n' '\* expect: violation TraceNotDone' '\* deadlock-off: trace' > $f
fi
printf '%s\n' '\* tlc: -difftrace' '\* timeout: 3600' 'SPECIFICATION TSpec' \
  "CONSTANTS Trans = {$tr}  Heavy = {$tr}  MaxOps = 1000  EnvOps = 0  RdRuns = 1000  Mutant = \"none\"" \
  "CONSTANT TraceLog <- $run" 'INVARIANT TraceNotDone' 'CHECK_DEADLOCK FALSE' >> $f
