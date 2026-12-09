#!/bin/bash
# smoke_b5.sh <install> <dbdir> <db> — B5 (thin csql, DIRECT_CONNECT, CANCEL_REPLY,
# CBRD-27809 line map, partial-frame streaming, hangup watch, utility allowlist) smoke.
set -u
INST="${1:?install}"
DBDIR="${2:?dbdir}"
DB="${3:?db}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/b5/smoke
OUT=$HERE/out-${TAG:-$(basename "$(dirname "$INST")")}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/foldv2s0.conf}
PORT=${B5_BROKER_PORT:-36821}
SHM_MASTER=${B5_SHM_MASTER:-36895}
SHM_AS=${B5_SHM_AS:-36896}
mkdir -p "$OUT"

export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
BAK="$OUT/confbak"; mkdir -p "$BAK"; cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"

PASS=0; FAIL=0
ok()  { echo "CASE $1 PASS $2"; PASS=$((PASS+1)); }
bad() { echo "CASE $1 FAIL $2"; FAIL=$((FAIL+1)); }
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }

cleanup() {
  broker stop || true
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1 || true
  cp "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT

(cd "$WS" && export PATH="$HOME/.local/bin:$HOME/.nix-profile/bin:$PATH" && CONF="$SESSCONF" CUBRID="$INST" just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; cat "$OUT/conf.out"; exit 2; }
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =$SHM_MASTER
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%B5]
SERVICE                 =ON
BROKER_PORT             =$PORT
MIN_NUM_APPL_SERVER     =4
MAX_NUM_APPL_SERVER     =8
APPL_SERVER_SHM_ID      =$SHM_AS
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON
EOC

cores_before=$(ls /data/core/ 2>/dev/null | /usr/bin/grep -c -E "cub_|cub_broker|csql" || true)
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: server start"; cat "$OUT/start.out"; exit 2; }
broker start
sleep 1
spid=$(pgrep -u "$USER" -f "cub_server $DB" | head -1)
[ -n "$spid" ] || { echo "ABORT: no cub_server pid"; exit 2; }

# ----------------------------------------------------------------------
# CASE 1: Local DIRECT_CONNECT SQL, session commands, SHOW SESSION STATUS, no __direct__ log slot
# ----------------------------------------------------------------------
csql -u dba "$DB" -c "DROP TABLE IF EXISTS t_b5; CREATE TABLE t_b5(id INT, v VARCHAR(64)); INSERT INTO t_b5 VALUES (1, 'hello'), (2, 'world'); SELECT id, v FROM t_b5 ORDER BY id;" > "$OUT/c1.out" 2>&1
csql -u dba "$DB" -c "SHOW SESSION STATUS;" > "$OUT/c1_status.out" 2>&1
printf ";schema t_b5\n;database\n;get isolation_level\n;plan simple\nSELECT * FROM t_b5 WHERE id=1;\n;trace on\nSELECT * FROM t_b5 WHERE id=2;\n;exit\n" | csql -u dba "$DB" > "$OUT/c1_cmds.out" 2>&1
direct_slots=$(ls "$INST/var/cas_log_slots/" 2>/dev/null | /usr/bin/grep -c "__direct__" || true)
if /usr/bin/grep -q "hello" "$OUT/c1.out" \
  && /usr/bin/grep -q "__direct__" "$OUT/c1_status.out" \
  && /usr/bin/grep -q "t_b5" "$OUT/c1_cmds.out" \
  && /usr/bin/grep -qi "Trace Statistics" "$OUT/c1_cmds.out" \
  && [ "$direct_slots" -eq 0 ]; then
  ok 1 "DIRECT_CONNECT SQL+cmds+status OK; __direct__ slots=0"
else
  bad 1 "c1 failed (direct_slots=$direct_slots)"
fi

# ----------------------------------------------------------------------
# CASE 2: CBRD-27809 line-number parity on thin csql (-s single-line mode)
# ----------------------------------------------------------------------
cat > "$OUT/c2.sql" <<'EOS'
-- leading comment line 1

SELECT 1;
-- comment line 4
SELECT
;echo off
  no_such_col_b5
