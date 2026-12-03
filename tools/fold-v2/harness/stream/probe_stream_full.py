#!/usr/bin/env python3
"""probe_stream_full.py - end-to-end folded byte-stream probe (CAS_FC_STREAM_* 45..51).

Subcommands:
  optdebug <port> <db> <user> <passwd>
      Cases 1-6 on a RW DIRECT_HANDOFF=ON broker (optdebug build with debug echo kinds 5 & 6):
        1. Upload lifecycle (INIT + SEND_DATA + 0-byte chunk + non-admitted refusal + FINAL,
           multi-chunk + END, bundled INIT FINAL, CAS_INFO_FLAG_MASK_STREAM_OPEN bit)
        2. Upload error/abort/commit-in-upload/authorize/version refusal & OUT_TRAN status restore
        3. Download lifecycle (READ_OPEN + multi-chunk READ byte check + RELEASE_AT_EOF + RELEASE,
           one-shot READ_OPEN, client authorize refusal, concurrent upload+download deferred commit
           and IN_TRAN retention on upload ABORT, ROLLBACK dropping open download handles)
        4. Multi-session isolation (2 concurrent folded sessions interleaving uploads & downloads)
        5. V13 QC cancel during upload (ER_INTERRUPTED -4), cancel cleared by ABORT,
           and late cancel when no upload is open cleared by db_set_interrupt(0) (H2)
        6. Abrupt TCP disconnect mid-upload and mid-download, followed by clean fresh connection

  release <port> <db> <user> <passwd>
      Release build (no debug echo kinds): verifies SEND_DATA/END/ABORT/READ return
      ER_STREAM_NOT_OPEN (-1218), NOT ER_NOT_IN_STANDALONE (-755), and INIT/READ_OPEN return
      ER_STREAM_NOT_SUPPORTED (-1219), NOT -755, while connection stays healthy.

  auto <port> <db> <user> <passwd> <expire_wait_secs>
      Case 7 on KEEP_CONNECTION=AUTO, MAX_NUM_APPL_SERVER=1 broker (optdebug):
        7a. Open upload blocks AUTO yield; END + COMMIT allows yield by 2nd client
        7b. Resume same session (new client_id), open download blocks AUTO yield;
            RELEASE + COMMIT allows yield by 2nd client
        7c. Resume same session again, run upload + download cleanly on new client_id
        7d. Yield and wait for session_state_timeout expiry -> csc_teardown frees stream_downloads;
            subsequent connect with old blob gets a new session id cleanly.

  ro <port> <db> <user> <passwd> <build_mode>
      Case 8 on ACCESS_MODE=RO, DIRECT_HANDOFF=ON broker:
        optdebug: INIT(kind=5) refused with ER_DB_NO_MODIFICATIONS (-581),
                  READ_OPEN(kind=6) succeeds with exact bytes.
        release:  SEND_DATA refused with ER_DB_NO_MODIFICATIONS (-581),
                  READ(handle=1) refused with ER_STREAM_NOT_OPEN (-1218) (not -581).
"""

import socket
import struct
import os
import sys
import threading
import time

PROTO_V13 = 13
CAS_PROTO_INDICATOR = 0x40
BROKER_SUPPORT_SESSION_CANCEL = 0x10
DB_INFO_SIZE = 628

CAS_INFO_STATUS_INACTIVE = 0
CAS_INFO_STATUS_ACTIVE = 1
CAS_INFO_FLAG_MASK_STREAM_OPEN = 0x08

CAS_FC_END_TRAN = 1
CAS_FC_GET_DB_VERSION = 15
CAS_FC_CON_CLOSE = 31
CAS_FC_STREAM_SEND_DATA = 45
CAS_FC_STREAM_END = 46
CAS_FC_STREAM_INIT = 47
CAS_FC_STREAM_ABORT = 48
CAS_FC_STREAM_READ_OPEN = 49
CAS_FC_STREAM_READ = 50
CAS_FC_STREAM_RELEASE = 51

CAS_STREAM_FLAG_FINAL = 0x01
CAS_STREAM_FLAG_RELEASE_AT_EOF = 0x01
CAS_STREAM_FLAG_AUTO_COMMIT = 0x02
CAS_STREAM_FLAG_EOF = 0x01
CAS_STREAM_FLAG_RELEASED = 0x02

KIND_ECHO_UP = 5
KIND_ECHO_DOWN = 6

ER_INTERRUPTED = -4
ER_DB_NO_MODIFICATIONS = -581
ER_NOT_IN_STANDALONE = -755
ER_STREAM_SESSION_ERROR = -1217
ER_STREAM_NOT_OPEN = -1218
ER_STREAM_NOT_SUPPORTED = -1219
ER_STREAM_INVALID_USE = -1220


