#!/usr/bin/env python3
"""Convert recorded B5 TLATRACE logs into TLA+ TraceData modules and trace cfgs."""
import pathlib

TLA_DIR = pathlib.Path("/home/cubrid/dev/workspace/docs/tla/CBRD-27430-B5")
TRACES = TLA_DIR / "traces"

def parse_log(path):
    events = []
    for line in path.read_text().splitlines():
        if not line.startswith("TLATRACE "):
            continue
        parts = line.split()
        ts = int(parts[1])
        act = parts[2]
        kv = {}
        for tok in parts[3:]:
            if "=" in tok:
                k, v = tok.split("=", 1)
                kv[k] = int(v)
        events.append((ts, act, kv))
    events.sort(key=lambda x: x[0])
    return events

def convert_cancel(path):
    raw = parse_log(path)
    # Drop trailing non-EXECUTE SendReq/RecvFinal pair (from ;exit silent tran)
    out = []
    i = 0
    while i < len(raw):
        ts, act, kv = raw[i]
        if act == "SendReq":
            # Keep only SendReq followed by SrvStart (CAS_CSQL_SUB_EXECUTE)
            if i + 1 < len(raw) and raw[i + 1][1] == "SrvStart":
                out.append({"a": "SendReq"})
            else:
                # Skip the matching RecvFinal of the non-EXECUTE ;exit tran
                if i + 1 < len(raw) and raw[i + 1][1] == "RecvFinal":
                    i += 2
                    continue
        elif act == "SrvStart":
            out.append({"a": "SrvStart", "k": "plain"})
        elif act == "SrvFinish":
            out.append({"a": "SrvFinishInterrupted"} if kv["interrupted"] else {"a": "SrvFinishNormal", "up": 0})
        elif act == "SrvHandleCancel":
            out.append({
                "a": "SrvHandleCancel",
                "sid": 1 if kv["sid_ok"] else 2,
                "cancelled": kv["cancelled"],
                "hit": kv["hit"],
            })
        else:
            out.append({"a": act})
        i += 1
    return out

FC_SEND_DATA, FC_END, FC_INIT, FC_ABORT = 45, 46, 47, 48
ER_INTERRUPTED = -4

def convert_upload(path):
    """A driver's upload run: the probe's SendReq/RecvFinal/DriverCancel/SpoofCancel and the server's
    DrvStart/DrvFinish (cas_dispatch.c request bracket) and SrvHandleCancel."""
    raw = parse_log(path)
    out = []
    for i, (ts, act, kv) in enumerate(raw):
        if act == "DrvStart":
            fin = next(k for (_, a, k) in raw[i + 1:] if a == "DrvFinish")
            assert fin["fc"] == kv["fc"], (kv, fin)
            fc = kv["fc"]
            if not kv["up"]:
                kind = "init" if fc == FC_INIT else "plain"
            elif fc == FC_SEND_DATA:
                kind = "end" if (fin["err"] >= 0 and not fin["up"]) else "data"
            elif fc == FC_END:
                kind = "end"
            elif fc == FC_ABORT:
                kind = "abort"
            else:
                kind = "other"
            out.append({"a": "SrvStart", "k": kind})
        elif act == "DrvFinish":
            if kv["err"] == ER_INTERRUPTED:
                out.append({"a": "SrvFinishInterrupted"})
            else:
                out.append({"a": "SrvFinishNormal", "up": kv["up"]})
        elif act == "SrvHandleCancel":
            out.append({"a": "SrvHandleCancel", "sid": 3 if kv["sid_ok"] else 2,
                        "cancelled": kv["cancelled"], "hit": kv["hit"]})
        else:
            out.append({"a": act})
    return out

