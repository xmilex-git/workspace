#!/bin/bash
# counter-demo.sh [failing smoke, default smoke_b2.sh]: shows that a failing smoke at the bottom of the chain reaches
# the exit code and the *_FAIL counter of b4/gate-all.sh. The gate scripts are the tracked ones (b2, b3, b4
# gate-smoke.sh and b4/gate-all.sh) with their scratch root and install pointed at a stub tree; the smokes they call
# are stubs that pass, except the one named, which prints a CASE FAIL line and exits 1. Run with "none" for the
# control (every stub passes: counter 0).
H=/home/cubrid/dev/workspace/tools/fold-v2/harness; D=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r677/counter-demo
bad=${1:-smoke_b2.sh}
mkdir -p $D/S/b2/confbak/optdebug $D/S/b2/confbak/release $D/S/b3/smoke $D/S/b4/smoke $D/S/b2/smoke $D/S/smoke $D/S/b1a/smoke $D/S/b1b/smoke $D/S/m647 $D/home/optdebug/CUBRID-cas-fold-v2/conf $D/home/optdebug/CUBRID-cas-fold-v2/lib $D/home/release/CUBRID-cas-fold-v2/conf $D/home/release/CUBRID-cas-fold-v2/lib $D/bin
for m in optdebug release; do : > $D/S/b2/confbak/$m/cubrid.conf; : > $D/S/b2/confbak/$m/cubrid_broker.conf; : > $D/home/$m/CUBRID-cas-fold-v2/conf/cubrid.conf; : > $D/home/$m/CUBRID-cas-fold-v2/lib/libcubrid.so.11.5; done
printf '#!/bin/bash\nexit 0\n' > $D/bin/just; chmod +x $D/bin/just
for f in smoke/smoke.sh b1a/smoke/smoke_b1a.sh b1b/smoke/smoke_b1b.sh b2/smoke/smoke_b2.sh m647/smoke_m647.sh b3/smoke/smoke_b3.sh b4/smoke/smoke_b4.sh b4/smoke/repro_entry.sh; do
  if [ "$(basename $f)" = "$bad" ]; then printf '#!/bin/bash\necho "CASE 5 FAIL stub"; echo "SMOKE: 0 passed, 1 failed"; exit 1\n' > $D/S/$f
  else printf '#!/bin/bash\necho "SMOKE: 1 passed, 0 failed"; exit 0\n' > $D/S/$f; fi
done
for f in b2/gate-smoke.sh b3/gate-smoke.sh b4/gate-smoke.sh b4/gate-all.sh; do
  sed -e "s#S=\$WS/.git_ignored_dir/scratch/fold-v2#S=$D/S#" -e "s#I=/home/cubrid/\$m/#I=$D/home/\$m/#" -e "s#\$HOME/#$D/home/#g" $H/$f > $D/S/$f
done
PATH=$D/bin:$PATH bash $D/S/b4/gate-all.sh demo > $D/out.txt 2>&1; rc=$?
/usr/bin/grep -E 'rc=|FAIL|LISTENER' $D/out.txt | cut -c1-160
echo "counter-demo bad=$bad: gate-all exit=$rc"