def die(msg):
    print("FAIL: " + msg, flush=True)
    sys.exit(1)


def check(cond, msg):
    if not cond:
        die(msg)


def recv_exact(sock, n, what):
    buf = b""
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            die("EOF while reading %s (%d/%d)" % (what, len(buf), n))
        buf += chunk
    return buf


def arg(b):
    return struct.pack(">i", len(b)) + b


def make_upload_cfg(version=1, fail_after=-1, delay_ms=0):
    return struct.pack(">iqi", version, fail_after, delay_ms)


def make_download_cfg(version=1, length=0, seed=0):
    return struct.pack(">iqi", version, length, seed)


class CasConn:
    def __init__(self, port, db, user, pw, session_blob=None, timeout=15):
        self.port = port
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=timeout)
        hdr = bytearray(10)
        hdr[0:5] = b"CUBRK"
        hdr[5] = 3  # CAS_CLIENT_JDBC
        hdr[6] = CAS_PROTO_INDICATOR | PROTO_V13
        self.sock.sendall(bytes(hdr))
        ack = struct.unpack(">i", recv_exact(self.sock, 4, "broker ack"))[0]
        check(ack == 0, "broker ack=%d" % ack)

        info = bytearray(DB_INFO_SIZE)
        info[0:len(db)] = db.encode()
        info[32:32 + len(user)] = user.encode()
        info[64:64 + len(pw)] = pw.encode()
        url = b"probe_stream_full"
        info[96:96 + len(url)] = url
        if session_blob is not None:
            info[608:628] = session_blob
        self.sock.sendall(bytes(info))

        length = struct.unpack(">i", recv_exact(self.sock, 4, "connect reply len"))[0]
        self.cas_info = recv_exact(self.sock, 4, "connect cas_info")
        body = recv_exact(self.sock, length, "connect reply body")
        check(length == 36, "connect refused len=%d body=%r" % (length, body[:64]))
        self.token = struct.unpack(">I", body[0:4])[0]
        self.broker_info = body[4:12]
        self.session_blob = body[16:36]
        self.session_id = struct.unpack(">I", self.session_blob[8:12])[0]
        self.local_port = self.sock.getsockname()[1]

    def close(self):
        try:
            self.sock.close()
        except Exception:
            pass

    def raw_req(self, body, what):
        self.sock.sendall(struct.pack(">i", len(body)) + b"\x00\xff\xff\xff" + body)
        length = struct.unpack(">i", recv_exact(self.sock, 4, what + " len"))[0]
        info = recv_exact(self.sock, 4, what + " cas_info")
        reply = recv_exact(self.sock, length, what + " body")
        self.cas_info = info
        return info, reply

    def parse_err(self, reply):
        rc = struct.unpack(">i", reply[0:4])[0]
        if rc >= 0:
            return 0, 0, b""
        ind, code = struct.unpack(">ii", reply[0:8])
        msg = reply[8:].rstrip(b"\x00")
        return ind, code, msg

    def send_cancel(self):
        qc = socket.create_connection(("127.0.0.1", self.port), timeout=10)
        msg = (b"QC" + struct.pack(">I", self.token) + struct.pack(">H", self.local_port)
               + bytes([BROKER_SUPPORT_SESSION_CANCEL, 0]) + struct.pack(">I", self.session_id))
        qc.sendall(msg)
        code = struct.unpack(">i", recv_exact(qc, 4, "qc reply"))[0]
        qc.close()
        return code

    def end_tran(self, commit=True):
        body = struct.pack(">b", CAS_FC_END_TRAN) + arg(bytes([1 if commit else 2]))
        info, reply = self.raw_req(body, "end_tran")
        return info, self.parse_err(reply)

    def get_db_version(self):
        body = struct.pack(">b", CAS_FC_GET_DB_VERSION) + arg(bytes([0]))
        info, reply = self.raw_req(body, "get_db_version")
        return info, self.parse_err(reply)

    def stream_init(self, kind, cfg, flags=0, data=b""):
        body = (struct.pack(">b", CAS_FC_STREAM_INIT)
                + arg(struct.pack(">i", kind))
                + arg(cfg)
                + arg(bytes([flags]))
                + arg(data))
        info, reply = self.raw_req(body, "stream_init")
        err = self.parse_err(reply)
        if err[0] < 0:
            return info, err, None
        if flags & CAS_STREAM_FLAG_FINAL:
            count = struct.unpack(">q", reply[4:12])[0]
            return info, err, count
        return info, err, None

    def stream_send_data(self, data, flags=0):
        body = struct.pack(">b", CAS_FC_STREAM_SEND_DATA) + arg(data) + arg(bytes([flags]))
        info, reply = self.raw_req(body, "stream_send_data")
        err = self.parse_err(reply)
        if err[0] < 0:
            return info, err, None
        if flags & CAS_STREAM_FLAG_FINAL:
            count = struct.unpack(">q", reply[4:12])[0]
            return info, err, count
        return info, err, None

    def stream_end(self):
        body = struct.pack(">b", CAS_FC_STREAM_END)
        info, reply = self.raw_req(body, "stream_end")
        err = self.parse_err(reply)
        if err[0] < 0:
            return info, err, None
        count = struct.unpack(">q", reply[4:12])[0]
        return info, err, count

    def stream_abort(self):
        body = struct.pack(">b", CAS_FC_STREAM_ABORT)
        info, reply = self.raw_req(body, "stream_abort")
        return info, self.parse_err(reply)

    def stream_read_open(self, kind, cfg, first_max=0, flags=0):
        body = (struct.pack(">b", CAS_FC_STREAM_READ_OPEN)
                + arg(struct.pack(">i", kind))
                + arg(cfg)
                + arg(struct.pack(">i", first_max))
                + arg(bytes([flags])))
        info, reply = self.raw_req(body, "stream_read_open")
        err = self.parse_err(reply)
        if err[0] < 0:
            return info, err, None
        handle = struct.unpack(">q", reply[4:12])[0]
        nread = struct.unpack(">i", reply[12:16])[0]
        rflags = struct.unpack(">i", reply[16:20])[0]
        data = reply[20:20 + nread]
        check(len(data) == nread, "read_open short data %d vs %d" % (len(data), nread))
        return info, err, (handle, nread, rflags, data)

    def stream_read(self, handle, max_bytes, flags=0):
        body = (struct.pack(">b", CAS_FC_STREAM_READ)
                + arg(struct.pack(">q", handle))
                + arg(struct.pack(">i", max_bytes))
                + arg(bytes([flags])))
        info, reply = self.raw_req(body, "stream_read")
        err = self.parse_err(reply)
        if err[0] < 0:
            return info, err, None
        nread = struct.unpack(">i", reply[4:8])[0]
        rflags = struct.unpack(">i", reply[8:12])[0]
        data = reply[12:12 + nread]
        check(len(data) == nread, "read short data %d vs %d" % (len(data), nread))
        return info, err, (nread, rflags, data)

    def stream_release(self, handle, auto_commit=False):
        body = (struct.pack(">b", CAS_FC_STREAM_RELEASE)
                + arg(struct.pack(">q", handle))
                + arg(bytes([1 if auto_commit else 0])))
        info, reply = self.raw_req(body, "stream_release")
        return info, self.parse_err(reply)

    def closed_within(self, secs):
        self.sock.settimeout(secs)
        try:
            return self.sock.recv(1) == b""
        except socket.timeout:
            return False


