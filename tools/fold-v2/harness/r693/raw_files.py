#!/usr/bin/env python3
"""raw_files.py <host> <master port> <db> unloaddb <output dir> <prefix> <policy>
   raw_files.py <host> <master port> <db> loaddb <object file> <policy>      -- map ticket #693.
A hand-made client of the remote adoption path (see ../r682/raw_client.py) that sends a loaddb or unloaddb
request naming paths of the SERVER's host, and plays the tool for the file operations the server sends back
(CAS_CSQL_CHUNK_FILE). Policies: refuse (every operation answers EACCES), lie (an open succeeds, a read returns
the text of RAW_LIE, a write is swallowed). Prints one ASKED line for each operation the server sent and one
REPLY line: the request's status and its text. The server must open nothing itself: the caller checks its files."""
import os, socket, struct, sys

host, port, db, util = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
MAGIC = 0x41444F50
ctype = 7 if util == "unloaddb" else 21
OPS = {1: "open", 2: "read", 3: "write", 4: "close", 5: "remove", 6: "access", 7: "create-check"}
lie = os.environ.get("RAW_LIE", "%class [r693x] ([a])\n1\n").encode()


def net_header(type_, func, rid, size):
    return struct.pack("!iiiiiihHi", type_, 0, 0, -1, rid, 0, func, 0, size)


def packet(b):
    return struct.pack("!i", len(b)) + b


s = socket.create_connection((host, port), timeout=5)
s.settimeout(60)
arg = db.encode() + b"\0" + struct.pack("!i", ctype)
magic = bytes([0, 0, 0, 1, 0x20, 0x08, 0x11, 0x22]) + bytes(24)
s.sendall(packet(magic) + packet(net_header(1, 6, 1, len(arg))) + packet(net_header(2, 0, 1, len(arg))) + packet(arg))
hdr = bytearray(10)
hdr[0:5] = b"CUBRK"
hdr[5] = 1
hdr[6] = 0x40 | 13
hdr[7] = 0x80 | 0x40
info = struct.pack("=32s32s32s512s20s", db.encode(), b"dba", b"", b"thin_util:" + util.encode(), b"")
body = struct.pack("=B3s", ctype, b"") + bytes(hdr) + info
s.sendall(struct.pack("=III", MAGIC, 19, len(body)) + body)


def recvn(n):
    buf = b""
    while len(buf) < n:
        d = s.recv(n - len(buf))
        if not d:
            raise SystemExit("EOF after %d of %d bytes" % (len(buf), n))
        buf += d
    return buf


first = recvn(4)
if struct.unpack("=I", first)[0] == MAGIC and struct.unpack("=II", recvn(8)) == (22, 0):
    first = recvn(4)    # DIRECT_ACCEPT: the server took the connection, the session's connect reply follows
length = struct.unpack("!i", first)[0]
if length != 36:
    print("NO SESSION: first frame of", length, "bytes")
    sys.exit(1)
recvn(12 + 28)
arg_int = lambda v: struct.pack("!ii", 4, v)
arg_str = lambda b: struct.pack("!i", len(b) + 1) + b + b"\0"
if util == "unloaddb":
    outdir, prefix, policy = sys.argv[5], sys.argv[6], sys.argv[7]
    ints = [0x1000, 0, 100, 0, 0, -1, 0, 0]     # an output path; text format, no threads
    names = "\n".join(["", outdir, prefix, "dba", "unloaddb", ""]) + "\n"
    strs = [db.encode(), names.encode(), b"18\n/"]
else:
    objfile, policy = sys.argv[5], sys.argv[6]
    ints = [0, 5000, 10240, 0, 0, 0, 0, 0]
    names = "\n".join(["", "", "", objfile, "", "", "", "dba", "/"]) + "\n"
    strs = [db.encode(), names.encode(), b""]
req = bytes([52]) + arg_int(7) + arg_str(util.encode()) + b"".join(arg_int(v) for v in ints) + b"".join(arg_str(b) for b in strs)
s.sendall(struct.pack("!i", len(req)) + bytes(4) + req)

text = b""
handles = 0
while True:
    n = struct.unpack("!i", recvn(4))[0]
    reply = recvn(4 + n)[4:]
    first = struct.unpack("!i", reply[:4])[0]
    if first < 0:
        print("REPLY error frame", struct.unpack("!i", reply[4:8])[0], reply[8:].split(b"\0")[0].decode(errors="replace"))
        break
    status = struct.unpack("!i", reply[4:8])[0]
    pos, end = 9, False
    while pos < len(reply):
        tag = reply[pos]
        pos += 1
        if tag == 0:
            end = True
            break
        if tag == 7:
            break
        clen = struct.unpack("!i", reply[pos:pos + 4])[0]
        pos += 4
        chunk = reply[pos:pos + clen]
        pos += clen
        if tag in (1, 2, 4):
            text += chunk
        if tag == 11:
            op, handle, a1, a2, hi, lo = struct.unpack("!iiiiiI", chunk[:24])
            payload = chunk[24:]
            path = payload.split(b"\0")[0].decode(errors="replace") if op in (1, 5, 6, 7) else ""
            print("ASKED", OPS.get(op, op), path if path else "handle %d, %d bytes" % (handle, a1 if op == 2 else len(payload)))
            data = b""
            if policy == "refuse":
                st = -13
            elif op == 1:
                st, handles = handles, handles + 1
                data = struct.pack("!II", 0, len(lie))
            elif op == 2:
                off = (hi << 32) | lo
                data = lie[off:off + a1]
                st = len(data)
            elif op == 3:
                st = len(payload)
            else:
                st = 0
            s.sendall(struct.pack("!i", 4 + len(data)) + b"\xff" * 4 + struct.pack("!i", st) + data)
    if end:
        print("REPLY status", status, " | ".join(l for l in text.decode(errors="replace").split("\n") if l.strip())[:300])
        break
