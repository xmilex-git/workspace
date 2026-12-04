#!/usr/bin/env python3
# probe_cancel.py <port> <db>: observations (OBS lines, no verdict) of a cancel (QC) that arrives between the
# requests of a connection: with an open upload, with an open download, in a transaction without a stream, and
# outside a transaction. The same script runs against a fold broker and a CAS broker of a develop install.
import os, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "stream"))
from probe_stream_full import *

port, db = int(sys.argv[1]), sys.argv[2]


def st(info):
    return "tran=%s stream_open=%d" % ("IN" if info[0] == CAS_INFO_STATUS_ACTIVE else "OUT",
                                       1 if info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN else 0)


def e(err):
    return "ok" if err[0] == 0 else "err(%d,%d)" % (err[0], err[1])


def obs(name, text):
    print("OBS %s: %s" % (name, text), flush=True)


def fresh():
    c = CasConn(port, db, "dba", "")
    c.end_tran(True)
    return c


# A: upload open, QC, next SEND_DATA, then a new upload
c = fresh()
c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"part1")
qc = c.send_cancel(); time.sleep(0.2)
info, err, _ = c.stream_send_data(b"part2", 0)
obs("A upload+QC+SEND_DATA", "qc=%d send=%s %s" % (qc, e(err), st(info)))
info, err, cnt = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"again")
obs("A next upload", "%s count=%r %s" % (e(err), cnt, st(info)))
c.end_tran(False); c.close()

# B: upload open, QC, STREAM_END
c = fresh()
c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"part1")
qc = c.send_cancel(); time.sleep(0.2)
info, err, cnt = c.stream_end()
obs("B upload+QC+END", "qc=%d end=%s count=%r %s" % (qc, e(err), cnt, st(info)))
c.end_tran(False); c.close()

# C: upload open, QC, STREAM_ABORT, new upload
c = fresh()
c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"part1")
qc = c.send_cancel(); time.sleep(0.2)
info, err = c.stream_abort()
info2, err2, cnt = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"clean")
obs("C upload+QC+ABORT", "qc=%d abort=%s %s; next upload %s count=%r" % (qc, e(err), st(info), e(err2), cnt))
c.end_tran(False); c.close()

# D: upload open, QC, a non-stream request (refused while an upload is open), then SEND_DATA
c = fresh()
c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"part1")
qc = c.send_cancel(); time.sleep(0.2)
info, err = c.get_db_version()
info2, err2, _ = c.stream_send_data(b"part2", 0)
obs("D upload+QC+other+SEND_DATA", "qc=%d other=%s %s; send=%s %s" % (qc, e(err), st(info), e(err2), st(info2)))
c.end_tran(False); c.close()

# E: download open (not at EOF), QC, next READ
c = fresh()
info, err, res = c.stream_read_open(KIND_ECHO_DOWN, make_download_cfg(length=100, seed=3), 10, 0)
qc = c.send_cancel(); time.sleep(0.2)
info, err, r2 = c.stream_read(res[0], 10, 0)
obs("E download+QC+READ", "qc=%d read=%s n=%r %s" % (qc, e(err), None if r2 is None else r2[0], st(info)))
info, err = c.stream_release(res[0], False)
obs("E release", "%s %s" % (e(err), st(info)))
c.end_tran(False); c.close()

# F: in a transaction, no stream: QC, next upload
c = fresh()
c.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"x")
intran = st(c.cas_info)
qc = c.send_cancel(); time.sleep(0.2)
info, err, cnt = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"after-late-cancel")
obs("F in-tran idle+QC+upload", "before(%s) qc=%d next=%s count=%r" % (intran, qc, e(err), cnt))
c.end_tran(True)

# G: outside a transaction: QC, next upload
qc = c.send_cancel(); time.sleep(0.2)
info, err, cnt = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"idle")
obs("G out-tran idle+QC+upload", "qc=%d next=%s count=%r" % (qc, e(err), cnt))
c.end_tran(True); c.close()

# H: a QC with a wrong session id against an open upload
c = fresh()
c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"part1")
real = c.session_id; c.session_id = (real + 1) & 0xFFFFFFFF
qc = c.send_cancel(); c.session_id = real; time.sleep(0.2)
info, err, _ = c.stream_send_data(b"part2", 0)
obs("H upload+forged QC+SEND_DATA", "qc=%d send=%s %s" % (qc, e(err), st(info)))
c.stream_abort(); c.end_tran(False); c.close()