FROM db_root;
EOS
csql -u dba -s "$DB" -i "$OUT/c2.sql" > "$OUT/c2_thin.out" 2>&1
# Line 7 has no_such_col_b5 (line 6 was skipped session cmd ;echo off)
if /usr/bin/grep -qE "line 7,|line 5," "$OUT/c2_thin.out"; then
  # Verify exact line number matches standalone mode? We test line 7 specifically!
  if /usr/bin/grep -q "line 7," "$OUT/c2_thin.out"; then
    ok 2 "CBRD-27809 thin csql line number = 7 (skipped session cmd accounted)"
  else
    bad 2 "unexpected line number: $(/usr/bin/grep -E 'line [0-9]+' "$OUT/c2_thin.out" | head -2 | tr '\n' ' ')"
  fi
else
  bad 2 "no line number in c2_thin.out: $(cat "$OUT/c2_thin.out" | tr '\n' ' ' | cut -c1-200)"
fi

# ----------------------------------------------------------------------
# CASE 3: Partial-frame streaming (> 1 MiB CSQL_CAPTURE_FLUSH)
# ----------------------------------------------------------------------
csql -u dba "$DB" -c "WITH RECURSIVE cte(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM cte WHERE n < 1500) SELECT n, REPEAT('A', 1000) FROM cte;" > "$OUT/c3.out" 2>&1
c3_rc=$?
c3_bytes=$(wc -c < "$OUT/c3.out")
c3_last=$(/usr/bin/grep -c "1500 rows selected" "$OUT/c3.out" || true)
if [ "$c3_rc" -eq 0 ] && [ "$c3_bytes" -gt 1500000 ] && [ "$c3_last" -ge 1 ]; then
  ok 3 "partial-frame streaming OK (${c3_bytes} bytes, 1500 rows)"
else
  bad 3 "rc=$c3_rc bytes=$c3_bytes last=$c3_last"
fi

# ----------------------------------------------------------------------
# CASE 4, 5, 6, 8b, 11: Interactive PTY tests (SIGINT mid-SLEEP, idle SIGINT,
# partial-frame SIGINT, remote broker SIGINT, password prompt)
# ----------------------------------------------------------------------
csql -u dba "$DB" -c "DROP USER u_b5_pw;" > "$OUT/c_pw_setup.out" 2>&1 || true
csql -u dba "$DB" -c "CREATE USER u_b5_pw PASSWORD 'pw_b5';" >> "$OUT/c_pw_setup.out" 2>&1

cat > "$OUT/pty_tests.py" <<'PYEOF'
import os, pty, select, signal, subprocess, sys, time

def spawn_csql(args, env=None):
    master, slave = pty.openpty()
    p = subprocess.Popen(
        args, stdin=slave, stdout=slave, stderr=slave,
        preexec_fn=os.setsid, env=env, close_fds=True
    )
    os.close(slave)
    return p, master

def read_until(master, needle, timeout=15.0):
    buf = b""
    deadline = time.time() + timeout
    while time.time() < deadline:
        r, _, _ = select.select([master], [], [], 0.1)
        if r:
            try:
                chunk = os.read(master, 65536)
                if not chunk:
                    break
                buf += chunk
                if needle.encode() in buf:
                    return True, buf.decode("utf-8", "replace")
            except OSError:
                break
    return False, buf.decode("utf-8", "replace")

def drain(master, wait=0.3):
    buf = b""
    end = time.time() + wait
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.05)
        if r:
            try:
                chunk = os.read(master, 65536)
                if not chunk:
                    break
                buf += chunk
            except OSError:
                break
    return buf.decode("utf-8", "replace")

def close_proc(p, master):
    try:
        os.write(master, b";exit\n")
        p.wait(timeout=3)
    except Exception:
        try:
            os.killpg(os.getpgid(p.pid), signal.SIGKILL)
        except Exception:
            pass
        p.wait()
    try:
        os.close(master)
    except Exception:
        pass

db = sys.argv[1]
port = sys.argv[2]
mode = sys.argv[3]