def convert_fd(path):
    raw = parse_log(path)
    ch_map = {}
    tok_to_slot = {}
    fd_map = {}
    out = []
    for ts, act, kv in raw:
        if act == "Accept":
            c = len(ch_map) + 1
            ch_map[kv["ch"]] = c
            os_fd = kv["fd"]
            if os_fd not in fd_map:
                fd_map[os_fd] = len(fd_map) + 1
            out.append({"a": "Accept", "c": c, "f": fd_map[os_fd]})
        elif act in ("DirectRejectEarly", "ChannelExitAfterTransfer"):
            out.append({"a": act, "c": ch_map[kv["ch"]]})
        elif act in ("DirectPrep", "DirectCommit", "DirectAbortPrep"):
            c = ch_map[kv["ch"]]
            tok_to_slot[kv["token"]] = c
            out.append({"a": act, "c": c})
        elif act == "SessUnregister":
            out.append({"a": "SessUnregister", "c": tok_to_slot[kv["token"]], "dse": kv["direct_sess_end"]})
        elif act == "SessFinishClose":
            out.append({"a": "SessFinishClose", "c": tok_to_slot[kv["token"]]})
        else:
            out.append({"a": act})
    return out

def fmt_rec(rec):
    parts = []
    for k, v in rec.items():
        if isinstance(v, str):
            parts.append('%s |-> "%s"' % (k, v))
        else:
            parts.append('%s |-> %d' % (k, v))
    return "[%s]" % ", ".join(parts)

def fmt_seq(name, seq):
    lines = ["%s == <<" % name]
    for idx, r in enumerate(seq):
        comma = "," if idx + 1 < len(seq) else ""
        lines.append("  %s%s" % (fmt_rec(r), comma))
    lines.append(">>")
    return "\n".join(lines)

cancel_real = convert_cancel(TRACES / "cancel-real.log")
cancel_spoof = convert_cancel(TRACES / "cancel-spoof.log")

# Rejected cancel traces:
# 1. BadWrongSidHit: spoof_run mutated so wrong-sid cancel claims cancelled=1
bad_wrong_sid = [dict(r) for r in cancel_spoof]
for r in bad_wrong_sid:
    if r["a"] == "SrvHandleCancel" and r["sid"] == 2:
        r["cancelled"] = 1
# 2. BadStaleInt: cancel_real mutated so Req 3 (normal) ends with SrvFinishInterrupted without a cancel
bad_stale_int = [dict(r) for r in cancel_real]
for idx in range(len(bad_stale_int) - 1, -1, -1):
    if bad_stale_int[idx]["a"] == "SrvFinishNormal":
        bad_stale_int[idx]["a"] = "SrvFinishInterrupted"
        break

up_between = convert_upload(TRACES / "upload-between.log")
up_abort = convert_upload(TRACES / "upload-abort.log")
up_late = convert_upload(TRACES / "upload-late.log")
nreq = lambda seq: sum(1 for r in seq if r["a"] == "SendReq")

# Rejected upload traces:
# 3. BadUploadMissed: upload-between mutated so the data request after the accepted cancel ends normally
bad_up_missed = [dict(r) for r in up_between]
for idx, r in enumerate(bad_up_missed):
    if r["a"] == "SrvFinishInterrupted":
        bad_up_missed[idx] = {"a": "SrvFinishNormal", "up": 1}
        break
# 4. BadIdleHit: upload-abort mutated so the cancel an idle session accepted claims an interrupt
bad_idle_hit = [dict(r) for r in up_abort]
for r in bad_idle_hit:
    if r["a"] == "SrvHandleCancel" and r["cancelled"] == 1 and r["hit"] == 0:
        r["hit"] = 1
        break
else:
    raise SystemExit("upload-abort has no idle accepted cancel")

