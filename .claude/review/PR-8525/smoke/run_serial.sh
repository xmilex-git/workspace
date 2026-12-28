#!/usr/bin/env bash
set -euo pipefail
export PATH="$HOME/.local/bin:$HOME/.nix-profile/bin:$PATH"
REPO=/home/cubrid/dev/workspace
R5="$REPO/.git_ignored_dir/scratch/pr8525/r5"
RUN_INSTALL="$R5/runtime/head-smoke"
CTL="$REPO/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh"
cleanup() {
  CUBRID="$RUN_INSTALL" PATH="$RUN_INSTALL/bin:$PATH" CUBRID_DATABASES="$R5/db" CUBRID_TMP="$R5/s" "$CTL" stop r5db >/dev/null 2>&1 || true
  just -f "$REPO/justfile" port-release r5db >/dev/null 2>&1 || true
}
trap cleanup EXIT
CLAIM_OUT=$(just -f "$REPO/justfile" port-claim r5db pr8525-r5)
PORT=$(echo "$CLAIM_OUT" | /usr/bin/grep -oE 'port=[0-9]+|cubrid_port_id=[0-9]+|17[0-9]{2}' | /usr/bin/grep -oE '17[0-9]{2}' | head -n 1)
printf '[common]\ncubrid_port_id=%s\ndata_buffer_size=512M\nparallelism=4\nuse_system_malloc=yes\n' "$PORT" > "$R5/r5db.conf"
CONF="$R5/r5db.conf" CUBRID="$RUN_INSTALL" just -f "$REPO/justfile" conf >/dev/null
export CUBRID="$RUN_INSTALL" PATH="$RUN_INSTALL/bin:$PATH" LD_LIBRARY_PATH="$RUN_INSTALL/lib:${LD_LIBRARY_PATH:-}"
export CUBRID_DATABASES="$R5/db" CUBRID_TMP="$R5/s" CUBRID_SERVER_CTL_LOGDIR="$R5/ctl-logs"
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 "$CTL" start r5db > "$R5/start-serial.out" 2>&1
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 csql -u dba r5db -i "$R5/smoke_r5_serial.sql" > "$R5/smoke-serial.out" 2>&1 || true
"$CTL" stop r5db > "$R5/stop-serial.out" 2>&1
/usr/bin/grep -iE 'assert|fatal|sigabrt|sigsegv|corrupt' "$RUN_INSTALL/log/server/"*.err 2>/dev/null || echo "No asserts/fatal in server err logs"
