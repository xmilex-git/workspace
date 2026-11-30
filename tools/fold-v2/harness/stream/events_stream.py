#!/usr/bin/env python3
"""events_stream.py - Convert recorded TLATRACE logs into StreamOwnershipTraceData.tla
and StreamBoundaryTraceData.tla, plus reject traces and trace cfg files.

usage: python3 events_stream.py <trace_dir> <tla_dir>
"""
import copy
import os
import sys

TRACE_DIR = sys.argv[1]
TLA_DIR = sys.argv[2]

FC_TO_OP = {
    45: "send",
    46: "end",
    47: "init",
    48: "abort",
    49: "dl_open",
    50: "dl_read",
}


def parse_raw(path):
    rows = []
    with open(path) as f:
        for idx, line in enumerate(f):
            line = line.strip()
            if not line.startswith("TLATRACE "):
                continue
            parts = line.split()
            ns = int(parts[1])
            pid = int(parts[2])
            ev = parts[3]
            kv = {}
            for tok in parts[4:]:
                if "=" in tok:
                    k, v = tok.split("=", 1)
                    try:
                        kv[k] = int(v)
                    except ValueError:
                        kv[k] = v
            rows.append((ns, idx, pid, ev, kv))
    rows.sort(key=lambda r: (r[0], r[1]))
    return rows


def convert_ownership(raw_rows):
    """Convert raw server TLATRACE events into StreamOwnershipTrace steps."""
    # Pre-index O_PostReq by (sid, fc) in chronological order so UploadEnd / DownloadReadOrRelease
    # can read the observed post-request in_tran status directly from the log.
    post_reqs = {}
    for _, _, _, ev, kv in raw_rows:
        if ev == "O_PostReq":
            key = (kv["sid"], kv["fc"])
            post_reqs.setdefault(key, []).append(kv)

    def pop_post(sid, fcs):
        # Find earliest matching O_PostReq across allowed fcs
        for fc in fcs:
            q = post_reqs.get((sid, fc))
            if q:
                return q.pop(0)
        raise AssertionError("missing O_PostReq for sid=%s fcs=%s" % (sid, fcs))

    sid_to_slot = {}
    slot_state = {}
    slot_cgen = {}
    h_map = {}  # (sid, raw_h) -> model_h
    h_used = set()
    pending_had_buf = 0
    out = []

    def alloc_slot():
        # Match StreamOwnership Begin(s) symmetry: prefer unused slots in ascending order,
        # otherwise least free slot.
        n = len(slot_state)
        for s in range(1, n + 1):
            if slot_state[s] == "free" and slot_cgen[s] == 0:
                return s
        for s in range(1, n + 1):
            if slot_state[s] == "free":
                return s
        s = n + 1
        slot_state[s] = "free"
        slot_cgen[s] = 0
        return s

    def alloc_handle():
        h = 1
        while h in h_used:
            h += 1
        h_used.add(h)
        return h

    def drop_sid_handles(sid):
        dead = [k for k in h_map if k[0] == sid]
        for k in dead:
            h_used.discard(h_map.pop(k))

    for _, _, _, ev, kv in raw_rows:
        if ev == "O_TeardownBuf":
            pending_had_buf = kv["had_buf"]
        elif ev == "O_Begin":
            sid = kv["sid"]
            s = alloc_slot()
            sid_to_slot[sid] = s
            slot_state[s] = "run"
            slot_cgen[s] += 1
            out.append({"a": "Begin", "s": s})
        elif ev == "O_Resume":
            sid = kv["sid"]
            s = sid_to_slot[sid]
            slot_state[s] = "run"
            slot_cgen[s] += 1
            out.append({"a": "Resume", "s": s})
        elif ev == "O_UploadOpen":
            sid = kv["sid"]
            s = sid_to_slot[sid]
            out.append({"a": "UploadOpen", "s": s, "uow": kv["uow"], "ac": kv["ac"]})
        elif ev == "O_UploadEnd":
            sid = kv["sid"]
            s = sid_to_slot[sid]
            pr = pop_post(sid, [46, 48, 45])
            out.append({"a": "UploadEnd", "s": s, "ok": kv["ok"], "inTran": pr["in_tran"]})
        elif ev == "O_DownloadOpen":
            sid = kv["sid"]
            s = sid_to_slot[sid]
            hs = alloc_handle()
            h_map[(sid, kv["h"])] = hs
            out.append({"a": "DownloadOpen", "s": s, "h": hs})
        elif ev == "O_DownloadOp":
            sid = kv["sid"]
            s = sid_to_slot[sid]
            hs = h_map[(sid, kv["h"])]
            pr = pop_post(sid, [50, 51])
            out.append({
                "a": "DownloadReadOrRelease",
                "s": s,
                "h": hs,
                "ac": kv["ac"],
                "rel": kv["rel"],
                "inTran": pr["in_tran"],
            })
            if kv["rel"] == 1:
                h_used.discard(h_map.pop((sid, kv["h"]), None))
                if pr["in_tran"] == 0:
                    drop_sid_handles(sid)
        elif ev == "O_EndTran":
            sid = kv["sid"]
            s = sid_to_slot[sid]
            pop_post(sid, [1])
            if kv["commit"] == 1 and kv["rc"] == 0:
                out.append({"a": "Commit", "s": s})
            else:
                out.append({"a": "Rollback", "s": s})
            drop_sid_handles(sid)
        elif ev == "O_Yield":
            sid = kv["sid"]
            s = sid_to_slot[sid]
            slot_state[s] = "kept"
            out.append({"a": "Yield", "s": s, "up": kv["up"], "dl": kv["dl"]})
        elif ev == "O_Disconnect":
            sid = kv["sid"]
            s = sid_to_slot.pop(sid)
            slot_state[s] = "free"
            drop_sid_handles(sid)
            out.append({"a": "Disconnect", "s": s})
        elif ev == "O_Expire":
            sid = kv["sid"]
            if sid in sid_to_slot:
                s = sid_to_slot.pop(sid)
                slot_state[s] = "free"
                drop_sid_handles(sid)
                out.append({"a": "Expire", "s": s, "hadBuf": pending_had_buf})

    max_s = max((e["s"] for e in out if "s" in e), default=1)
    max_h = max((e["h"] for e in out if "h" in e), default=1)
    max_c = max(slot_cgen.values(), default=1)
    return out, max_s, max_h, max_c