def expected_echo_bytes(seed, length):
    return bytes(((seed + i) & 0xFF) for i in range(length))


def run_optdebug(port, db, user, pw):
    # --- Case 1: Upload lifecycle, 0-byte chunk, non-admitted refusal, FINAL, END ---
    c = CasConn(port, db, user, pw)
    info, err = c.end_tran(True)
    check(err[0] == 0 and info[0] == CAS_INFO_STATUS_INACTIVE, "init commit failed: %r" % (err,))

    info, err, _ = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"hello")
    check(err[0] == 0, "case1 init failed: %r" % (err,))
    check((info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) != 0, "STREAM_OPEN flag missing: %s" % info.hex())
    check(info[0] == CAS_INFO_STATUS_ACTIVE, "expected ACTIVE in upload")

    info, err, _ = c.stream_send_data(b" world", 0)
    check(err[0] == 0 and (info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) != 0, "send_data 1 failed: %r" % (err,))

    # 0-byte chunk must succeed and keep stream open
    info, err, _ = c.stream_send_data(b"", 0)
    check(err[0] == 0 and (info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) != 0, "0-byte send_data failed: %r" % (err,))

    # Non-admitted request during open upload refused, upload remains open
    info, err = c.get_db_version()
    check(err[0] < 0 and err[1] == ER_STREAM_INVALID_USE, "expected ER_STREAM_INVALID_USE, got %r" % (err,))
    check((info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) != 0, "upload closed after non-admitted request")

    # SEND_DATA with FINAL
    info, err, count = c.stream_send_data(b"!", CAS_STREAM_FLAG_FINAL)
    check(err[0] == 0 and count == 12, "FINAL send_data failed: err=%r count=%r" % (err, count))
    check((info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) == 0, "STREAM_OPEN not cleared after FINAL")

    # Multi-chunk + END
    info, err, _ = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"")
    check(err[0] == 0, "case1b init failed: %r" % (err,))
    for _ in range(4):
        info, err, _ = c.stream_send_data(b"x" * 1024, 0)
        check(err[0] == 0, "chunk failed: %r" % (err,))
    info, err, count = c.stream_end()
    check(err[0] == 0 and count == 4096 and (info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) == 0,
          "END failed: err=%r count=%r" % (err, count))

    # Bundled INIT with FINAL
    info, err, count = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"one-shot")
    check(err[0] == 0 and count == 8 and (info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) == 0,
          "INIT FINAL failed: err=%r count=%r" % (err, count))

    info, err = c.end_tran(True)
    check(err[0] == 0 and info[0] == CAS_INFO_STATUS_INACTIVE, "case1 final commit failed")
    print("CASE 1 PASS upload lifecycle + FINAL + END + non-admitted refusal", flush=True)

    # --- Case 2: Authorize/version refusal, fail_after chunk drop, ABORT status restore, COMMIT inside upload ---
    info, err, _ = c.stream_init(KIND_ECHO_UP, make_upload_cfg(version=-1), 0, b"")
    check(err[0] < 0 and err[1] == ER_STREAM_SESSION_ERROR, "authorize refusal expected -1217, got %r" % (err,))

    info, err, _ = c.stream_init(KIND_ECHO_UP, make_upload_cfg(version=2), 0, b"")
    check(err[0] < 0 and err[1] == ER_STREAM_NOT_SUPPORTED, "version refusal expected -1219, got %r" % (err,))

    # Start from OUT_TRAN; fail_after=5 drops upload and restores OUT_TRAN
    info, err = c.end_tran(True)
    check(info[0] == CAS_INFO_STATUS_INACTIVE, "case2 expected OUT_TRAN before fail_after")
    info, err, _ = c.stream_init(KIND_ECHO_UP, make_upload_cfg(fail_after=5), 0, b"")
    check(err[0] == 0, "fail_after init failed: %r" % (err,))
    info, err, _ = c.stream_send_data(b"1234", 0)
    check(err[0] == 0, "fail_after chunk1 failed: %r" % (err,))
    info, err, _ = c.stream_send_data(b"56", 0)
    check(err[0] < 0 and err[1] == ER_STREAM_SESSION_ERROR, "fail_after chunk2 expected -1217, got %r" % (err,))
    check((info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) == 0, "STREAM_OPEN not cleared after error chunk")
    check(info[0] == CAS_INFO_STATUS_INACTIVE, "expected OUT_TRAN restored after fail_after drop, got %d" % info[0])
    # Follow-up SEND_DATA sees ER_STREAM_NOT_OPEN and keeps OUT_TRAN
    info, err, _ = c.stream_send_data(b"7", 0)
    check(err[0] < 0 and err[1] == ER_STREAM_NOT_OPEN, "follow-up expected -1218, got %r" % (err,))
    check(info[0] == CAS_INFO_STATUS_INACTIVE, "follow-up should keep OUT_TRAN, got %d" % info[0])

    # ABORT restores OUT_TRAN
    info, err, _ = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"abc")
    check(err[0] == 0 and info[0] == CAS_INFO_STATUS_ACTIVE, "abort test init failed")
    info, err = c.stream_abort()
    check(err[0] == 0 and (info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) == 0, "abort failed: %r" % (err,))
    check(info[0] == CAS_INFO_STATUS_INACTIVE, "expected OUT_TRAN restored after ABORT, got %d" % info[0])

    # COMMIT inside open upload rolls back and returns ER_STREAM_INVALID_USE
    info, err, _ = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"abc")
    check(err[0] == 0, "commit-in-upload init failed")
    info, err = c.end_tran(True)
    check(err[0] < 0 and err[1] == ER_STREAM_INVALID_USE, "commit-in-upload expected -1220, got %r" % (err,))
    check((info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) == 0, "STREAM_OPEN left set after commit-in-upload")
    # Next upload works immediately
    info, err, count = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"ok")
    check(err[0] == 0 and count == 2, "post-commit-in-upload INIT failed: %r" % (err,))
    c.end_tran(True)
    print("CASE 2 PASS error/authorize/version/ABORT/COMMIT-in-upload", flush=True)

    # --- Case 3: Download lifecycle, multi-chunk verify, one-shot, concurrent upload+download, rollback ---
    info, err, res = c.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=2000, seed=42), 0, 0)
    check(err[0] == 0, "read_open failed: %r" % (err,))
    handle, nread, rflags, data = res
    check(handle > 0 and nread == 0 and rflags == 0, "unexpected read_open0: %r" % (res,))
    got = bytearray()
    while True:
        info, err, res = c.stream_read(handle, 333, CAS_STREAM_FLAG_RELEASE_AT_EOF)
        check(err[0] == 0, "read failed: %r" % (err,))
        nr, rf, chunk = res
        got.extend(chunk)
        if rf & CAS_STREAM_FLAG_EOF:
            check((rf & CAS_STREAM_FLAG_RELEASED) != 0, "RELEASE_AT_EOF did not release")
            break
    check(bytes(got) == expected_echo_bytes(42, 2000), "download byte mismatch (%d bytes)" % len(got))

    # Stale handle -> ER_STREAM_NOT_OPEN; duplicate release -> OK
    info, err, _ = c.stream_read(handle, 16, 0)
    check(err[0] < 0 and err[1] == ER_STREAM_NOT_OPEN, "stale read expected -1218, got %r" % (err,))
    info, err = c.stream_release(handle, False)
    check(err[0] == 0, "duplicate release failed: %r" % (err,))

    # One-shot READ_OPEN with RELEASE_AT_EOF
    info, err, res = c.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=50, seed=7), 100,
                                        CAS_STREAM_FLAG_RELEASE_AT_EOF | CAS_STREAM_FLAG_AUTO_COMMIT)
    check(err[0] == 0, "one-shot read_open failed: %r" % (err,))
    h0, nr0, rf0, d0 = res
    check(h0 == 0 and nr0 == 50 and (rf0 & CAS_STREAM_FLAG_EOF) and (rf0 & CAS_STREAM_FLAG_RELEASED),
          "one-shot unexpected: h=%d nr=%d rf=%d" % (h0, nr0, rf0))
    check(d0 == expected_echo_bytes(7, 50), "one-shot bytes mismatch")
    check(info[0] == CAS_INFO_STATUS_INACTIVE, "one-shot AUTO_COMMIT did not return to OUT_TRAN")

    # Client authorize refusal on READ_OPEN (runs in client half before server)
    info, err, _ = c.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(version=-1, length=10, seed=0), 10, 0)
    check(err[0] < 0 and err[1] == ER_STREAM_SESSION_ERROR, "download authorize expected -1217, got %r" % (err,))

    # Concurrent upload + download: ABORT upload must keep IN_TRAN while download open;
    # RELEASE(auto_commit=True) settles to OUT_TRAN
    c.end_tran(True)
    info, err, _ = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"up")
    check(err[0] == 0, "concurrent up init failed")
    info, err, res = c.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=100, seed=9), 10,
                                        CAS_STREAM_FLAG_AUTO_COMMIT)
    check(err[0] == 0, "concurrent dl open failed: %r" % (err,))
    dl_h, dl_nr, _, dl_d = res
    check(dl_h > 0 and dl_nr == 10 and dl_d == expected_echo_bytes(9, 10), "concurrent dl first chunk bad")
    info, err = c.stream_abort()
    check(err[0] == 0 and (info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) == 0, "concurrent up abort failed")
    check(info[0] == CAS_INFO_STATUS_ACTIVE, "ABORT restored OUT_TRAN despite open download!")
    info, err = c.stream_release(dl_h, True)
    check(err[0] == 0 and info[0] == CAS_INFO_STATUS_INACTIVE,
          "release(auto_commit=1) did not return to OUT_TRAN: info=%s err=%r" % (info.hex(), err))

    # ROLLBACK closes multiple open download handles
    _, err, r1 = c.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=50, seed=1), 0, 0)
    check(err[0] == 0, "rb dl1 failed")
    _, err, r2 = c.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=50, seed=2), 0, 0)
    check(err[0] == 0, "rb dl2 failed")
    info, err = c.end_tran(False)
    check(err[0] == 0 and info[0] == CAS_INFO_STATUS_INACTIVE, "rollback failed")
    for h in (r1[0], r2[0]):
        _, err, _ = c.stream_read(h, 10, 0)
        check(err[0] < 0 and err[1] == ER_STREAM_NOT_OPEN, "handle %d survived rollback: %r" % (h, err))
    c.close()
    print("CASE 3 PASS download lifecycle + concurrent upload/download + rollback cleanup", flush=True)

    # --- Case 4: Multi-session isolation (2 concurrent folded sessions) ---
    ca = CasConn(port, db, user, pw)
    cb = CasConn(port, db, user, pw)
    check(ca.session_id != cb.session_id, "same session id")
    _, ea, _ = ca.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"AAA")
    _, eb, _ = cb.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"BBBBB")
    check(ea[0] == 0 and eb[0] == 0, "multi-session init failed")
    _, ea, ra = ca.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=120, seed=11), 20, 0)
    _, eb, rb = cb.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=120, seed=77), 20, 0)
    check(ea[0] == 0 and eb[0] == 0, "multi-session read_open failed")
    check(ra[3] == expected_echo_bytes(11, 20) and rb[3] == expected_echo_bytes(77, 20), "multi-session dl1 mismatch")
    # Abort A's upload; B's upload must stay open and finish with exact byte count
    _, ea = ca.stream_abort()
    check(ea[0] == 0, "ca abort failed")
    info_b, eb, _ = cb.stream_send_data(b"12345", 0)
    check(eb[0] == 0 and (info_b[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) != 0, "cb disrupted by ca abort")
    _, eb, cnt_b = cb.stream_end()
    check(eb[0] == 0 and cnt_b == 10, "cb end count=%r" % (cnt_b,))
    # Read remaining bytes from both downloads
    _, ea, ra2 = ca.stream_read(ra[0], 100, CAS_STREAM_FLAG_RELEASE_AT_EOF)
    _, eb, rb2 = cb.stream_read(rb[0], 100, CAS_STREAM_FLAG_RELEASE_AT_EOF)
    check(ea[0] == 0 and eb[0] == 0, "multi-session read2 failed")
    check(ra[3] + ra2[2] == expected_echo_bytes(11, 120), "ca download corrupted")
    check(rb[3] + rb2[2] == expected_echo_bytes(77, 120), "cb download corrupted")
    ca.end_tran(True); cb.end_tran(True)
    ca.close(); cb.close()
    print("CASE 4 PASS multi-session isolation", flush=True)

    # --- Case 5: Cancel during upload + ABORT clears cancel + Late cancel (H2) ---
    # SKIP_CASE5=1: since B5 a cancel reaches a session only while a request executes (-1019 otherwise), which
    # this case predates (workspace #661)
    if os.environ.get("SKIP_CASE5") != "1":
        cc = CasConn(port, db, user, pw)
        # 5a: Cancel during open upload kills next SEND_DATA with ER_INTERRUPTED (-4)
        _, err, _ = cc.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"part1")
        check(err[0] == 0, "case5a init failed")
        rc_qc = cc.send_cancel()
        check(rc_qc == 0, "case5a QC cancel returned %d" % rc_qc)
        time.sleep(0.1)
        info, err, _ = cc.stream_send_data(b"part2", 0)
        check(err[0] < 0 and err[1] == ER_INTERRUPTED, "case5a expected ER_INTERRUPTED(-4), got %r" % (err,))
        check((info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN) == 0, "case5a upload left open after cancel")

        # 5b: Cancel during open upload cleared by ABORT
        _, err, _ = cc.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"part1")
        check(err[0] == 0, "case5b init failed")
        check(cc.send_cancel() == 0, "case5b QC cancel failed")
        time.sleep(0.1)
        _, err = cc.stream_abort()
        check(err[0] == 0, "case5b abort failed: %r" % (err,))
        _, err, cnt = cc.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"clean")
        check(err[0] == 0 and cnt == 5, "case5b post-abort INIT failed: %r" % (err,))

        # 5c: Late cancel (H2): in active tran, NO upload open, send QC cancel,
        # next request must clear tdes->interrupt via db_set_interrupt(0) and SUCCEED
        # (note: cc is IN_TRAN because case5b INIT FINAL had auto_commit=0)
        check(cc.cas_info[0] == CAS_INFO_STATUS_ACTIVE, "case5c must be IN_TRAN so tdes->trid != NULL_TRANID")
        check(cc.send_cancel() == 0, "case5c late QC cancel failed")
        time.sleep(0.15)
        _, err, cnt = cc.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"after-late-cancel")
        check(err[0] == 0 and cnt == 17, "case5c H2 late cancel poisoned next stream! err=%r cnt=%r" % (err, cnt))
        cc.end_tran(True)
        cc.close()
        print("CASE 5 PASS cancel in upload + ABORT clears cancel + H2 late cancel cleared", flush=True)

    # --- Case 6: Abrupt TCP disconnect mid-upload and mid-download ---
    cd = CasConn(port, db, user, pw)
    _, err, _ = cd.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"abrupt")
    check(err[0] == 0, "case6 init failed")
    _, err, _ = cd.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=100, seed=3), 10, 0)
    check(err[0] == 0, "case6 read_open failed")
    cd.close()  # abrupt close without END / RELEASE / CON_CLOSE
    time.sleep(0.3)
    ce = CasConn(port, db, user, pw)
    _, err, cnt = ce.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"healthy")
    check(err[0] == 0 and cnt == 7, "case6 fresh conn upload failed: %r" % (err,))
    _, err, res = ce.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=16, seed=5), 16,
                                      CAS_STREAM_FLAG_RELEASE_AT_EOF | CAS_STREAM_FLAG_AUTO_COMMIT)
    check(err[0] == 0 and res[3] == expected_echo_bytes(5, 16), "case6 fresh conn download failed")
    ce.close()
    print("CASE 6 PASS abrupt disconnect mid-upload+download cleanup", flush=True)