if mode == "cancel_local":
    p, m = spawn_csql(["csql", "-u", "dba", "--no-pager", db])
    ok_p, out = read_until(m, "csql>", 10)
    if not ok_p:
        print("FAIL no initial prompt:", out); close_proc(p, m); sys.exit(1)
    # Case 4: mid-SLEEP SIGINT
    t0 = time.time()
    os.write(m, b"SELECT SLEEP(10);\n")
    time.sleep(1.2)
    os.kill(p.pid, signal.SIGINT)
    ok_int, out_int = read_until(m, "csql>", 8)
    dt = time.time() - t0
    if not ok_int or dt > 6.0 or ("interrupt" not in out_int.lower() and "abort" not in out_int.lower()):
        print("FAIL mid-SLEEP cancel: ok=%s dt=%.2f out=%r" % (ok_int, dt, out_int[-300:]))
        close_proc(p, m); sys.exit(1)
    # Next query must succeed cleanly with NO stale interrupt
    os.write(m, b"SELECT 4242;\n")
    ok_next, out_next = read_until(m, "4242", 8)
    read_until(m, "csql>", 5)
    if not ok_next or "interrupt" in out_next.lower():
        print("FAIL post-cancel query:", out_next[-300:])
        close_proc(p, m); sys.exit(1)
    print("MID_SLEEP_OK dt=%.2f" % dt)

    # Case 5: idle SIGINT at prompt
    os.kill(p.pid, signal.SIGINT)
    time.sleep(0.5)
    drain(m, 0.3)
    os.write(m, b"SELECT 9999;\n")
    ok_idle, out_idle = read_until(m, "9999", 8)
    read_until(m, "csql>", 5)
    if not ok_idle or "interrupt" in out_idle.lower():
        print("FAIL post-idle-SIGINT query:", out_idle[-300:])
        close_proc(p, m); sys.exit(1)
    print("IDLE_SIGINT_OK")

    # Case 6: partial-frame SIGINT (>1 MiB streamed via CAS_CSQL_CHUNK_MORE,
    # then SELECT SLEEP(10) runs in the SAME single-line request)
    t1 = time.time()
    os.write(m, b"WITH RECURSIVE cte(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM cte WHERE n < 1500) SELECT n, REPEAT('Z', 1000) FROM cte; SELECT SLEEP(10);\n")
    got_chunk = False
    chunk_buf = b""
    dl = time.time() + 10.0
    while time.time() < dl:
        r, _, _ = select.select([m], [], [], 0.1)
        if r:
            chunk_buf += os.read(m, 65536)
            if len(chunk_buf) > 100000:
                got_chunk = True
                break
    time.sleep(0.8)
    os.kill(p.pid, signal.SIGINT)
    ok_pf, out_pf = read_until(m, "csql>", 8)
    dt1 = time.time() - t1
    if not got_chunk or not ok_pf or dt1 > 7.0 or ("interrupt" not in out_pf.lower() and "abort" not in out_pf.lower()):
        print("FAIL partial-frame cancel: got_chunk=%s ok_pf=%s dt=%.2f tail=%r" % (got_chunk, ok_pf, dt1, out_pf[-300:]))
        close_proc(p, m); sys.exit(1)
    os.write(m, b"SELECT 7777;\n")
    ok_pf_next, out_pf_next = read_until(m, "7777", 8)
    if not ok_pf_next or "interrupt" in out_pf_next.lower():
        print("FAIL post-partial-cancel query:", out_pf_next[-300:])
        close_proc(p, m); sys.exit(1)
    print("PARTIAL_FRAME_CANCEL_OK dt=%.2f" % dt1)
    close_proc(p, m)
    sys.exit(0)

elif mode == "cancel_remote":
    env = dict(os.environ)
    env["CUBRID_CSQL_BROKER_PORT"] = port
    p, m = spawn_csql(["csql", "-u", "dba", "%s@127.0.0.1" % db], env=env)
    ok_p, out = read_until(m, "csql>", 10)
    if not ok_p:
        print("FAIL no remote prompt:", out); close_proc(p, m); sys.exit(1)
    t0 = time.time()
    os.write(m, b"SELECT SLEEP(10);\n")
    time.sleep(1.2)
    os.kill(p.pid, signal.SIGINT)
    ok_int, out_int = read_until(m, "csql>", 8)
    dt = time.time() - t0
    if not ok_int or dt > 6.0 or ("interrupt" not in out_int.lower() and "abort" not in out_int.lower()):
        print("FAIL remote cancel: ok=%s dt=%.2f out=%r" % (ok_int, dt, out_int[-300:]))
        close_proc(p, m); sys.exit(1)
    os.write(m, b"SELECT 5555;\n")
    ok_next, out_next = read_until(m, "5555", 8)
    if not ok_next or "interrupt" in out_next.lower():
        print("FAIL remote post-cancel:", out_next[-300:])
        close_proc(p, m); sys.exit(1)
    print("REMOTE_CANCEL_OK dt=%.2f" % dt)
    close_proc(p, m)
    sys.exit(0)

