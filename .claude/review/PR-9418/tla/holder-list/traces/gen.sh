#!/usr/bin/env bash
# writes LockHoldersTraceData.tla from the recorded runs. The corrupted runs: HeadRepro with T3's release before the
# wake that it follows (events 10 and 11), HeadCover without its first timeout.
cd "$(dirname "$0")" || exit 1
args=(HeadRepro=head-repro.log HeadCover=head-cover.log HeadNoWake=head-cover.log::drop="$1" HeadSwapped=head-repro.log::swap="$2")
[ -f base-repro.log ] && args+=(BaseRepro=base-repro.log)
python3 -I conv.py "${args[@]}" > ../LockHoldersTraceData.tla
python3 -I conv_look.py CoverT1=head-cover.log:0_205_5:t1 CoverT3=head-cover.log:0_205_5:t3 LostEntryT3=head-cover.log:0_205_5:t3:flip=3 > ../HolderLookTraceData.tla
