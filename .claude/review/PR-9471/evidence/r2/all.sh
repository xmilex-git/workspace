#!/bin/bash
# all.sh: one turn with both arms: fresh tables, the TC in CTP, then the cached plans beside writers
W=/home/cubrid/dev/workspace; S=$W/.git_ignored_dir/scratch/pr9471; cd $W; J=
t0=$SECONDS
bash $S/bin/fresh.sh old-r oh9471r 3 > $S/out.fr-old-r 2>&1 & J="$J $!"
bash $S/bin/fresh.sh old-d oh9471d 3 > $S/out.fr-old-d 2>&1 & J="$J $!"
bash $S/bin/fresh.sh new-d nh9471d 3 > $S/out.fr-new-d 2>&1 & J="$J $!"
wait $J; cat $S/out.fr-*; echo "fresh $((SECONDS-t0))s"; J=; t0=$SECONDS
for b in old-r old-d new-r; do
  BUILD=$S/ctp/$b/CUBRID TC_REF=develop CTP_ARGS="--testcases-as-is --testcases $S/tc-adhoc" CTP_KEEP_COPIES=1 CTP_HANG_SECS=200 just ctp sql _99_review_adhoc/cbrd_29073 > $S/out.ctp-$b 2>&1 & J="$J $!"
done
wait $J; for b in old-r old-d new-r; do echo "== ctp $b"; tail -12 $S/out.ctp-$b; done; echo "ctp $((SECONDS-t0))s"; J=; t0=$SECONDS
bash $S/bin/live.sh new-r nh9471r 80 > $S/out.live-new-r 2>&1 & J="$J $!"
bash $S/bin/live.sh new-d nh9471d 80 > $S/out.live-new-d 2>&1 & J="$J $!"
wait $J; cat $S/out.live-*; echo "live $((SECONDS-t0))s"