(TLA_DIR / "ThinCancelTraceData.tla").write_text(
    "-------------------------- MODULE ThinCancelTraceData --------------------------\n"
    "(* Recorded from the instrumented optdebug build of cas-fold-v2 (MAP.md, Trace validation).\n"
    "   Sources: traces/cancel-real.log, traces/cancel-spoof.log, traces/upload-between.log,\n"
    "   traces/upload-abort.log, traces/upload-late.log. *)\n\n"
    + fmt_seq("CancelReal", cancel_real) + "\n\n"
    + fmt_seq("CancelSpoof", cancel_spoof) + "\n\n"
    + fmt_seq("BadWrongSidHit", bad_wrong_sid) + "\n\n"
    + fmt_seq("BadStaleInt", bad_stale_int) + "\n\n"
    + fmt_seq("UploadBetween", up_between) + "\n\n"
    + fmt_seq("UploadAbort", up_abort) + "\n\n"
    + fmt_seq("UploadLate", up_late) + "\n\n"
    + fmt_seq("BadUploadMissed", bad_up_missed) + "\n\n"
    + fmt_seq("BadIdleHit", bad_idle_hit) + "\n"
    + "================================================================================\n"
)

fd_lifecycle = convert_fd(TRACES / "fd-lifecycle.log")

# Rejected FD traces:
# 1. BadCloseBeforeUnreg: swap SessUnregister and SessFinishClose for slot 2
bad_close_early = [dict(r) for r in fd_lifecycle]
for idx in range(len(bad_close_early) - 1):
    if bad_close_early[idx]["a"] == "SessUnregister" and bad_close_early[idx + 1]["a"] == "SessFinishClose":
        bad_close_early[idx], bad_close_early[idx + 1] = bad_close_early[idx + 1], bad_close_early[idx]
        break
# 2. BadDirectSessEnd: SessUnregister claims direct_sess_end = 1
bad_dse = [dict(r) for r in fd_lifecycle]
for r in bad_dse:
    if r["a"] == "SessUnregister":
        r["dse"] = 1
        break

(TLA_DIR / "DirectConnectFdTraceData.tla").write_text(
    "----------------------- MODULE DirectConnectFdTraceData ------------------------\n"
    "(* Recorded from the instrumented optdebug build of cas-fold-v2 (MAP.md, Trace validation).\n"
    "   Source: traces/fd-lifecycle.log. *)\n\n"
    + fmt_seq("FdLifecycle", fd_lifecycle) + "\n\n"
    + fmt_seq("BadCloseBeforeUnreg", bad_close_early) + "\n\n"
    + fmt_seq("BadDirectSessEnd", bad_dse) + "\n"
    + "================================================================================\n"
)