def rc_to_body_out(rc):
    if rc == 0:
        return "ok"
    if rc == -4:
        return "intr"
    if rc == -351:
        return "deadlock"
    return "err"


def er_to_str(rc, er):
    # Matches stream_fold_error(rc): on rc == 0, exit_server's er_restore_last_error()
    # restores the prior request's stale er_errid(), so only rc != 0 consults er.
    if rc == 0:
        return "ok"
    code = -351 if er == -351 else rc
    if code == -4:
        return "intr"
    if code == -581:
        return "ro"
    if code == -351:
        return "unilat"
    return "err"


def convert_boundary(raw_rows):
    """Convert raw single-session server TLATRACE events into StreamBoundaryTrace steps."""
    target_sid = None
    for _, _, _, ev, kv in raw_rows:
        if ev == "O_Begin":
            target_sid = kv["sid"]
            break
    assert target_sid is not None, "no O_Begin in boundary trace"

    out = []
    ro_emitted = False
    for _, _, _, ev, kv in raw_rows:
        if kv.get("sid") != target_sid:
            continue
        if ev == "B_EnvCancel":
            out.append({"a": "EnvCancel"})
        elif ev == "B_Dispatch":
            op = FC_TO_OP.get(kv["fc"])
            if op is None:
                continue
            out.append({"a": "Dispatch", "op": op, "clUp": kv["cl_up"], "cleared": kv["cleared"]})
        elif ev == "B_EnterSrv":
            if kv["mod"] == 0 and not ro_emitted:
                # Server started with read_only=yes -> EnvReadOnly happened before the first request
                out.insert(0, {"a": "EnvReadOnly"})
                ro_emitted = True
            out.append({"a": "EnterSrv", "ro": kv["ro"]})
        elif ev == "B_Body":
            out.append({"a": "BodyFinish", "out": rc_to_body_out(kv["rc"])})
        elif ev == "B_Unuse":
            out.append({"a": "Unuse", "pend": kv["pend"]})
        elif ev == "B_ExitSrv":
            out.append({"a": "ExitSrv", "er": er_to_str(kv["rc"], kv["er"])})
        elif ev == "B_ClPost":
            out.append({"a": "ClPost", "clUp": kv["cl_up"], "clDl": kv["cl_dl"]})

    n_req = sum(1 for e in out if e["a"] == "Dispatch")
    return out, max(n_req, 1)