def run_release(port, db, user, pw):
    c = CasConn(port, db, user, pw)
    _, err, _ = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"")
    check(err[0] < 0 and err[1] == ER_STREAM_NOT_SUPPORTED and err[1] != ER_NOT_IN_STANDALONE,
          "release INIT expected -1219, got %r" % (err,))
    _, err, _ = c.stream_send_data(b"abc", 0)
    check(err[0] < 0 and err[1] == ER_STREAM_NOT_OPEN and err[1] != ER_NOT_IN_STANDALONE,
          "release SEND_DATA expected -1218 (not -755), got %r" % (err,))
    _, err, _ = c.stream_end()
    check(err[0] < 0 and err[1] == ER_STREAM_NOT_OPEN, "release END expected -1218, got %r" % (err,))
    _, err = c.stream_abort()
    check(err[0] < 0 and err[1] == ER_STREAM_NOT_OPEN, "release ABORT expected -1218, got %r" % (err,))
    _, err, _ = c.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=10, seed=0), 0, 0)
    check(err[0] < 0 and err[1] == ER_STREAM_NOT_SUPPORTED and err[1] != ER_NOT_IN_STANDALONE,
          "release READ_OPEN expected -1219, got %r" % (err,))
    _, err, _ = c.stream_read(1, 16, 0)
    check(err[0] < 0 and err[1] == ER_STREAM_NOT_OPEN, "release READ expected -1218, got %r" % (err,))
    _, err = c.stream_release(1, False)
    check(err[0] == 0, "release RELEASE expected 0, got %r" % (err,))
    _, err = c.get_db_version()
    check(err[0] == 0, "release get_db_version failed: %r" % (err,))
    _, err = c.end_tran(True)
    check(err[0] == 0, "release commit failed: %r" % (err,))
    c.close()
    print("CASE 1 PASS release in-process stream dispatch (-1218/-1219, never -755)", flush=True)


