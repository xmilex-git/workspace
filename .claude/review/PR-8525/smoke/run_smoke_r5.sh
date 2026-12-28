#!/usr/bin/env bash
set -euo pipefail
export PATH="$HOME/.local/bin:$HOME/.nix-profile/bin:$PATH"

REPO=/home/cubrid/dev/workspace
R5="$REPO/.git_ignored_dir/scratch/pr8525/r5"
SRC_INSTALL="$R5/runtime/head-debug/CUBRID"
RUN_INSTALL="$R5/runtime/head-smoke"
DBDIR="$R5/db"
TMPDIR_SHORT="$R5/s"
CTL="$REPO/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh"

cleanup() {
  CUBRID="$RUN_INSTALL" PATH="$RUN_INSTALL/bin:$PATH" CUBRID_DATABASES="$DBDIR" CUBRID_TMP="$TMPDIR_SHORT" \
    "$CTL" stop r5db >/dev/null 2>&1 || true
  just -f "$REPO/justfile" port-release r5db >/dev/null 2>&1 || true
}
trap cleanup EXIT

rm -rf /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8525/r5/runtime/head-smoke /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8525/r5/db /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8525/r5/s
mkdir -p "$DBDIR" "$TMPDIR_SHORT"
cp -a "$SRC_INSTALL" "$RUN_INSTALL"

CLAIM_OUT=$(just -f "$REPO/justfile" port-claim r5db pr8525-r5)
echo "$CLAIM_OUT"
PORT=$(echo "$CLAIM_OUT" | /usr/bin/grep -oE 'port=[0-9]+|cubrid_port_id=[0-9]+|17[0-9]{2}' | /usr/bin/grep -oE '17[0-9]{2}' | head -n 1)
echo "CLAIMED PORT=$PORT"

cat > "$R5/r5db.conf" <<EOF
[common]
cubrid_port_id=$PORT
data_buffer_size=512M
parallelism=4
EOF
CONF="$R5/r5db.conf" CUBRID="$RUN_INSTALL" just -f "$REPO/justfile" conf >/dev/null

export CUBRID="$RUN_INSTALL"
export PATH="$RUN_INSTALL/bin:$PATH"
export LD_LIBRARY_PATH="$RUN_INSTALL/lib:${LD_LIBRARY_PATH:-}"
export CUBRID_DATABASES="$DBDIR"
export CUBRID_TMP="$TMPDIR_SHORT"
export CUBRID_SERVER_CTL_LOGDIR="$R5/ctl-logs"
mkdir -p "$DBDIR/r5db" "$CUBRID_SERVER_CTL_LOGDIR"

(cd "$DBDIR/r5db" && cubrid createdb --db-volume-size=200M --log-volume-size=100M r5db en_US.utf8) > "$R5/createdb.out" 2>&1

# Run 1: plain optdebug CS
"$CTL" start r5db > "$R5/start-plain.out" 2>&1
csql -u dba r5db -i "$R5/smoke_r5.sql" > "$R5/smoke-plain.out" 2>&1 || true
"$CTL" stop r5db > "$R5/stop-plain.out" 2>&1

# Run 2: use_system_malloc=yes + MALLOC_CHECK_=3 MALLOC_PERTURB_=165
cat >> "$R5/r5db.conf" <<EOF
use_system_malloc=yes
EOF
CONF="$R5/r5db.conf" CUBRID="$RUN_INSTALL" just -f "$REPO/justfile" conf >/dev/null

MALLOC_CHECK_=3 MALLOC_PERTURB_=165 "$CTL" start r5db > "$R5/start-malloc.out" 2>&1
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 csql -u dba r5db -i "$R5/smoke_r5.sql" > "$R5/smoke-malloc.out" 2>&1 || true
"$CTL" stop r5db > "$R5/stop-malloc.out" 2>&1

echo "=== RESULT LINES plain vs malloc: differing line count ==="
diff <(/usr/bin/grep -E "'(J|B)[0-9]+ (HJ|NL)'" "$R5/smoke-plain.out") <(/usr/bin/grep -E "'(J|B)[0-9]+ (HJ|NL)'" "$R5/smoke-malloc.out") | /usr/bin/grep -c '^[<>]' || true
echo "=== SERVER ERR ASSERT CHECK ==="
/usr/bin/grep -iE 'assert|fatal|sigabrt|sigsegv|corrupt' "$RUN_INSTALL/log/server/"*.err 2>/dev/null || echo "No asserts/fatal in server err logs"
echo "=== SMOKE RESULTS ==="
/usr/bin/grep -E "'(J|B)[0-9]+ (HJ|NL)'" "$R5/smoke-plain.out"