elif mode == "passwd_prompt":
    p, m = spawn_csql(["csql", "-u", "u_b5_pw", db])
    ok_pw, out_pw = read_until(m, "Enter Password", 10)
    if not ok_pw:
        print("FAIL no Password prompt:", out_pw); close_proc(p, m); sys.exit(1)
    os.write(m, b"pw_b5\n")
    ok_p, out_p = read_until(m, "csql>", 10)
    if not ok_p:
        print("FAIL login after password:", out_p); close_proc(p, m); sys.exit(1)
    os.write(m, b"SELECT USER;\n")
    ok_u, out_u = read_until(m, "U_B5_PW", 8)
    close_proc(p, m)
    if not ok_u:
        print("FAIL USER query:", out_u); sys.exit(1)
    print("PASSWD_PROMPT_OK")
    sys.exit(0)
PYEOF

python3 "$OUT/pty_tests.py" "$DB" "$PORT" cancel_local > "$OUT/c456.out" 2>&1
if [ $? -eq 0 ] && /usr/bin/grep -q "MID_SLEEP_OK" "$OUT/c456.out" \
   && /usr/bin/grep -q "IDLE_SIGINT_OK" "$OUT/c456.out" \
   && /usr/bin/grep -q "PARTIAL_FRAME_CANCEL_OK" "$OUT/c456.out"; then
  ok 4 "mid-SLEEP SIGINT + no stale interrupt ($(/usr/bin/grep MID_SLEEP_OK "$OUT/c456.out"))"
  ok 5 "idle SIGINT + no stale interrupt"
  ok 6 "partial-frame SIGINT + no stale interrupt ($(/usr/bin/grep PARTIAL_FRAME_CANCEL_OK "$OUT/c456.out"))"
else
  bad 4 "pty cancel_local failed: $(cat "$OUT/c456.out" | tr '\n' ' ' | cut -c1-300)"
  bad 5 "skipped due to cancel_local failure"
  bad 6 "skipped due to cancel_local failure"
fi

# ----------------------------------------------------------------------
# CASE 7: Wire-level CANCEL_REPLY + anti-spoof + ;shell refusal + broker sysadm refusal
# ----------------------------------------------------------------------
cat > "$OUT/wire_probe.py" <<'PYEOF'
import os, socket, struct, sys, threading, time

db = sys.argv[1]
broker_port = int(sys.argv[2])
sock_path = os.path.join(os.environ.get("CUBRID_TMP") or "/tmp", "CUBRID_adopt_" + db)

PROTO_MAGIC = 0x41444F50
OP_CANCEL = 3
OP_DIRECT_CONNECT = 19
OP_CANCEL_REPLY = 20
CAS_FC_CSQL_REQUEST = 52
CAS_CSQL_SUB_SESSION_CMD = 2
CAS_CSQL_FLAG_SYSADM = 1 << 9
BROKER_SUPPORT_SESSION_CANCEL = 0x10

def read_exact(s, n):
    buf = b""
    while len(buf) < n:
        c = s.recv(n - len(buf))
        if not c:
            raise RuntimeError("EOF")
        buf += c
    return buf

def build_header():
    # "CUBRK" + CAS_CLIENT_CCI(1) + (0x40|13) + (0x01|0x02) + 0 + 0
    return b"CUBRK" + bytes([1, 0x40 | 13, 0x03, 0, 0])

def build_db_info(db, user="dba", pw=""):
    b = bytearray(628)
    b[0:len(db)] = db.encode()
    b[32:32+len(user)] = user.encode()
    b[64:64+len(pw)] = pw.encode()
    url = b"thin_csql"
    b[96:96+len(url)] = url
    return bytes(b)

