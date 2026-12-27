#!/usr/bin/env bash
# wait_shards () and aggregate () with a stand-in for podman whose database is locked: for two tries, for ever, or not at all.
# No container or CTP process is started.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(git -C "$HERE" rev-parse --show-toplevel)"
mkdir -p "$REPO/.git_ignored_dir/scratch/ctp-podman-tests"
SCRATCH="$(mktemp -d "$REPO/.git_ignored_dir/scratch/ctp-podman-tests/run.XXXXXX")"
export TMPDIR="$SCRATCH"
trap 'rm -rf "$SCRATCH"' EXIT
sed '/^main "\$@"$/,$d' "${CTP_RUN_SH:-$HERE/../scripts/ctp_run.sh}" > "$SCRATCH/functions.sh"

# Source definitions only.
# shellcheck disable=SC1090
. "$SCRATCH/functions.sh"
PASS=0
ok() { PASS=$((PASS+1)); printf '[PASS] %s\n' "$*"; }
fail() { printf '[FAIL] %s\n' "$*" >&2; sed 's/^/  | /' "$SCRATCH/said" >&2 || :; exit 1; }

# FAKE_LOCKED: how many tries of each command find the database locked. FAKE_RC: the exit code of the container.
# FAKE_ERROR: another error of podman, given on each try
mkdir -p "$SCRATCH/bin"
cat > "$SCRATCH/bin/podman" <<EOF
#!/usr/bin/env bash
n="$SCRATCH/tries.\$(printf '%s' "\$*" | tr -c 'A-Za-z0-9' _)"
echo x >> "\$n"
if [ -n "\${FAKE_ERROR:-}" ]; then echo "\$FAKE_ERROR" >&2; exit 125; fi
if [ "\$(wc -l < "\$n")" -le "\${FAKE_LOCKED:-0}" ]; then echo 'Error: database is locked' >&2; exit 125; fi
case "\$1" in
wait) echo "\${FAKE_RC:-0}" ;;
logs) printf 'Error: database is locked, says a test case\nFail:%s\nSuccess:%s\nTotal:7\n' "\${FAKE_FAIL:-0}" "\$((7 - \${FAKE_FAIL:-0}))" ;;
esac
EOF
chmod +x "$SCRATCH/bin/podman"
export PATH="$SCRATCH/bin:$PATH"
PODMAN_PAUSE_SECS=0 PODMAN_TRIES=5

# $1 = run name; runs one shard of 7 cases to its verdict, in $VERDICT and $SCRATCH/said
run_one() {
  OUT="$SCRATCH/$1"; WORK="$OUT/.work"
  mkdir -p "$OUT/shard_0" "$WORK"
  rm -f "$SCRATCH"/tries.*
  ARG_SUITE=sql SUITE_STYLE=summary SUITE_HA=0 NSHARDS=1 SURVIVING_SQL=7 GLOBAL_SQL=7 BASE_EXCLUDED=0
  SHARD_NAMES=(fake_0) SHARD_NSQL=(7) SHARD_CORES=(0) SHARD_RC=() SHARD_SILENT=()
  VERDICT=0
  { wait_shards; aggregate || VERDICT=$?; } > "$SCRATCH/said" 2>&1
}
said() { grep -q "$1" "$SCRATCH/said"; }
tries() { cat "$SCRATCH"/tries."$1"* | wc -l; }

export FAKE_LOCKED=2
run_one twice
[ "$VERDICT" -eq 0 ] && said 'RESULT: PASSED' || fail 'locked two times: the run must pass'
[ "$(tries wait)" -eq 3 ] || fail "locked two times: podman wait ran $(tries wait) times, not 3"
[ "$(head -1 "$OUT/shard_0/console.log")" = 'Error: database is locked, says a test case' ] || fail 'locked two times: console.log is not the output of the container'
ok 'locked two times: the third answer counts'

export FAKE_RC=3 FAKE_FAIL=2
run_one real_rc
[ "${SHARD_RC[0]}" = 3 ] || fail "a real exit code changed: ${SHARD_RC[0]}"
said '2 test failure' || fail 'the failures of the shard are not reported'
said 'did not answer' && fail 'a shard that answered is called silent'
ok 'a real exit code and the failed cases stay as they are'

export FAKE_LOCKED=0 FAKE_RC=139 FAKE_FAIL=0
run_one crashed
[ "$VERDICT" -ne 0 ] && said 'shards crashed' || fail 'a container that ended with 139 and no failed case is not reported'
[ "$(tries wait)" -eq 1 ] || fail 'an answer was asked for again'
ok 'a crash is still a crash, and an answer is asked for one time'

export FAKE_LOCKED=1000 FAKE_RC=0
run_one never
[ "$VERDICT" -ne 0 ] || fail 'never answered: the run passed'
said 'podman did not answer' || fail 'never answered: the runner does not say so'
said 'PODMAN-DID-NOT-ANSWER' || fail 'never answered: the table does not say so'
said 'crashed' && fail 'never answered: the runner speaks of a crash'
said 'INVARIANT' && fail 'never answered: the runner speaks of a lost split'
[ "$(tries wait)" -eq 5 ] || fail "never answered: podman wait ran $(tries wait) times, not 5"
ok 'never answered: the run fails, after the limit, and says why'

export FAKE_LOCKED=0 FAKE_ERROR='Error: no such container fake_0'
run_one gone
[ "${SHARD_RC[0]}" = 255 ] && [ "$VERDICT" -ne 0 ] || fail 'another error of podman must stay a failure with rc 255'
[ "$(tries wait)" -eq 1 ] || fail 'another error of podman was repeated'
ok 'another error of podman is not repeated'

echo "Locked podman: $PASS checks passed"