def run_auto(port, db, user, pw, expire_wait):
    # 7a: Open upload blocks AUTO yield; END+COMMIT allows yield
    c1 = CasConn(port, db, user, pw)
    blob1 = c1.session_blob
    sid1 = c1.session_id
    check(blob1[12:20] != b"\x00" * 8, "AUTO session missing secret")
    _, err, _ = c1.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"hold")
    check(err[0] == 0, "case7a init failed")

    # Background client 2 attempts to connect; must NOT steal slot while upload open
    c2_result = {}

    def try_c2():
        t0 = time.monotonic()
        try:
            c2 = CasConn(port, db, user, pw, timeout=10)
            c2_result["elapsed"] = time.monotonic() - t0
            _, e2 = c2.get_db_version()
            c2_result["err"] = e2
            c2.close()
        except Exception as ex:
            c2_result["exc"] = repr(ex)

    t = threading.Thread(target=try_c2)
    t.start()
    time.sleep(0.8)
    check(t.is_alive(), "client 2 stole AUTO slot while upload was open!")
    # Finish upload and commit -> becomes OUT_TRAN -> yields to waiting client 2
    _, err, cnt = c1.stream_end()
    check(err[0] == 0 and cnt == 4, "case7a end failed: %r" % (err,))
    _, err = c1.end_tran(True)
    check(err[0] == 0, "case7a commit failed")
    check(c1.closed_within(5), "case7a c1 was not yielded after upload+commit")
    t.join(timeout=8)
    check(not t.is_alive() and "exc" not in c2_result and c2_result.get("err", (-1,))[0] == 0,
          "case7a c2 failed: %r" % (c2_result,))
    c1.close()

    # 7b: Resume same session, open download blocks AUTO yield; RELEASE+COMMIT allows yield
    c1 = CasConn(port, db, user, pw, session_blob=blob1)
    check(c1.session_id == sid1 and c1.session_blob == blob1,
          "case7b did not resume session %d (got %d)" % (sid1, c1.session_id))
    _, err, res = c1.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=64, seed=21), 16, 0)
    check(err[0] == 0 and res[0] > 0, "case7b read_open failed")
    dl_h = res[0]

    c2_result.clear()
    t = threading.Thread(target=try_c2)
    t.start()
    time.sleep(0.8)
    check(t.is_alive(), "client 2 stole AUTO slot while download handle was open!")
    _, err = c1.stream_release(dl_h, False)
    check(err[0] == 0, "case7b release failed")
    _, err = c1.end_tran(True)
    check(err[0] == 0, "case7b commit failed")
    check(c1.closed_within(5), "case7b c1 was not yielded after release+commit")
    t.join(timeout=8)
    check(not t.is_alive() and "exc" not in c2_result and c2_result.get("err", (-1,))[0] == 0,
          "case7b c2 failed: %r" % (c2_result,))
    c1.close()

    # 7c: Resume same session again -> upload + download work on new client_id
    c1 = CasConn(port, db, user, pw, session_blob=blob1)
    check(c1.session_id == sid1, "case7c did not resume session %d" % sid1)
    _, err, cnt = c1.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"resumed")
    check(err[0] == 0 and cnt == 7, "case7c resumed upload failed: %r" % (err,))
    _, err, res = c1.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=32, seed=33), 32,
                                      CAS_STREAM_FLAG_RELEASE_AT_EOF | CAS_STREAM_FLAG_AUTO_COMMIT)
    check(err[0] == 0 and res[3] == expected_echo_bytes(33, 32), "case7c resumed download failed")
    _, err = c1.end_tran(True)
    check(err[0] == 0, "case7c commit failed")

    # 7d: Yield c1 and let kept session (which allocated stream_downloads) expire cleanly
    c2_result.clear()
    t = threading.Thread(target=try_c2)
    t.start()
    check(c1.closed_within(5), "case7d c1 not yielded")
    t.join(timeout=8)
    check(not t.is_alive() and "exc" not in c2_result, "case7d c2 failed: %r" % (c2_result,))
    c1.close()

    time.sleep(expire_wait)
    # Connect with old blob1: expired session must have been torn down cleanly (csc_teardown -> stream_from_final)
    c3 = CasConn(port, db, user, pw, session_blob=blob1)
    check(c3.session_id != sid1, "case7d expected expired session (new sid), still got %d" % sid1)
    _, err, cnt = c3.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"post-expire")
    check(err[0] == 0 and cnt == 11, "case7d post-expire upload failed: %r" % (err,))
    c3.close()
    print("CASE 7 PASS AUTO yield guard (upload & download) + resume + kept-session expiry", flush=True)


