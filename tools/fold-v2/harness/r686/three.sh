#!/bin/bash
# three.sh [experiments]: the smoke on the release install, on the optdebug install, and on the optdebug install
# under the memory check (use_system_malloc=yes in the conf, MALLOC_CHECK_/MALLOC_PERTURB_ in the environment of the
# server and of every csql). One line per run: FAIL count, fingerprint, asserts.
H=/home/cubrid/dev/workspace/tools/fold-v2/harness/r686; R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r686
P=${PREFIX:-CUBRID-cas-fold-v2-686}
one() { # one <tag> <install> <extra conf>
  bash $H/setup.sh $2 "$3" > $R/three-$1.setup 2>&1
  TAGSUFFIX=$1 bash $H/smoke_r686.sh $2 "${@:4}" > $R/smoke-$1.log 2>&1
  if [ "$1" = mc ]; then
    n=0; for p in $(pgrep -u $USER -x cub_server); do
      tr '\0' '\n' < /proc/$p/environ | /usr/bin/grep -q "^CUBRID=$2\$" && n=$(tr '\0' '\n' < /proc/$p/environ | /usr/bin/grep -c -E '^MALLOC_(CHECK_|PERTURB_)=')
    done
    echo "INFO malloc env lines of the server: $n, use_system_malloc lines in cubrid.conf: $(/usr/bin/grep -c '^use_system_malloc=yes' $2/conf/cubrid.conf)" >> $R/smoke-$1.log
  fi
  bash $H/stop.sh $2 > $R/three-$1.stop 2>&1
  echo "$1: OBS ok=$(/usr/bin/grep -c -E '^OBS .* ok$' $R/smoke-$1.log) FAIL=$(/usr/bin/grep -c -E '^OBS .* FAIL$' $R/smoke-$1.log) $(/usr/bin/grep -E '^INFO fingerprint' $R/smoke-$1.log) $(/usr/bin/grep -E '^(RESULT|MASTER)' $R/three-$1.stop | tr '\n' ' ')"
}
one release $HOME/release/$P "" "$@"
one optdebug $HOME/optdebug/$P "" "$@"
( export MALLOC_CHECK_=3 MALLOC_PERTURB_=165; one mc $HOME/optdebug/$P "use_system_malloc=yes" "$@" )
/usr/bin/grep -h -E '^OBS .* FAIL$' $R/smoke-release.log $R/smoke-optdebug.log $R/smoke-mc.log
