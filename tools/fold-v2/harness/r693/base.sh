#!/bin/bash
# base.sh: the baseline of map ticket #693 — smoke_r693.sh on the develop installs (7ccb5bc867, the CI archives),
# whose loaddb and unloaddb of db@host read and write the files of the host the command runs on.
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2/r693/smoke; mkdir -p $S
cd $WS || exit 2
for t in optdebug release; do
  TAG=base-$t bash $WS/tools/fold-v2/harness/r693/smoke_r693.sh $HOME/$t/CUBRID-develop-7ccb5bc867-gha > $S/base-$t.log 2>&1
  echo "base $t rc=$?: $(/usr/bin/grep -c '^OBS' $S/base-$t.log) OBS lines; $(/usr/bin/grep '^INFO fingerprint' $S/base-$t.log); $(/usr/bin/grep -c ABORT $S/base-$t.log) aborts"
done
# what develop's tools leave in /tmp when they are killed (their hash files): this run's, by its start time
find /tmp -maxdepth 1 -name 'fhash_*' -user "$(id -un)" -newer $S/base-optdebug.log -o -maxdepth 1 -name 'fhash_*' -user "$(id -un)" -newer $WS/tools/fold-v2/harness/r693/base.sh -print 2> /dev/null | sed 's/^/left: /'