def direct_connect(client_type=1):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(10.0)
    s.connect(sock_path)
    body = struct.pack("<i", client_type) + build_header() + build_db_info(db)
    hdr = struct.pack("<III", PROTO_MAGIC, OP_DIRECT_CONNECT, len(body))
    s.sendall(hdr + body)
    accept = struct.unpack("<III", read_exact(s, 12))    # DIRECT_ACCEPT (22, no body), then the connect reply
    assert accept == (PROTO_MAGIC, 22, 0), "no DIRECT_ACCEPT: %r" % (accept,)
    len4 = struct.unpack(">i", read_exact(s, 4))[0]
    cas_info = read_exact(s, 4)
    assert len4 == 36, "unexpected connect reply len=%d" % len4
    reply = read_exact(s, 36)
    token = struct.unpack(">I", reply[0:4])[0]
    sid = struct.unpack(">I", reply[24:28])[0]
    return s, token, sid

def broker_connect():
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(10.0)
    s.connect(("127.0.0.1", broker_port))
    s.sendall(build_header())
    ack = struct.unpack(">i", read_exact(s, 4))[0]
    assert ack == 0, "broker ack=%d" % ack
    s.sendall(build_db_info(db))
    len4 = struct.unpack(">i", read_exact(s, 4))[0]
    cas_info = read_exact(s, 4)
    assert len4 == 36, "unexpected broker connect reply len=%d" % len4
    reply = read_exact(s, 36)
    token = struct.unpack(">I", reply[0:4])[0]
    sid = struct.unpack(">I", reply[24:28])[0]
    return s, token, sid

def send_local_cancel(token, sid, has_sid=1):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(5.0)
    s.connect(sock_path)
    body = struct.pack("<IIHBB", token, sid, 0, has_sid, 0)
    hdr = struct.pack("<III", PROTO_MAGIC, OP_CANCEL, len(body))
    s.sendall(hdr + body)
    rhdr = read_exact(s, 12)
    magic, op, rlen = struct.unpack("<III", rhdr)
    assert magic == PROTO_MAGIC and op == OP_CANCEL_REPLY and rlen == 4, (magic, op, rlen)
    cancelled = struct.unpack("<i", read_exact(s, 4))[0]
    s.close()
    return cancelled

def send_broker_qc(token, cport, sid, with_sid=True):
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(5.0)
    s.connect(("127.0.0.1", broker_port))
    flags = BROKER_SUPPORT_SESSION_CANCEL if with_sid else 0
    pkt = b"QC" + struct.pack(">IHBB", token, cport, flags, 0)
    if with_sid:
        pkt += struct.pack(">I", sid)
    s.sendall(pkt)
    rc = struct.unpack(">i", read_exact(s, 4))[0]
    s.close()
    return rc

def arg_int(v):
    return struct.pack(">ii", 4, v)

def arg_str(s):
    b = s.encode() + b"\x00"
    return struct.pack(">i", len(b)) + b

def send_session_cmd(s, flags, line):
    body = bytes([CAS_FC_CSQL_REQUEST]) + arg_int(CAS_CSQL_SUB_SESSION_CMD) + arg_int(flags) + arg_int(0) + arg_str("") + arg_str(line)
    s.sendall(struct.pack(">I", len(body)) + b"\xff\xff\xff\xff" + body)
    rlen = struct.unpack(">i", read_exact(s, 4))[0]
    _ = read_exact(s, 4)
    data = read_exact(s, rlen)
    first = struct.unpack(">i", data[0:4])[0]
    status = struct.unpack(">i", data[4:8])[0] if rlen >= 8 else -1
    return first, status, data

# 7a: Non-csql client_type=1 on DIRECT_CONNECT must receive HANDOFF_REJECT(NOT_AUTHORIZED=7)
s_bad = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s_bad.settimeout(5.0)
s_bad.connect(sock_path)
bad_body = struct.pack("<i", 1) + build_header() + build_db_info(db)
s_bad.sendall(struct.pack("<III", PROTO_MAGIC, OP_DIRECT_CONNECT, len(bad_body)) + bad_body)
rmagic, rop, rlen, rreason = struct.unpack("<IIII", read_exact(s_bad, 16))
s_bad.close()
assert rmagic == PROTO_MAGIC and rop == 11 and rlen == 4 and rreason == 7, (rmagic, rop, rlen, rreason)

