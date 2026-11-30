#!/usr/bin/env python3
"""probe_trace_scenarios.py - drives focused scenarios on the instrumented build for TLA+ trace validation.

Subcommands:
  o_multi <port> <db> <user> <pw>
  o_concurrent_dl <port> <db> <user> <pw>
  o_auto_expire <port> <db> <user> <pw> <expire_wait>
  b_cancel_h2 <port> <db> <user> <pw>
  b_ro_gate <port> <db> <user> <pw>
"""
import sys
import threading
import time

sys.path.insert(0, sys.argv[0].rsplit("/", 1)[0])
import probe_stream_full as ps


def run_o_multi(port, db, user, pw):
    ca = ps.CasConn(port, db, user, pw)
    cb = ps.CasConn(port, db, user, pw)
    _, ea, _ = ca.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"AAA")
    ps.check(ea[0] == 0, "o_multi ca init")
    _, eb, _ = cb.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"BBBBB")
    ps.check(eb[0] == 0, "o_multi cb init")
    _, ea, ra = ca.stream_read_open(ps.KIND_ECHO_DOWN, ps.make_download_cfg(length=64, seed=11), 16, 0)
    _, eb, rb = cb.stream_read_open(ps.KIND_ECHO_DOWN, ps.make_download_cfg(length=64, seed=77), 16, 0)
    ps.check(ea[0] == 0 and eb[0] == 0, "o_multi dl open")
    # Abort A's upload (keeps IN_TRAN due to open download); End B's upload
    info_a, ea = ca.stream_abort()
    ps.check(ea[0] == 0 and info_a[0] == ps.CAS_INFO_STATUS_ACTIVE, "o_multi ca abort")
    _, eb, cnt = cb.stream_end()
    ps.check(eb[0] == 0 and cnt == 5, "o_multi cb end")
    # Release A's download with auto_commit -> OUT_TRAN; B reads once then releases with auto_commit -> OUT_TRAN
    info_a, ea = ca.stream_release(ra[0], True)
    ps.check(ea[0] == 0 and info_a[0] == ps.CAS_INFO_STATUS_INACTIVE, "o_multi ca release")
    _, eb, rb2 = cb.stream_read(rb[0], 16, 0)
    ps.check(eb[0] == 0 and rb2[0] == 16, "o_multi cb read")
    info_b, eb = cb.stream_release(rb[0], True)
    ps.check(eb[0] == 0 and info_b[0] == ps.CAS_INFO_STATUS_INACTIVE, "o_multi cb release")
    ca.close()
    cb.close()
    time.sleep(0.3)
    print("TRACE_SCENARIO o_multi OK", flush=True)


def run_o_concurrent_dl(port, db, user, pw):
    c = ps.CasConn(port, db, user, pw)
    # 1. Start OUT_TRAN -> upload open -> ABORT restores OUT_TRAN
    info, err, _ = c.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"up1")
    ps.check(err[0] == 0, "o_cdl init1")
    info, err = c.stream_abort()
    ps.check(err[0] == 0 and info[0] == ps.CAS_INFO_STATUS_INACTIVE, "o_cdl abort1")
    # 2. Upload open -> download open -> ABORT upload keeps IN_TRAN -> release(ac=1) commits to OUT_TRAN
    _, err, _ = c.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"up2")
    ps.check(err[0] == 0, "o_cdl init2")
    _, err, r1 = c.stream_read_open(ps.KIND_ECHO_DOWN, ps.make_download_cfg(length=40, seed=5), 10, 0)
    ps.check(err[0] == 0 and r1[0] > 0, "o_cdl dl1")
    info, err = c.stream_abort()
    ps.check(err[0] == 0 and info[0] == ps.CAS_INFO_STATUS_ACTIVE, "o_cdl abort2 must stay IN_TRAN")
    info, err = c.stream_release(r1[0], True)
    ps.check(err[0] == 0 and info[0] == ps.CAS_INFO_STATUS_INACTIVE, "o_cdl release1 must return OUT_TRAN")
    # 3. Open two downloads -> ROLLBACK drops both
    _, err, r2 = c.stream_read_open(ps.KIND_ECHO_DOWN, ps.make_download_cfg(length=40, seed=6), 0, 0)
    _, err2, r3 = c.stream_read_open(ps.KIND_ECHO_DOWN, ps.make_download_cfg(length=40, seed=7), 0, 0)
    ps.check(err[0] == 0 and err2[0] == 0, "o_cdl dl2/dl3")
    _, err = c.end_tran(False)
    ps.check(err[0] == 0, "o_cdl rollback")
    # 4. Upload open -> COMMIT inside upload converts to rollback
    _, err, _ = c.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"up3")
    ps.check(err[0] == 0, "o_cdl init3")
    _, err = c.end_tran(True)
    ps.check(err[0] < 0 and err[1] == ps.ER_STREAM_INVALID_USE, "o_cdl commit-in-upload")
    c.close()
    time.sleep(0.3)
    print("TRACE_SCENARIO o_concurrent_dl OK", flush=True)


