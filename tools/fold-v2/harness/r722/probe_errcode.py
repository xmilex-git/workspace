#!/usr/bin/env python3
# probe_errcode.py <port> <db>: OBS lines of the error code a CAS answers for a FETCH of a handle that does not
# exist (CAS_ER_SRV_HANDLE, -10006; -1006 in the old numbering), for a driver header of protocol V13 without and with
# the renewed-error-code flag (driver info byte 7, BROKER_RENEWED_ERROR_CODE 0x80).
import os, struct, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "stream"))
import probe_stream_full as psf
from probe_stream_full import CasConn, arg

port, db = int(sys.argv[1]), sys.argv[2]
real_sendall = None


def fetch_missing(c):
    body = (struct.pack(">b", 8) + arg(struct.pack(">i", 99)) + arg(struct.pack(">i", 1)) + arg(struct.pack(">i", 5))
            + arg(bytes([0])) + arg(struct.pack(">i", 0)))
    _, reply = c.raw_req(body, "fetch")
    ind, code, _ = c.parse_err(reply)
    return "indicator=%d code=%d" % (ind, code)


orig = psf.socket.socket.sendall
for flag in (0x00, 0x80):
    def patched(self, data, *a, _flag=flag):
        if len(data) == 10 and data[:5] == b"CUBRK":
            data = data[:7] + bytes([_flag]) + data[8:]
        return orig(self, data, *a)
    psf.socket.socket.sendall = patched
    c = CasConn(port, db, "dba", "")
    psf.socket.socket.sendall = orig
    print("OBS header V13 flag=0x%02x: %s" % (flag, fetch_missing(c)), flush=True)
    c.close()
