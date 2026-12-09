#!/usr/bin/env python3
"""raw_client.py <host> <master port> <db> <mode> [client_type user passwd mark] -- map ticket #682.
A hand-made client of the remote adoption path: cub_master's magic and FOLD_REQUEST, then one first frame.
Modes: silent (no frame), hello (a broker's op), badcancel (a CANCEL that names no session),
nosidcancel (a CANCEL by the token alone),
connect (a DIRECT_CONNECT with the given client type; mark 2 = "DBA on the word of my OS user"),
utility (connect, then a lockdb request on the session).
Prints one line: what came back and how long it took, as a class (fast < 2 s, limit 3..9 s, slow)."""
import socket, struct, sys, time

host, port, db, mode = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
ctype = int(sys.argv[5]) if len(sys.argv) > 5 else 7
user = sys.argv[6] if len(sys.argv) > 6 else "dba"
passwd = sys.argv[7] if len(sys.argv) > 7 else ""
mark = int(sys.argv[8]) if len(sys.argv) > 8 else 0
PROTO = int(sys.argv[9]) if len(sys.argv) > 9 else 13
MAGIC = 0x41444F50

def net_header(type_, func, rid, size):
    # type, version, host_id, transaction_id, request_id, db_error, function_code, flags, buffer_size
    return struct.pack("!iiiiiihHi", type_, 0, 0, -1, rid, 0, func, 0, size)

def packet(b):
    return struct.pack("!i", len(b)) + b

import os
bind = os.environ.get("RAW_BIND")
s = socket.create_connection((host, port), timeout=5, source_address=(bind, 0) if bind else None)
s.settimeout(20)
arg = db.encode() + b"\0" + struct.pack("!i", ctype)
magic = bytes([0, 0, 0, 1, 0x20, 0x08, 0x11, 0x22]) + bytes(24)
s.sendall(packet(magic) + packet(net_header(1, 6, 1, len(arg))) + packet(net_header(2, 0, 1, len(arg))) + packet(arg))

if mode == "hello":
    s.sendall(struct.pack("=III", MAGIC, 1, 36) + struct.pack("=I32s", 3, b"probe"))
elif mode == "nosidcancel":
    s.sendall(struct.pack("=III", MAGIC, 3, 12) + struct.pack("=IIHBB", 1, 0, 0, 0, 0))
elif mode == "badcancel":
    s.sendall(struct.pack("=III", MAGIC, 3, 12) + struct.pack("=IIHBB", 1, 1, 0, 1, 0))
elif mode in ("connect", "utility"):
    hdr = bytearray(10)
    hdr[0:5] = b"CUBRK"
    hdr[5] = 1
    hdr[6] = 0x40 | PROTO
    hdr[7] = 0x80 | 0x40
    hdr[8] = mark
    url = b"thin_util:probe" if ctype == 7 else b"thin_csql"
    info = struct.pack("=32s32s32s512s20s", db.encode(), user.encode(), passwd.encode(), url, b"")
    body = struct.pack("=B3s", ctype, b"") + bytes(hdr) + info
    s.sendall(struct.pack("=III", MAGIC, 19, len(body)) + body)

t0 = time.time()
def recvn(n):
    buf = b""
    while len(buf) < n:
        try:
            d = s.recv(n - len(buf))
        except socket.timeout:
            return None
        if not d:
            return buf
        buf += d
    return buf

first = recvn(4)
accept = None
if first is not None and len(first) == 4 and struct.unpack("=I", first)[0] == MAGIC:
    accept = recvn(8)
    if accept is not None and len(accept) == 8 and struct.unpack("=II", accept) == (22, 0):
        first, accept = recvn(4), None   # DIRECT_ACCEPT: the server took the connection, its session answers next
dt = time.time() - t0
when = "fast" if dt < 2 else ("limit" if 3 <= dt <= 9 else "slow")
if first is None:
    print("NOTHING for 20 s")
elif len(first) < 4:
    print("EOF", when)
elif struct.unpack("=I", first)[0] == MAGIC:
    op, length = struct.unpack("=II", accept if accept is not None else recvn(8))
    val = struct.unpack("=i", recvn(4))[0] if length == 4 else None
    print("FRAME op", op, "value", val, when)
else:
    length = struct.unpack("!i", first)[0]
    rest = recvn(12)   # cas_info, then an error frame's indicator and code
    if length == 32 and rest is not None and len(rest) >= 4 and struct.unpack("!i", rest[:4])[0] == 2:
        print("MASTER_REJECT", when)
    else:
        code = struct.unpack("!i", rest[8:12])[0] if rest is not None and len(rest) == 12 and length != 36 else 0
        if mode == "utility" and length == 36:
            # the session is up: a lockdb request as csql_wire_utility () frames it, and what its reply says
            recvn(28)
            arg_int = lambda v: struct.pack("!ii", 4, v)
            arg_str = lambda b: struct.pack("!i", len(b) + 1) + b + b"\0"
            util = os.environ.get("RAW_UTIL", "lockdb").encode()
            req = bytes([52]) + arg_int(7) + arg_str(util) + arg_int(0) * 8 + arg_str(b"") * 3
            s.sendall(struct.pack("!i", len(req)) + bytes(4) + req)
            n = struct.unpack("!i", recvn(4))[0]
            reply = recvn(4 + n)
            print("UTILITY", "refused: not from another host" if b"another host" in reply else
                  "refused: DBA only" if b"DBA" in reply and b"Lock Table" not in reply else
                  ("ran" if b"Lock Table" in reply else "other %d bytes" % n))
        else:
            print("REPLY", "session" if length == 36 else "error %d" % code, when)
