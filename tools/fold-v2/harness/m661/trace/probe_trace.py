#!/usr/bin/env python3
# probe_trace.py <port> <db> <log> <run>: a driver's side of the recorded upload-cancel runs (workspace #661).
# Writes its own events (SendReq, RecvFinal, DriverCancel, SpoofCancel) into the TLATRACE log of the instrumented
# server (B5_TLATRACE_UPLOAD) with the same clock.
import os, sys, threading, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "stream"))
from probe_stream_full import *

port, db, logp, run = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
lock = threading.Lock()


def emit(what):
    with lock:
        with open(logp, "a") as f:
            f.write("TLATRACE %d %s\n" % (time.monotonic_ns(), what))


class TConn(CasConn):
    def raw_req(self, body, what):
        emit("SendReq")
        r = CasConn.raw_req(self, body, what)
        emit("RecvFinal")
        return r

    def cancel(self, forged=False):
        real = self.session_id
        if forged:
            self.session_id = (real + 1) & 0xFFFFFFFF
            emit("SpoofCancel")
        else:
            emit("DriverCancel")
        rc = self.send_cancel()
        self.session_id = real
        time.sleep(0.2)
        return rc


c = TConn(port, db, "dba", "")
c.end_tran(True)
if run == "between":
    # a cancel between the requests of an open upload ends its next data request
    c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"part1")
    check(c.cancel() == 0, "cancel refused")
    info, err, _ = c.stream_send_data(b"part2", 0)
    check(err[1] == ER_INTERRUPTED, "send_data not interrupted: %r" % (err,))
    info, err, cnt = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), CAS_STREAM_FLAG_FINAL, b"again")
    check(err[0] == 0 and cnt == 5, "next upload failed: %r" % (err,))
    c.end_tran(True)
elif run == "abort":
    # other request keeps the cancel, ABORT clears it; an idle cancel is accepted; a forged one is refused
    c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"part1")
    check(c.cancel() == 0, "cancel refused")
    info, err = c.get_db_version()
    check(err[1] == ER_STREAM_INVALID_USE, "other request not refused: %r" % (err,))
    info, err = c.stream_abort()
    check(err[0] == 0, "abort failed: %r" % (err,))
    check(c.cancel() == 0, "idle cancel refused")
    info, err, cnt = c.stream_init(KIND_ECHO_UP, make_upload_cfg(), 0, b"clean")
    check(err[0] == 0, "upload after idle cancel failed: %r" % (err,))
    check(c.cancel(forged=True) < 0, "forged cancel accepted")
    info, err, cnt = c.stream_send_data(b"tail", CAS_STREAM_FLAG_FINAL)
    check(err[0] == 0 and cnt == 9, "final send_data failed: %r %r" % (err, cnt))
    c.end_tran(True)
elif run == "late":
    # a cancel while a slow data request runs: it stops that request or stays for the next one
    c.stream_init(KIND_ECHO_UP, make_upload_cfg(delay_ms=1500), 0, b"part1")
    res = {}

    def send():
        res["r"] = c.stream_send_data(b"part2", 0)

    t = threading.Thread(target=send)
    t.start()
    time.sleep(0.5)
    check(c.cancel() == 0, "cancel refused")
    t.join()
    info, err, _ = res["r"]
    print("late: first data %r open=%d" % (err, 1 if info[3] & CAS_INFO_FLAG_MASK_STREAM_OPEN else 0))
    if err[0] == 0:
        info, err, _ = c.stream_send_data(b"part3", 0)
        check(err[1] == ER_INTERRUPTED, "kept cancel missed: %r" % (err,))
    c.end_tran(False)
c.close()
print("TRACE_RUN_OK " + run)
