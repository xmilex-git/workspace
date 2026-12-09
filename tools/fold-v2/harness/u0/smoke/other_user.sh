#!/bin/bash
# other_user.sh <install> <dbdir> <db> — map ticket #666: a thin command tool is taken only from the server's OS
# user. The same DIRECT_CONNECT frame of an admin utility (DBA, no password, the OS-user-trust flag) is sent to the
# server's local socket by this user and by `nobody` (sudo): the first gets a connect reply, the second
# is refused by the mode of the socket file (0700), and root, which that mode does not stop, gets HANDOFF_REJECT
# with NOT_AUTHORIZED (7). The home directory is 0700, so another user cannot run the tool itself.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/u0/smoke
OUT=$HERE/out-other-$(date +%s); mkdir -p "$OUT"
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/u0666.conf}
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
cp "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"
cleanup() { "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1; cp "$OUT/cubrid.conf.bak" "$INST/conf/cubrid.conf"; }
trap cleanup EXIT
(cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
export CUBRID_TMP=/data/ws666sock; mkdir -p $CUBRID_TMP	# outside the 0700 home, so that the refusal is the server's and not the directory's
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; exit 2; }
SOCK=$CUBRID_TMP/CUBRID_adopt_$DB
ls -l "$SOCK" | awk '{print "socket:", $1, $3, $NF}'
cat > "$OUT/probe.py" <<'PY'
import socket, struct, sys, os
sock, db = sys.argv[1], sys.argv[2]
hdr = bytearray(10); hdr[0:5] = b'CUBRK'; hdr[5] = 3; hdr[6] = 0x40 | 12; hdr[7] = 0x80 | 0x40; hdr[8] = 2   # trust the OS user
def field(s, n): return s.encode().ljust(n, b'\0')
info = field(db, 32) + field('DBA', 32) + field('', 32) + field('thin_util:lockdb', 512) + bytes(20)
body = bytes([7, 0, 0, 0]) + bytes(hdr) + info                      # client type 7 = admin utility
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.settimeout(10)
try:
    s.connect(sock)
except OSError as e:
    print(f'uid {os.getuid()}: connect refused by the socket file: {e.strerror}'); sys.exit(0)
s.sendall(struct.pack('=III', 0x41444F50, 19, len(body)) + body)   # DIRECT_CONNECT
first = s.recv(4, socket.MSG_WAITALL)
op = length = None
if struct.unpack('=I', first)[0] == 0x41444F50:
    op, length = struct.unpack('=II', s.recv(8, socket.MSG_WAITALL))
    if (op, length) == (22, 0):                                     # DIRECT_ACCEPT: the connect reply follows
        first = s.recv(4, socket.MSG_WAITALL); op = None
        if struct.unpack('=I', first)[0] == 0x41444F50:
            op, length = struct.unpack('=II', s.recv(8, socket.MSG_WAITALL))
if op is not None:
    reason = struct.unpack('=i', s.recv(4, socket.MSG_WAITALL))[0] if length == 4 else None
    print(f'uid {os.getuid()}: adoption frame op {op} reason {reason}')
else:
    print(f'uid {os.getuid()}: connect reply, length {struct.unpack(">i", first)[0]}')
PY
python3 "$OUT/probe.py" "$SOCK" "$DB"
/usr/bin/sudo -n -u nobody python3 - "$SOCK" "$DB" < "$OUT/probe.py"

# root passes the socket file's mode (0700, the server's user): the server itself refuses it (SO_PEERCRED)
/usr/bin/sudo -n python3 - "$SOCK" "$DB" < "$OUT/probe.py"