def tla_val(v):
    if isinstance(v, str):
        return '"%s"' % v
    return str(v)


def fmt_seq(name, events):
    lines = ["%s == <<" % name]
    for i, e in enumerate(events):
        fields = ", ".join("%s |-> %s" % (k, tla_val(v)) for k, v in e.items())
        comma = "," if i + 1 < len(events) else ""
        lines.append("  [%s]%s" % (fields, comma))
    lines.append(">>")
    return "\n".join(lines)


def write_module(path, mod_name, defs):
    body = [
        "-" * 20 + " MODULE " + mod_name + " " + "-" * 20,
        "(* Generated by events_stream.py from recorded TLATRACE runs. *)",
        "",
    ]
    for name, events in defs:
        body.append(fmt_seq(name, events))
        body.append("")
    body.append("=" * (48 + len(mod_name)))
    open(path, "w").write("\n".join(body) + "\n")


def write_cfg(path, expect_line, deadlock_reason, spec, constants, trace_name, invs):
    lines = [
        "\\* expect: " + expect_line,
        "\\* deadlock-off: " + deadlock_reason,
        "\\* tlc: -difftrace",
        "SPECIFICATION " + spec,
        "CONSTANTS",
    ]
    for k, v in constants:
        lines.append("  %s = %s" % (k, v))
    lines.append("CONSTANT TraceLog <- " + trace_name)
    lines.append("INVARIANTS")
    for inv in invs:
        lines.append("  " + inv)
    lines.append("CHECK_DEADLOCK FALSE")
    open(path, "w").write("\n".join(lines) + "\n")