def run_o_auto_expire(port, db, user, pw, expire_wait):
    def steal_slot():
        c2 = ps.CasConn(port, db, user, pw, timeout=15)
        _, e2 = c2.get_db_version()
        ps.check(e2[0] == 0, "steal_slot version failed")
        c2.close()

    c1 = ps.CasConn(port, db, user, pw)
    blob = c1.session_blob
    sid = c1.session_id
    # Upload -> End -> Commit -> Yield
    _, err, _ = c1.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"a1")
    ps.check(err[0] == 0, "auto init1")
    _, err, cnt = c1.stream_end()
    ps.check(err[0] == 0 and cnt == 2, "auto end1")
    _, err = c1.end_tran(True)
    ps.check(err[0] == 0, "auto commit1")
    t = threading.Thread(target=steal_slot)
    t.start()
    ps.check(c1.closed_within(5), "auto yield1")
    t.join(timeout=8)
    c1.close()
    time.sleep(0.3)

    # Resume -> Download open -> Release -> Commit -> Yield
    c1 = ps.CasConn(port, db, user, pw, session_blob=blob)
    ps.check(c1.session_id == sid, "auto resume1")
    _, err, r1 = c1.stream_read_open(ps.KIND_ECHO_DOWN, ps.make_download_cfg(length=32, seed=1), 8, 0)
    ps.check(err[0] == 0 and r1[0] > 0, "auto dl1")
    _, err = c1.stream_release(r1[0], False)
    ps.check(err[0] == 0, "auto rel1")
    _, err = c1.end_tran(True)
    ps.check(err[0] == 0, "auto commit2")
    t = threading.Thread(target=steal_slot)
    t.start()
    ps.check(c1.closed_within(5), "auto yield2")
    t.join(timeout=8)
    c1.close()
    time.sleep(0.3)

    # Resume -> Upload -> End -> Commit -> Yield -> wait for expiry
    c1 = ps.CasConn(port, db, user, pw, session_blob=blob)
    ps.check(c1.session_id == sid, "auto resume2")
    _, err, _ = c1.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"res")
    ps.check(err[0] == 0, "auto init2")
    _, err, cnt = c1.stream_end()
    ps.check(err[0] == 0 and cnt == 3, "auto end2")
    _, err = c1.end_tran(True)
    ps.check(err[0] == 0, "auto commit3")
    t = threading.Thread(target=steal_slot)
    t.start()
    ps.check(c1.closed_within(5), "auto yield3")
    t.join(timeout=8)
    c1.close()

    time.sleep(expire_wait)
    print("TRACE_SCENARIO o_auto_expire OK", flush=True)


def run_b_cancel_h2(port, db, user, pw):
    c = ps.CasConn(port, db, user, pw)
    # 1. Open upload -> cancel -> SEND_DATA hits ER_INTERRUPTED (-4)
    _, err, _ = c.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"p1")
    ps.check(err[0] == 0, "b_cancel init1")
    ps.check(c.send_cancel() == 0, "b_cancel qc1")
    time.sleep(0.15)
    _, err, _ = c.stream_send_data(b"p2", 0)
    ps.check(err[0] < 0 and err[1] == ps.ER_INTERRUPTED, "b_cancel send expected -4, got %r" % (err,))
    # 2. Open upload -> cancel -> ABORT clears cancel
    _, err, _ = c.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"p3")
    ps.check(err[0] == 0, "b_cancel init2")
    ps.check(c.send_cancel() == 0, "b_cancel qc2")
    time.sleep(0.15)
    _, err = c.stream_abort()
    ps.check(err[0] == 0, "b_cancel abort")
    # 3. Open upload -> END (stays IN_TRAN) -> late cancel -> next INIT clears tdes->interrupt & succeeds -> END
    _, err, _ = c.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"p4")
    ps.check(err[0] == 0, "b_cancel init3")
    _, err, cnt = c.stream_end()
    ps.check(err[0] == 0 and cnt == 2, "b_cancel end3")
    ps.check(c.cas_info[0] == ps.CAS_INFO_STATUS_ACTIVE, "b_cancel must be IN_TRAN")
    ps.check(c.send_cancel() == 0, "b_cancel late qc3")
    time.sleep(0.15)
    _, err, _ = c.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"p5")
    ps.check(err[0] == 0, "b_cancel init4 after late cancel failed: %r" % (err,))
    _, err, cnt = c.stream_end()
    ps.check(err[0] == 0 and cnt == 2, "b_cancel end4")
    c.close()
    time.sleep(0.2)
    print("TRACE_SCENARIO b_cancel_h2 OK", flush=True)


def run_b_ro_gate(port, db, user, pw):
    c = ps.CasConn(port, db, user, pw)
    # 1. Write stream INIT refused by CHECK_DB_MODIFICATION (-581)
    _, err, _ = c.stream_init(ps.KIND_ECHO_UP, ps.make_upload_cfg(), 0, b"ro")
    ps.check(err[0] < 0 and err[1] == ps.ER_DB_NO_MODIFICATIONS, "b_ro init expected -581, got %r" % (err,))
    # 2. Download READ_OPEN + READ allowed under read_only=yes
    _, err, r1 = c.stream_read_open(ps.KIND_ECHO_DOWN, ps.make_download_cfg(length=48, seed=17), 16, 0)
    ps.check(err[0] == 0 and r1[0] > 0 and r1[1] == 16, "b_ro dl_open failed: %r" % (err,))
    _, err, r2 = c.stream_read(r1[0], 16, 0)
    ps.check(err[0] == 0 and r2[0] == 16, "b_ro dl_read failed: %r" % (err,))
    c.close()
    time.sleep(0.2)
    print("TRACE_SCENARIO b_ro_gate OK", flush=True)


def main():
    cmd = sys.argv[1]
    port = int(sys.argv[2])
    db, user, pw = sys.argv[3], sys.argv[4], sys.argv[5]
    if cmd == "o_multi":
        run_o_multi(port, db, user, pw)
    elif cmd == "o_concurrent_dl":
        run_o_concurrent_dl(port, db, user, pw)
    elif cmd == "o_auto_expire":
        run_o_auto_expire(port, db, user, pw, float(sys.argv[6]))
    elif cmd == "b_cancel_h2":
        run_b_cancel_h2(port, db, user, pw)
    elif cmd == "b_ro_gate":
        run_b_ro_gate(port, db, user, pw)
    else:
        ps.die("unknown scenario: " + cmd)


if __name__ == "__main__":
    main()
