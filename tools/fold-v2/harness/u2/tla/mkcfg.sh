#!/bin/bash
# mkcfg.sh: the witness cfgs of the recorded runs (name, data operator, areas the run fetched or 1)
cd /home/cubrid/dev/workspace/docs/tla/CBRD-27430-U2 || exit 2
while read n op k; do
  a=$(seq -s ', ' 1 $k)
  printf '%s\n' '\* expect: violation TraceNotDone' '\* deadlock-off: trace' '\* tlc: -difftrace' 'SPECIFICATION TSpec' "CONSTANTS Ext = {\"e1\", \"e2\"}  Areas = {$a}  Max = 5  QMax = 16  Keep = 100  MidMax = 100  Mutant = \"none\"" "CONSTANT TraceLog <- $op" 'INVARIANT TraceNotDone' 'CHECK_DEADLOCK FALSE' > UnloadLendTrace.witness-trace-$n.cfg
done <<'L'
ok OkRun 4
werr WerrRun 4
eprint EprintRun 4
fetch FetchRun 1
create CreateRun 1
wcreate WcreateRun 1
mid MidRun 5
midwerr MidWerrRun 4
L