def main():
    o_multi, ms1, mh1, mc1 = convert_ownership(parse_raw(os.path.join(TRACE_DIR, "o_multi.trace")))
    o_cdl, ms2, mh2, mc2 = convert_ownership(parse_raw(os.path.join(TRACE_DIR, "o_concurrent_dl.trace")))
    o_auto, ms3, mh3, mc3 = convert_ownership(parse_raw(os.path.join(TRACE_DIR, "o_auto_expire.trace")))

    # Ownership reject traces (mutated real traces that MUST be rejected by StreamOwnership)
    # 1. Yield while a download handle is still open (drop DownloadReadOrRelease+Commit before 2nd Yield)
    rej_yield_dl = copy.deepcopy(o_auto)
    dl_idx = next(i for i, e in enumerate(rej_yield_dl) if e["a"] == "DownloadOpen")
    # Remove the DownloadReadOrRelease and Commit immediately following DownloadOpen
    del rej_yield_dl[dl_idx + 1:dl_idx + 3]

    # 2. Commit while an upload is open (mutate final Rollback in o_concurrent_dl to Commit)
    rej_commit_up = copy.deepcopy(o_cdl)
    last_rb = max(i for i, e in enumerate(rej_commit_up) if e["a"] == "Rollback")
    rej_commit_up[last_rb]["a"] = "Commit"

    # 3. Upload ABORT restores OUT_TRAN while a download handle is still open
    rej_restore_dl = copy.deepcopy(o_cdl)
    # 2nd UploadEnd has inTran=1 (kept IN_TRAN because download is open); flip it to 0
    up_ends = [i for i, e in enumerate(rej_restore_dl) if e["a"] == "UploadEnd"]
    assert rej_restore_dl[up_ends[1]]["inTran"] == 1
    rej_restore_dl[up_ends[1]]["inTran"] = 0

    write_module(
        os.path.join(TLA_DIR, "StreamOwnershipTraceData.tla"),
        "StreamOwnershipTraceData",
        [
            ("TraceMulti", o_multi),
            ("TraceConcurrentDl", o_cdl),
            ("TraceAutoExpire", o_auto),
            ("TraceRejectYieldWithDl", rej_yield_dl),
            ("TraceRejectCommitInUpload", rej_commit_up),
            ("TraceRejectRestoreWithDl", rej_restore_dl),
        ],
    )

    # Boundary traces
    b_cancel, br1 = convert_boundary(parse_raw(os.path.join(TRACE_DIR, "b_cancel_h2.trace")))
    b_ro, br2 = convert_boundary(parse_raw(os.path.join(TRACE_DIR, "b_ro_gate.trace")))

    # Boundary reject traces
    # 1. Late cancel kills next INIT (mutate post-late-cancel BodyFinish("ok") -> "intr")
    rej_late = copy.deepcopy(b_cancel)
    cancels = [i for i, e in enumerate(rej_late) if e["a"] == "EnvCancel"]
    post_late_body = next(i for i in range(cancels[-1], len(rej_late)) if rej_late[i]["a"] == "BodyFinish")
    assert rej_late[post_late_body]["out"] == "ok"
    rej_late[post_late_body]["out"] = "intr"

    # 2. RO server allows INIT (mutate first EnterSrv ro=1 -> ro=0)
    rej_ro = copy.deepcopy(b_ro)
    first_enter = next(i for i, e in enumerate(rej_ro) if e["a"] == "EnterSrv")
    assert rej_ro[first_enter]["ro"] == 1
    rej_ro[first_enter]["ro"] = 0

    write_module(
        os.path.join(TLA_DIR, "StreamBoundaryTraceData.tla"),
        "StreamBoundaryTraceData",
        [
            ("TraceCancelH2", b_cancel),
            ("TraceRoGate", b_ro),
            ("TraceRejectLateCancelKills", rej_late),
            ("TraceRejectRoAllowsInit", rej_ro),
        ],
    )

    # Write witness-trace-* and reject-* cfgs
    o_invs = ["TraceNotDone"]
    write_cfg(
        os.path.join(TLA_DIR, "StreamOwnershipTrace.witness-trace-multi.cfg"),
        "violation TraceNotDone",
        "trace stops at Len(TraceLog) once the full run is consumed",
        "TSpec",
        [("NS", max(ms1, 2)), ("NH", max(mh1, 2)), ("MaxConn", max(mc1, 2)), ("MaxTr", 6), ("Mutant", '"none"')],
        "TraceMulti",
        o_invs,
    )
    write_cfg(
        os.path.join(TLA_DIR, "StreamOwnershipTrace.witness-trace-concurrent-dl.cfg"),
        "violation TraceNotDone",
        "trace stops at Len(TraceLog) once the full run is consumed",
        "TSpec",
        [("NS", max(ms2, 1)), ("NH", max(mh2, 2)), ("MaxConn", max(mc2, 1)), ("MaxTr", 8), ("Mutant", '"none"')],
        "TraceConcurrentDl",
        o_invs,
    )
    write_cfg(
        os.path.join(TLA_DIR, "StreamOwnershipTrace.witness-trace-auto-expire.cfg"),
        "violation TraceNotDone",
        "trace stops at Len(TraceLog) once the full run is consumed",
        "TSpec",
        [("NS", max(ms3, 2)), ("NH", max(mh3, 2)), ("MaxConn", max(mc3, 4)), ("MaxTr", 10), ("Mutant", '"none"')],
        "TraceAutoExpire",
        o_invs,
    )
    write_cfg(
        os.path.join(TLA_DIR, "StreamOwnershipTrace.reject-yield-with-dl.cfg"),
        "pass",
        "mutated trace yielding with an open download stops before Len(TraceLog)",
        "TSpec",
        [("NS", max(ms3, 2)), ("NH", max(mh3, 2)), ("MaxConn", max(mc3, 4)), ("MaxTr", 10), ("Mutant", '"none"')],
        "TraceRejectYieldWithDl",
        o_invs,
    )
    write_cfg(
        os.path.join(TLA_DIR, "StreamOwnershipTrace.reject-commit-in-upload.cfg"),
        "pass",
        "mutated trace committing inside an open upload stops before Len(TraceLog)",
        "TSpec",
        [("NS", max(ms2, 1)), ("NH", max(mh2, 2)), ("MaxConn", max(mc2, 1)), ("MaxTr", 8), ("Mutant", '"none"')],
        "TraceRejectCommitInUpload",
        o_invs,
    )
    write_cfg(
        os.path.join(TLA_DIR, "StreamOwnershipTrace.reject-restore-with-dl.cfg"),
        "pass",
        "mutated trace restoring OUT_TRAN while download is open stops before Len(TraceLog)",
        "TSpec",
        [("NS", max(ms2, 1)), ("NH", max(mh2, 2)), ("MaxConn", max(mc2, 1)), ("MaxTr", 8), ("Mutant", '"none"')],
        "TraceRejectRestoreWithDl",
        o_invs,
    )

    b_invs = ["TraceNotDone"]
    write_cfg(
        os.path.join(TLA_DIR, "StreamBoundaryTrace.witness-trace-cancel-h2.cfg"),
        "violation TraceNotDone",
        "trace stops at Len(TraceLog) once the full run is consumed",
        "TSpec",
        [("MaxReq", br1 + 2), ("Mutant", '"none"')],
        "TraceCancelH2",
        b_invs,
    )
    write_cfg(
        os.path.join(TLA_DIR, "StreamBoundaryTrace.witness-trace-ro-gate.cfg"),
        "violation TraceNotDone",
        "trace stops at Len(TraceLog) once the full run is consumed",
        "TSpec",
        [("MaxReq", br2 + 2), ("Mutant", '"none"')],
        "TraceRoGate",
        b_invs,
    )
    write_cfg(
        os.path.join(TLA_DIR, "StreamBoundaryTrace.reject-late-cancel-kills.cfg"),
        "pass",
        "mutated trace where late cancel kills INIT stops before Len(TraceLog)",
        "TSpec",
        [("MaxReq", br1 + 2), ("Mutant", '"none"')],
        "TraceRejectLateCancelKills",
        b_invs,
    )
    write_cfg(
        os.path.join(TLA_DIR, "StreamBoundaryTrace.reject-ro-allows-init.cfg"),
        "pass",
        "mutated trace where RO server allows INIT stops before Len(TraceLog)",
        "TSpec",
        [("MaxReq", br2 + 2), ("Mutant", '"none"')],
        "TraceRejectRoAllowsInit",
        b_invs,
    )

    print("CONVERTED:")
    print("  TraceMulti:        %d events (NS=%d NH=%d MaxConn=%d)" % (len(o_multi), ms1, mh1, mc1))
    print("  TraceConcurrentDl: %d events (NS=%d NH=%d MaxConn=%d)" % (len(o_cdl), ms2, mh2, mc2))
    print("  TraceAutoExpire:   %d events (NS=%d NH=%d MaxConn=%d)" % (len(o_auto), ms3, mh3, mc3))
    print("  TraceCancelH2:     %d events (MaxReq=%d)" % (len(b_cancel), br1))
    print("  TraceRoGate:       %d events (MaxReq=%d)" % (len(b_ro), br2))


if __name__ == "__main__":
    main()