# Write trace cfgs
cfgs = {
    "ThinCancelTrace.witness-trace-cancel.cfg": (
        "\\* expect: violation TraceNotDone\n"
        "\\* deadlock-off: trace stops before completion if any recorded event contradicts ThinCancel\n"
        "SPECIFICATION TSpec\n"
        "CONSTANTS MaxReq = 3  MaxFrames = 2  Mutant = \"none\"  Client = \"thin\"\n"
        "CONSTANT TraceLog <- CancelReal\n"
        "INVARIANT TraceNotDone\n"
        "CHECK_DEADLOCK FALSE\n"
    ),
    "ThinCancelTrace.witness-trace-spoof.cfg": (
        "\\* expect: violation TraceNotDone\n"
        "\\* deadlock-off: trace stops before completion if any recorded event contradicts ThinCancel\n"
        "SPECIFICATION TSpec\n"
        "CONSTANTS MaxReq = 2  MaxFrames = 2  Mutant = \"none\"  Client = \"thin\"\n"
        "CONSTANT TraceLog <- CancelSpoof\n"
        "INVARIANT TraceNotDone\n"
        "CHECK_DEADLOCK FALSE\n"
    ),
    "ThinCancelTrace.reject-wrong-sid-hit.cfg": (
        "\\* expect: pass\n"
        "\\* deadlock-off: tampered trace where spoofed sid claims cancelled=1 must be rejected\n"
        "SPECIFICATION TSpec\n"
        "CONSTANTS MaxReq = 2  MaxFrames = 2  Mutant = \"none\"  Client = \"thin\"\n"
        "CONSTANT TraceLog <- BadWrongSidHit\n"
        "INVARIANT TraceNotDone\n"
        "CHECK_DEADLOCK FALSE\n"
    ),
    "ThinCancelTrace.reject-stale-int.cfg": (
        "\\* expect: pass\n"
        "\\* deadlock-off: tampered trace where Req 3 is aborted without a cancel must be rejected\n"
        "SPECIFICATION TSpec\n"
        "CONSTANTS MaxReq = 3  MaxFrames = 2  Mutant = \"none\"  Client = \"thin\"\n"
        "CONSTANT TraceLog <- BadStaleInt\n"
        "INVARIANT TraceNotDone\n"
        "CHECK_DEADLOCK FALSE\n"
    ),
    "DirectConnectFdTrace.witness-trace-lifecycle.cfg": (
        "\\* expect: violation TraceNotDone\n"
        "\\* deadlock-off: trace stops before completion if any recorded event contradicts DirectConnectFd\n"
        "SPECIFICATION TSpec\n"
        "CONSTANTS NC = 3  NF = 2  Mutant = \"none\"\n"
        "CONSTANT TraceLog <- FdLifecycle\n"
        "INVARIANT TraceNotDone\n"
        "CHECK_DEADLOCK FALSE\n"
    ),
    "DirectConnectFdTrace.reject-close-before-unreg.cfg": (
        "\\* expect: pass\n"
        "\\* deadlock-off: tampered trace swapping close before unregister must be rejected\n"
        "SPECIFICATION TSpec\n"
        "CONSTANTS NC = 3  NF = 2  Mutant = \"none\"\n"
        "CONSTANT TraceLog <- BadCloseBeforeUnreg\n"
        "INVARIANT TraceNotDone\n"
        "CHECK_DEADLOCK FALSE\n"
    ),
    "DirectConnectFdTrace.reject-direct-session-end.cfg": (
        "\\* expect: pass\n"
        "\\* deadlock-off: tampered trace emitting SESSION_END for a direct session must be rejected\n"
        "SPECIFICATION TSpec\n"
        "CONSTANTS NC = 3  NF = 2  Mutant = \"none\"\n"
        "CONSTANT TraceLog <- BadDirectSessEnd\n"
        "INVARIANT TraceNotDone\n"
        "CHECK_DEADLOCK FALSE\n"
    ),
}
def up_cfg(expect, why, n, name):
    return ("\\* expect: %s\n\\* deadlock-off: %s\nSPECIFICATION TSpec\n"
            "CONSTANTS MaxReq = %d  MaxFrames = 1  Mutant = \"none\"  Client = \"driver\"\n"
            "CONSTANT TraceLog <- %s\nINVARIANT TraceNotDone\nCHECK_DEADLOCK FALSE\n" % (expect, why, n, name))

STOP = "trace stops before completion if any recorded event contradicts ThinCancel"
cfgs["ThinCancelTrace.witness-trace-upload-between.cfg"] = up_cfg("violation TraceNotDone", STOP, nreq(up_between), "UploadBetween")
cfgs["ThinCancelTrace.witness-trace-upload-abort.cfg"] = up_cfg("violation TraceNotDone", STOP, nreq(up_abort), "UploadAbort")
cfgs["ThinCancelTrace.witness-trace-upload-late.cfg"] = up_cfg("violation TraceNotDone", STOP, nreq(up_late), "UploadLate")
cfgs["ThinCancelTrace.reject-upload-missed.cfg"] = up_cfg("pass", "tampered trace where the data request after an accepted cancel ends normally must be rejected", nreq(up_between), "BadUploadMissed")
cfgs["ThinCancelTrace.reject-idle-hit.cfg"] = up_cfg("pass", "tampered trace where an idle session's accepted cancel claims an interrupt must be rejected", nreq(up_abort), "BadIdleHit")
for name, content in cfgs.items():
    (TLA_DIR / name).write_text(content)
print("GENERATED %d cancel_real, %d cancel_spoof, %d fd_lifecycle events and %d cfgs" % (
    len(cancel_real), len(cancel_spoof), len(fd_lifecycle), len(cfgs)))
