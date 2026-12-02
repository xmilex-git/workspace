#!/bin/bash
# Capture real TLATRACE logs from the instrumented optdebug build of cas-fold-v2.
set -euo pipefail
WS=/home/cubrid/dev/workspace
INST=/home/cubrid/optdebug/CUBRID-cas-fold-v2
DBDIR=$WS/.git_ignored_dir/scratch/fold-v2/smoke/db
DB=foldv2s0
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
SESSCONF=$WS/.git_ignored_dir/conf/foldv2s0.conf
TDIR=$WS/docs/tla/CBRD-27430-B5/traces
mkdir -p "$TDIR"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$HOME/.local/bin:$HOME/.nix-profile/bin:$PATH"

BAK="$WS/.git_ignored_dir/scratch/fold-v2/b5/trace/confbak"
mkdir -p "$BAK"
cp "$INST/conf/cubrid.conf" "$BAK/"

cleanup() {
  "$CTL" stop "$DB" >/dev/null 2>&1 || true
  cp "$BAK/cubrid.conf" "$INST/conf/"
}
trap cleanup EXIT

(cd "$WS" && CONF="$SESSCONF" CUBRID="$INST" just conf >/dev/null 2>&1)

# --- Run 1: ThinCancel cancel_run (Req1 SLEEP cancelled, Req2 partial-frame+SLEEP cancelled, Req3 normal) ---
C1="$TDIR/cancel-real.log"
rm -f "$C1"
B5_TLATRACE_CANCEL="$C1" "$CTL" start "$DB" >/dev/null 2>&1
python3 - "$DB" "$C1" <<'PYEOF'
import os, pty, select, signal, subprocess, sys, time
db, logp = sys.argv[1], sys.argv[2]
env = dict(os.environ)
env["B5_TLATRACE_CANCEL"] = logp
m, s = pty.openpty()
p = subprocess.Popen(["csql", "-u", "dba", "--no-pager", db], stdin=s, stdout=s, stderr=s, preexec_fn=os.setsid, env=env, close_fds=True)
os.close(s)
def read_until(needle, timeout=15.0):
    buf = b""
    dl = time.time() + timeout
    while time.time() < dl:
        r, _, _ = select.select([m], [], [], 0.05)
        if r:
            buf += os.read(m, 65536)
            if needle.encode() in buf:
                return True, buf
    return False, buf
assert read_until("csql>")[0]
# Req 1: SLEEP(10) -> SIGINT
os.write(m, b"SELECT SLEEP(10);\n")
time.sleep(1.0)
os.kill(p.pid, signal.SIGINT)
assert read_until("csql>")[0]
# Req 2: partial frame (>1 MiB) + SLEEP(10) -> SIGINT after partial frame arrives
os.write(m, b"WITH RECURSIVE cte(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM cte WHERE n < 1500) SELECT n, REPEAT('Z', 1000) FROM cte; SELECT SLEEP(10);\n")
cbuf = b""
dl = time.time() + 10.0
while time.time() < dl:
    r, _, _ = select.select([m], [], [], 0.05)
    if r:
        cbuf += os.read(m, 65536)
        if len(cbuf) > 100000:
            break
time.sleep(0.8)
os.kill(p.pid, signal.SIGINT)
assert read_until("csql>")[0]
# Req 3: normal query after cancels (must succeed, no stale interrupt)
os.write(m, b"SELECT 4242;\n")
ok3, b3 = read_until("4242")
assert ok3 and read_until("csql>")[0]
os.write(m, b";exit\n")
p.wait(timeout=5)
os.close(m)
print("CAPTURE_CANCEL_OK")
PYEOF
"$CTL" stop "$DB" >/dev/null 2>&1

