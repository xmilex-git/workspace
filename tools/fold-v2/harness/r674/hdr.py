#!/usr/bin/env python3
# hdr.py HOST PORT DB MODE: the bytes of a JDBC SSL connect (driver header, ack, TLS, db_info).
#   MODE old    JDBC's header unchanged
#        bit7   bit 0x08 set in the function flags (byte 7), nothing else changed: what a develop broker makes of it
#        bit9   bit 0x01 set in the reserved byte 9
#        name   a driver that names its database before TLS (#674): bit 0x08 in byte 7; to the broker's 65536 it sends
#               the 32-byte name and reads the next reply: 0 starts TLS, 65537 a cleartext connect error, < 0 a code
# Prints each reply, then the connect reply's error, "CONNECTED pid=<n>", or "HEALTHCHECK answered".
import socket, ssl, struct, sys

host, port, db, mode = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
hdr = bytearray(b"CUBRS" + bytes([3, 0x40 | 13, 0x80 | 0x40, 0, 0]))  # UConnection.driverInfossl
if mode in ("bit7", "name"):
    hdr[7] |= 0x08
elif mode == "bit9":
    hdr[9] |= 0x01
s = socket.create_connection((host, port), timeout=30)
s.sendall(bytes(hdr))


def read_int(sock):
    b = b""
    while len(b) < 4:
        c = sock.recv(4 - len(b))
        if not c:
            raise EOFError("closed")
        b += c
    return struct.unpack(">i", b)[0]


def read_reply(read):
    ln = struct.unpack(">i", read(4))[0]
    rest = read(4 + ln)
    body = rest[4:]
    if ln == 0:
        return "HEALTHCHECK answered cas_info[0]=%d" % rest[0]
    first = struct.unpack(">i", body[:4])[0]
    if first < 0:
        errc = struct.unpack(">i", body[4:8])[0]
        return "ERR indicator=%d code=%d msg=%s" % (first, errc, body[8:].split(b"\0")[0].decode(errors="replace"))
    return "CONNECTED pid=%d" % first


def reader(sock):
    def read(n):
        b = b""
        while len(b) < n:
            c = sock.recv(n - len(b))
            if not c:
                raise EOFError("closed after %d of %d bytes" % (len(b), n))
            b += c
        return b
    return read


try:
    code = read_int(s)
    print("REPLY", code)
    if mode == "name" and code == 0x10000:
        s.sendall(db.encode().ljust(32, b"\0"))
        code = read_int(s)
        print("REPLY", code)
        if code == 0x10001:
            print(read_reply(reader(s)))
            sys.exit(1)
    if code != 0:
        sys.exit(1)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    t = ctx.wrap_socket(s, server_hostname=None)
    t.sendall(db.encode().ljust(32, b"\0") + b"dba".ljust(32, b"\0") + bytes(32) + bytes(512) + bytes(20))
    print(read_reply(reader(t)))
except (EOFError, OSError) as e:
    print("CLOSED:", e)
    sys.exit(1)