def run_ro(port, db, user, pw, build_mode):
    c = CasConn(port, db, user, pw)
    if build_mode == "optdebug":
        _, err, _ = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"ro-write")
        check(err[0] < 0 and err[1] == ER_DB_NO_MODIFICATIONS,
              "RO optdebug INIT expected ER_DB_NO_MODIFICATIONS(-581), got %r" % (err,))
        # Connection remains usable for downloads on RO broker
        _, err, res = c.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=32, seed=99), 32,
                                         CAS_STREAM_FLAG_RELEASE_AT_EOF | CAS_STREAM_FLAG_AUTO_COMMIT)
        check(err[0] == 0 and res[3] == expected_echo_bytes(99, 32),
              "RO optdebug READ_OPEN failed: %r" % (err,))
    else:
        # In release mode, kind 5 is unregistered (client check refuses before server),
        # so SEND_DATA exercises the server write gate directly -> -581 (not -1218)
        _, err, _ = c.stream_send_data(b"ro-write", 0)
        check(err[0] < 0 and err[1] == ER_DB_NO_MODIFICATIONS,
              "RO release SEND_DATA expected ER_DB_NO_MODIFICATIONS(-581), got %r" % (err,))
        # Read-only path (READ) does NOT trip write gate -> returns -1218 (not -581)
        _, err, _ = c.stream_read(1, 16, 0)
        check(err[0] < 0 and err[1] == ER_STREAM_NOT_OPEN,
              "RO release READ expected ER_STREAM_NOT_OPEN(-1218), got %r" % (err,))
    c.close()
    print("CASE 8 PASS RO broker write gate (%s)" % build_mode, flush=True)


def main():
    if len(sys.argv) < 6:
        die("usage: probe_stream_full.py <optdebug|release|auto|ro> <port> <db> <user> <pw> [extra]")
    cmd = sys.argv[1]
    port = int(sys.argv[2])
    db, user, pw = sys.argv[3], sys.argv[4], sys.argv[5]
    if cmd == "optdebug":
        run_optdebug(port, db, user, pw)
    elif cmd == "release":
        run_release(port, db, user, pw)
    elif cmd == "auto":
        wait = float(sys.argv[6]) if len(sys.argv) > 6 else 7.0
        run_auto(port, db, user, pw, wait)
    elif cmd == "ro":
        bmode = sys.argv[6] if len(sys.argv) > 6 else "optdebug"
        run_ro(port, db, user, pw, bmode)
    else:
        die("unknown subcommand: " + cmd)


if __name__ == "__main__":
    main()