# --- Run 2: ThinCancel spoof_run (Req1 SLEEP + spoofed sid CANCEL ignored, Req2 normal) ---
C2="$TDIR/cancel-spoof.log"
rm -f "$C2"
B5_TLATRACE_CANCEL="$C2" "$CTL" start "$DB" >/dev/null 2>&1
python3 - "$DB" "$C2" <<'PYEOF'
import os, pty, select, socket, struct, subprocess, sys, time
db, logp = sys.argv[1], sys.argv[2]
env = dict(os.environ)
env["B5_TLATRACE_CANCEL"] = logp
sock_path = os.path.join(os.environ.get("CUBRID_TMP") or "/tmp", "CUBRID_adopt_" + db)
m, s = pty.openpty()
p = subprocess.Popen(["csql", "-u", "dba", "--no-pager", db], stdin=s, stdout=s, stderr=s, preexec_fn=os.setsid, env=env, close_fds=True)
os.close(s)
def read_until(needle, timeout=15.0):
    buf = b""
    dl = time.time() + timeout
    while time.time() < dl:
        r, _, _ = select.select([m], [], [], 0.05)
        if r:
            buf += os.read(m, 65536)
            if needle.encode() in buf:
                return True, buf
    return False, buf
assert read_until("csql>")[0]
os.write(m, b"SELECT SLEEP(2);\n")
time.sleep(0.6)
# Discover token from logp
tok = None
for line in open(logp):
    if "SendReq token=" in line:
        for part in line.split():
            if part.startswith("token="):
                tok = int(part.split("=")[1])
assert tok is not None
# Emit SpoofCancel event right before sending spoofed CANCEL with wrong session_id
ns = time.monotonic_ns() if hasattr(time, "monotonic_ns") else int(time.monotonic() * 1e9)
with open(logp, "a") as f:
    f.write("TLATRACE %d SpoofCancel token=%u\n" % (ns, tok))
sk = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sk.connect(sock_path)
body = struct.pack("<IIHBB", tok, 0xdeadbeef, 0, 1, 0)
sk.sendall(struct.pack("<III", 0x41444F50, 3, len(body)) + body)
_ = sk.recv(16)
sk.close()
assert read_until("csql>")[0]
os.write(m, b"SELECT 9999;\n")
ok2, _ = read_until("9999")
assert ok2 and read_until("csql>")[0]
os.write(m, b";exit\n")
p.wait(timeout=5)
os.close(m)
print("CAPTURE_SPOOF_OK")
PYEOF
"$CTL" stop "$DB" >/dev/null 2>&1

# --- Run 3: DirectConnectFd lifecycle_stop (reject early, commit+finish, commit+stop()) ---
F1="$TDIR/fd-lifecycle.log"
rm -f "$F1"
B5_TLATRACE_FD="$F1" "$CTL" start "$DB" >/dev/null 2>&1
python3 - "$DB" <<'PYEOF'
import os, socket, struct, subprocess, sys, time
db = sys.argv[1]
sock_path = os.path.join(os.environ.get("CUBRID_TMP") or "/tmp", "CUBRID_adopt_" + db)
# Conn 1: early reject (client_type=1)
hdr_drv = b"CUBRK" + bytes([1, 0x40 | 13, 0x03, 0, 0])
dbi = bytearray(628); dbi[0:len(db)] = db.encode(); dbi[32:35] = b"dba"; dbi[96:105] = b"thin_csql"
sk = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sk.connect(sock_path)
body = struct.pack("<i", 1) + hdr_drv + bytes(dbi)
sk.sendall(struct.pack("<III", 0x41444F50, 19, len(body)) + body)
_ = sk.recv(16)
sk.close()
time.sleep(0.3)
# Conn 2: normal thin csql commit + finish (reuses OS fd!)
subprocess.check_call(["csql", "-u", "dba", db, "-c", "SELECT 1;"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(0.3)
# Conn 3: active DIRECT_CONNECT when server stop() runs
p = subprocess.Popen(["csql", "-u", "dba", db, "-c", "SELECT SLEEP(10);"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(0.8)
print("ACTIVE_PID=%d" % p.pid)
PYEOF
"$CTL" stop "$DB" >/dev/null 2>&1
wait || true
echo "CAPTURED:"
wc -l "$C1" "$C2" "$F1"