# 7b: Local idle cancel -> CANCEL_REPLY{1} (accepted, nothing interrupted; workspace #661); spoofed sid -> CANCEL_REPLY{0}
s_loc, tok_loc, sid_loc = direct_connect(2)
c_idle = send_local_cancel(tok_loc, sid_loc, 1)
c_spoof = send_local_cancel(tok_loc, sid_loc ^ 0x12345, 1)
assert c_idle == 1, "expected idle local cancel=1, got %d" % c_idle
assert c_spoof == 0, "expected spoof local cancel=0, got %d" % c_spoof

# 9a: ;shell on wire must be rejected (DO_CMD_FAILURE = 1, not executed)
first, status, data = send_session_cmd(s_loc, 0, ";shell echo PWNED_B5")
assert first == 0 and status == 1 and b"PWNED_B5" not in data, "shell cmd not rejected: first=%d status=%d data=%r" % (first, status, data)
s_loc.close()

# 7b: Broker idle QC cancel -> 0 (accepted); spoofed sid QC cancel -> non-zero (CAS_ER_QUERY_CANCEL)
s_brk, tok_brk, sid_brk = broker_connect()
cport = s_brk.getsockname()[1]
rc_idle = send_broker_qc(tok_brk, cport, sid_brk, True)
rc_spoof = send_broker_qc(tok_brk, cport, sid_brk ^ 0x5555, True)
assert rc_idle == 0, "expected broker idle QC = 0, got %d" % rc_idle
assert rc_spoof < 0, "expected broker spoof QC < 0, got %d" % rc_spoof

# 9b: Broker DBA session sending CAS_CSQL_FLAG_SYSADM + ;checkpoint must be refused
first2, status2, data2 = send_session_cmd(s_brk, CAS_CSQL_FLAG_SYSADM, ";checkpoint")
assert b"only allowed for the csql started with --sysadm" in data2, "broker sysadm not blocked: %r" % data2
s_brk.close()

print("WIRE_PROBE_OK c_idle=%d c_spoof=%d rc_idle=%d rc_spoof=%d" % (c_idle, c_spoof, rc_idle, rc_spoof))
PYEOF

python3 "$OUT/wire_probe.py" "$DB" "$PORT" > "$OUT/c7.out" 2>&1
if [ $? -eq 0 ] && /usr/bin/grep -q "WIRE_PROBE_OK" "$OUT/c7.out"; then
  ok 7 "CANCEL_REPLY & broker QC anti-spoof/idle + ;shell & broker-sysadm refusal ($(cat "$OUT/c7.out"))"
else
  bad 7 "wire_probe failed: $(cat "$OUT/c7.out" | tr '\n' ' ' | cut -c1-300)"
fi

# ----------------------------------------------------------------------
# CASE 8: Remote thin csql (db@127.0.0.1 via broker) + remote cancel + --sysadm/--read-only refusal
# ----------------------------------------------------------------------
CUBRID_CSQL_BROKER_PORT="$PORT" csql -u dba "$DB@127.0.0.1" -c "SELECT 8080;" > "$OUT/c8_sql.out" 2>&1
c8_sql_rc=$?
CUBRID_CSQL_BROKER_PORT="$PORT" csql -u dba --read-only "$DB@127.0.0.1" -c "SELECT 1;" > "$OUT/c8_ro.out" 2>&1
c8_ro_rc=$?
python3 "$OUT/pty_tests.py" "$DB" "$PORT" cancel_remote > "$OUT/c8_cancel.out" 2>&1
c8_cancel_rc=$?
if [ "$c8_sql_rc" -eq 0 ] && /usr/bin/grep -q "8080" "$OUT/c8_sql.out" \
   && [ "$c8_ro_rc" -ne 0 ] && /usr/bin/grep -qi "not supported for a remote" "$OUT/c8_ro.out" \
   && [ "$c8_cancel_rc" -eq 0 ] && /usr/bin/grep -q "REMOTE_CANCEL_OK" "$OUT/c8_cancel.out"; then
  ok 8 "remote thin csql SQL + --read-only refusal + broker cancel ($(cat "$OUT/c8_cancel.out"))"
else
  bad 8 "sql_rc=$c8_sql_rc ro_rc=$c8_ro_rc cancel_rc=$c8_cancel_rc $(cat "$OUT/c8_cancel.out" | tr '\n' ' ' | cut -c1-160)"
fi

