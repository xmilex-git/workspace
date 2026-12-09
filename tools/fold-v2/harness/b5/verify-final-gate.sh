#!/bin/bash
set -u
WS=/home/cubrid/dev/workspace
S=$WS/.git_ignored_dir/scratch/fold-v2
PYBIN=$S/b5/py311bin
mkdir -p "$PYBIN"
ln -sf /usr/bin/python3.11 "$PYBIN/python3"
export PATH="$PYBIN:$HOME/.local/bin:$HOME/.nix-profile/bin:$PATH"
cd "$WS" || exit 2

FAIL=0
before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)

echo "=== 1. repro_entry (optdebug, release, mc) ==="
for m in optdebug release; do
  TAG="b5f-$m" bash "$S/b4/smoke/repro_entry.sh" "$HOME/$m/CUBRID-cas-fold-v2" "$S/smoke/db" foldv2s0 > "$S/b5/repro-final-$m.log" 2>&1
  rc=$?; echo "repro_entry $m rc=$rc $(/usr/bin/grep -E '^REPRO|^CASE .* FAIL|^CORE' "$S/b5/repro-final-$m.log" | tr '\n' ' ')"
  [ "$rc" -eq 0 ] || FAIL=$((FAIL+1))
done
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF="$S/b4/foldv2s0-mc.conf" TAG="b5f-mc" \
  bash "$S/b4/smoke/repro_entry.sh" "$HOME/optdebug/CUBRID-cas-fold-v2" "$S/smoke/db" foldv2s0 > "$S/b5/repro-final-mc.log" 2>&1
rc=$?; echo "repro_entry mc rc=$rc $(/usr/bin/grep -E '^REPRO|^CASE .* FAIL|^CORE' "$S/b5/repro-final-mc.log" | tr '\n' ' ')"
[ "$rc" -eq 0 ] || FAIL=$((FAIL+1))

echo "=== 2. smoke_b5 (optdebug, release, mc) ==="
for m in optdebug release; do
  TAG="b5f-$m" bash "$S/b5/smoke/smoke_b5.sh" "$HOME/$m/CUBRID-cas-fold-v2" "$S/smoke/db" foldv2s0 > "$S/b5/smoke-final-$m.log" 2>&1
  rc=$?; echo "smoke_b5 $m rc=$rc $(/usr/bin/grep -E '^SMOKE_B5|^CASE .* FAIL|^CORES' "$S/b5/smoke-final-$m.log" | tr '\n' ' ')"
  [ "$rc" -eq 0 ] || FAIL=$((FAIL+1))
done
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF="$S/b4/foldv2s0-mc.conf" TAG="b5f-mc" \
  bash "$S/b5/smoke/smoke_b5.sh" "$HOME/optdebug/CUBRID-cas-fold-v2" "$S/smoke/db" foldv2s0 > "$S/b5/smoke-final-mc.log" 2>&1
rc=$?; echo "smoke_b5 mc rc=$rc $(/usr/bin/grep -E '^SMOKE_B5|^CASE .* FAIL|^CORES' "$S/b5/smoke-final-mc.log" | tr '\n' ' ')"
[ "$rc" -eq 0 ] || FAIL=$((FAIL+1))

echo "=== 3. smoke_b1b with python3.11 (optdebug) ==="
bash "$S/b1b/smoke/smoke_b1b.sh" "$HOME/optdebug/CUBRID-cas-fold-v2" "$S/smoke/db" foldv2s0 > "$S/b5/b1b-final-optdebug.log" 2>&1
rc=$?; echo "smoke_b1b optdebug rc=$rc $(/usr/bin/grep -E '^SMOKE_B1B|^CASE .* FAIL' "$S/b5/b1b-final-optdebug.log" | tr '\n' ' ')"
[ "$rc" -eq 0 ] || FAIL=$((FAIL+1))

after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
echo "=== 4. Hygiene ==="
echo "cores: $before -> $after"
[ "$after" -eq "$before" ] || FAIL=$((FAIL+1))
echo "use_system_malloc left: $(/usr/bin/grep -c use_system_malloc "$HOME/optdebug/CUBRID-cas-fold-v2/conf/cubrid.conf" || true)"
bash /home/cubrid/dev/workspace/tools/fold-v2/harness/listeners.sh '1708|368[0-9][0-9]' | /usr/bin/grep . && { echo "LISTENER LEFT"; FAIL=$((FAIL+1)); } || echo "listeners: clean"
sha256sum "$HOME/optdebug/CUBRID-cas-fold-v2/lib/libcubrid.so.11.5" "$HOME/release/CUBRID-cas-fold-v2/lib/libcubrid.so.11.5"
echo "FINAL_GATE_FAIL=$FAIL"
exit "$FAIL"
