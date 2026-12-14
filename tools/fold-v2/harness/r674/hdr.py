#!/usr/bin/env python3
# hdr.py HOST PORT DB FLAGBYTE FLAGBIT: the bytes of a JDBC SSL connect (driver header, ack, TLS, db_info) with one
# extra bit set in the 10-byte header: FLAGBYTE 7 (function flag) or 9 (reserved), FLAGBIT e.g. 0x08; 0 sends JDBC's
# header unchanged.  Prints the broker's first reply int, then the connect reply's error or "CONNECTED pid=<n>".
# #674: does a develop broker/CAS ignore a header bit a new driver would set to announce the database name?
import socket, ssl, struct, sys

host, port, db, fbyte, fbit = sys.argv[1], int(sys.argv[2]), sys.argv[3], int(sys.argv[4]), int(sys.argv[5], 0)
hdr = bytearray(b"CUBRS" + bytes([3, 0x40 | 13, 0x80 | 0x40, 0, 0]))  # UConnection.driverInfossl
hdr[fbyte] |= fbit
s = socket.create_connection((host, port), timeout=30)
s.sendall(bytes(hdr))
code = struct.unpack(">i", s.recv(4, socket.MSG_WAITALL))[0]
print("ACK", code)
if code != 0:
    sys.exit(1)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE
t = ctx.wrap_socket(s, server_hostname=None)
info = db.encode().ljust(32, b"\0") + b"dba".ljust(32, b"\0") + b"".ljust(32, b"\0") + b"".ljust(512, b"\0") + bytes(20)
t.sendall(info)


def readn(n):
    b = b""
    while len(b) < n:
        c = t.recv(n - len(b))
        if not c:
            raise EOFError("closed after %d of %d bytes" % (len(b), n))
        b += c
    return b


try:
    ln = struct.unpack(">i", readn(4))[0]
    body = readn(4 + ln)[4:]  # cas_info, then the body
except (EOFError, OSError) as e:
    print("REPLY none:", e)
    sys.exit(1)
first = struct.unpack(">i", body[:4])[0]
if first < 0:
    errc = struct.unpack(">i", body[4:8])[0]
    print("ERR indicator=%d code=%d msg=%s" % (first, errc, body[8:].split(b"\0")[0].decode(errors="replace")))
    sys.exit(1)
print("CONNECTED pid=%d" % first)
