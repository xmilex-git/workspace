#!/bin/bash
# mkcfg.sh: the witness cfgs of the recorded runs (name, data operator, areas the run fetched or 1, extractors
# when not two: the list's limit is twice the extractors plus one)
cd /home/cubrid/dev/workspace/docs/tla/CBRD-27430-U2 || exit 2
while read n op k x; do
  a=$(seq -s ', ' 1 $k); x=${x:-2}; e=$(seq -s ', ' -f '"e%g"' 1 $x)
  printf '%s\n' '\* expect: violation TraceNotDone' '\* deadlock-off: trace' '\* tlc: -difftrace' 'SPECIFICATION TSpec' "CONSTANTS Ext = {$e}  Areas = {$a}  Max = $((2 * x + 1))  QMax = 16  Keep = 100  MidMax = 100  Mutant = \"none\"" "CONSTANT TraceLog <- $op" 'CONSTANT BlockSets <- TraceBlockSets' 'INVARIANT TraceNotDone' 'CHECK_DEADLOCK FALSE' > UnloadLendTrace.witness-trace-$n.cfg
done <<'L'
ok OkRun 4
werr WerrRun 4
eprint EprintRun 4
fetch FetchRun 1
create CreateRun 1
wcreate WcreateRun 1
mid MidRun 5
midwerr MidWerrRun 4
self SelfRun 88 1
selferr SelfErrRun 10 1
L