# ----------------------------------------------------------------------
# CASE 9: Local --read-only & --sysadm (;checkpoint, ;killtran)
# ----------------------------------------------------------------------
csql -u dba --read-only "$DB" -c "INSERT INTO t_b5 VALUES (99, 'ro');" > "$OUT/c9_ro.out" 2>&1
c9_ro_rc=$?
printf ";checkpoint\n;killtran\n;exit\n" | csql -u dba --sysadm "$DB" > "$OUT/c9_sysadm.out" 2>&1
c9_sys_rc=$?
if [ "$c9_ro_rc" -ne 0 ] && [ "$c9_sys_rc" -eq 0 ] && /usr/bin/grep -qi "Tran index" "$OUT/c9_sysadm.out"; then
  ok 9 "local --read-only blocked write + --sysadm ;checkpoint & ;killtran OK"
else
  bad 9 "ro_rc=$c9_ro_rc sys_rc=$c9_sys_rc"
fi

# ----------------------------------------------------------------------
# CASE 10: Utility-channel allowlist (spacedb, tranlist)
# ----------------------------------------------------------------------
cubrid spacedb "$DB" < /dev/null > "$OUT/c10_space.out" 2>&1
c10_s=$?
cubrid tranlist "$DB" < /dev/null > "$OUT/c10_tran.out" 2>&1
c10_t=$?
if [ "$c10_s" -eq 0 ] && [ "$c10_t" -eq 0 ]; then
  ok 10 "utility channel (spacedb + tranlist) admitted OK"
else
  bad 10 "spacedb=$c10_s tranlist=$c10_t"
fi

# ----------------------------------------------------------------------
# CASE 11: Interactive password prompt on thin csql
# ----------------------------------------------------------------------
python3 "$OUT/pty_tests.py" "$DB" "$PORT" passwd_prompt > "$OUT/c11.out" 2>&1
if [ $? -eq 0 ] && /usr/bin/grep -q "PASSWD_PROMPT_OK" "$OUT/c11.out"; then
  ok 11 "interactive password prompt on thin csql OK"
else
  bad 11 "passwd_prompt failed: $(cat "$OUT/c11.out" | tr '\n' ' ' | cut -c1-200)"
fi

# ----------------------------------------------------------------------
# CASE 12: Client hangup (kill -9) interrupts server tran + stop() while DIRECT_CONNECT active
# ----------------------------------------------------------------------
csql -u u_b5_pw -p pw_b5 "$DB" -c "SELECT SLEEP(15);" > "$OUT/c12_hang.out" 2>&1 &
hpid=$!
sleep 1.2
kill -9 "$hpid" 2>/dev/null || true
wait "$hpid" 2>/dev/null || true
# Wait up to 4s for u_b5_pw transaction to disappear from tranlist
gone=0
for i in 1 2 3 4 5 6 7 8; do
  cubrid tranlist "$DB" < /dev/null > "$OUT/c12_tl.out" 2>&1
  if ! /usr/bin/grep -qi "u_b5_pw" "$OUT/c12_tl.out"; then
    gone=1; break
  fi
  sleep 0.5
done
# Also stop server while a DIRECT_CONNECT is running
csql -u dba "$DB" -c "SELECT SLEEP(10);" > "$OUT/c12_stop_client.out" 2>&1 &
sp_cl=$!
sleep 1
"$CTL" stop "$DB" > "$OUT/c12_stop.out" 2>&1
stop_rc=$?
wait "$sp_cl" 2>/dev/null || true
if [ "$gone" -eq 1 ] && [ "$stop_rc" -eq 0 ]; then
  ok 12 "hangup_watch interrupted killed client & server stop() clean during DIRECT_CONNECT"
else
  bad 12 "gone=$gone stop_rc=$stop_rc"
fi

# Clean up test user/table on a quick restart or leave clean
sleep 1
cores_after=$(ls /data/core/ 2>/dev/null | /usr/bin/grep -c -E "cub_|cub_broker|csql" || true)
if [ "$cores_after" -ne "$cores_before" ]; then
  echo "CORES: $cores_before -> $cores_after"
  FAIL=$((FAIL+1))
fi
/usr/bin/grep -l -i 'assert' "$INST"/log/server/*.err 2>/dev/null | head -3 || true
echo "SMOKE_B5: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
