#!/bin/bash
set -u
export PATH="$HOME/.local/bin:$HOME/.nix-profile/bin:$PATH"
WS=/home/cubrid/dev/workspace
S=$WS/.git_ignored_dir/scratch/fold-v2
cd "$WS" || exit 2

FAIL=0
echo "=== 1. smoke_b5 on release ==="
TAG=b5-release bash "$S/b5/smoke/smoke_b5.sh" "$HOME/release/CUBRID-cas-fold-v2" "$S/smoke/db" foldv2s0 > "$S/b5/smoke-release.log" 2>&1
rc=$?; echo "smoke_b5 release rc=$rc $(/usr/bin/grep -E '^SMOKE_B5|^CASE .* FAIL|^CORES' "$S/b5/smoke-release.log" | tr '\n' ' ')"
[ "$rc" -eq 0 ] || FAIL=$((FAIL+1))

echo "=== 2. smoke_b5 on optdebug memory check ==="
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF="$S/b4/foldv2s0-mc.conf" TAG=b5-mc \
  bash "$S/b5/smoke/smoke_b5.sh" "$HOME/optdebug/CUBRID-cas-fold-v2" "$S/smoke/db" foldv2s0 > "$S/b5/smoke-mc.log" 2>&1
rc=$?; echo "smoke_b5 mc rc=$rc $(/usr/bin/grep -E '^SMOKE_B5|^CASE .* FAIL|^CORES' "$S/b5/smoke-mc.log" | tr '\n' ' ')"
[ "$rc" -eq 0 ] || FAIL=$((FAIL+1))

echo "=== 3. b4/gate-all.sh (wire51, B1a, B1b, B2, m647, B3, B4, repro_entry on optdebug, release, mc) ==="
bash "$S/b4/gate-all.sh" b5 > "$S/b5/gate-all-b5.log" 2>&1
rc=$?; echo "b4/gate-all rc=$rc"
cat "$S/b5/gate-all-b5.log"
[ "$rc" -eq 0 ] || FAIL=$((FAIL+1))

echo "=== 4. smoke_m653 on optdebug, release, mc ==="
for m in optdebug release; do
  EXPECT=1 TAG="b5-$m" bash "$S/m653/smoke/smoke_m653.sh" "$HOME/$m/CUBRID-cas-fold-v2" "$S/smoke/db" foldv2s0 > "$S/b5/smoke-m653-$m.log" 2>&1
  rc=$?; echo "m653 $m rc=$rc $(tail -n 1 "$S/b5/smoke-m653-$m.log")"
  [ "$rc" -eq 0 ] || FAIL=$((FAIL+1))
done
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF="$S/b4/foldv2s0-mc.conf" EXPECT=1 TAG="b5-mc" \
  bash "$S/m653/smoke/smoke_m653.sh" "$HOME/optdebug/CUBRID-cas-fold-v2" "$S/smoke/db" foldv2s0 > "$S/b5/smoke-m653-mc.log" 2>&1
rc=$?; echo "m653 mc rc=$rc $(tail -n 1 "$S/b5/smoke-m653-mc.log")"
[ "$rc" -eq 0 ] || FAIL=$((FAIL+1))

echo "=== 5. Hygiene ==="
echo "use_system_malloc left: $(/usr/bin/grep -c use_system_malloc "$HOME/optdebug/CUBRID-cas-fold-v2/conf/cubrid.conf" || true)"
bash /home/cubrid/dev/workspace/tools/fold-v2/harness/listeners.sh '1708|368[0-9][0-9]' | /usr/bin/grep . && { echo "LISTENER LEFT"; FAIL=$((FAIL+1)); } || echo "listeners: clean"
for m in optdebug release; do
  echo "$m $(sha256sum "$HOME/$m/CUBRID-cas-fold-v2/lib/libcubrid.so.11.5" | cut -c1-12)"
done
echo "GATE_TOTAL_FAIL=$FAIL"
exit "$FAIL"
