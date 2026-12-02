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
        elif act == "SrvFinish":
            out.append({"a": "SrvFinishInterrupted" if kv["interrupted"] else "SrvFinishNormal"})
        elif act == "SrvHandleCancel":
            out.append({
                "a": "SrvHandleCancel",
                "sid": 1 if kv["sid_ok"] else 2,
                "cancelled": kv["cancelled"],
            })
        else:
            out.append({"a": act})
        i += 1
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

(TLA_DIR / "ThinCancelTraceData.tla").write_text(
    "-------------------------- MODULE ThinCancelTraceData --------------------------\n"
    "(* Recorded from instrumented optdebug build of cas-fold-v2 6a06b1e675.\n"
    "   Sources: traces/cancel-real.log, traces/cancel-spoof.log. *)\n\n"
    + fmt_seq("CancelReal", cancel_real) + "\n\n"
    + fmt_seq("CancelSpoof", cancel_spoof) + "\n\n"
    + fmt_seq("BadWrongSidHit", bad_wrong_sid) + "\n\n"
    + fmt_seq("BadStaleInt", bad_stale_int) + "\n"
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
    "(* Recorded from instrumented optdebug build of cas-fold-v2 6a06b1e675.\n"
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
        "CONSTANTS MaxReq = 3  MaxFrames = 2  Mutant = \"none\"\n"
        "CONSTANT TraceLog <- CancelReal\n"
        "INVARIANT TraceNotDone\n"
        "CHECK_DEADLOCK FALSE\n"
    ),
    "ThinCancelTrace.witness-trace-spoof.cfg": (
        "\\* expect: violation TraceNotDone\n"
        "\\* deadlock-off: trace stops before completion if any recorded event contradicts ThinCancel\n"
        "SPECIFICATION TSpec\n"
        "CONSTANTS MaxReq = 2  MaxFrames = 2  Mutant = \"none\"\n"
        "CONSTANT TraceLog <- CancelSpoof\n"
        "INVARIANT TraceNotDone\n"
        "CHECK_DEADLOCK FALSE\n"
    ),
    "ThinCancelTrace.reject-wrong-sid-hit.cfg": (
        "\\* expect: pass\n"
        "\\* deadlock-off: tampered trace where spoofed sid claims cancelled=1 must be rejected\n"
        "SPECIFICATION TSpec\n"
        "CONSTANTS MaxReq = 2  MaxFrames = 2  Mutant = \"none\"\n"
        "CONSTANT TraceLog <- BadWrongSidHit\n"
        "INVARIANT TraceNotDone\n"
        "CHECK_DEADLOCK FALSE\n"
    ),
    "ThinCancelTrace.reject-stale-int.cfg": (
        "\\* expect: pass\n"
        "\\* deadlock-off: tampered trace where Req 3 is aborted without a cancel must be rejected\n"
        "SPECIFICATION TSpec\n"
        "CONSTANTS MaxReq = 3  MaxFrames = 2  Mutant = \"none\"\n"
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
for name, content in cfgs.items():
    (TLA_DIR / name).write_text(content)
print("GENERATED %d cancel_real, %d cancel_spoof, %d fd_lifecycle events and %d cfgs" % (
    len(cancel_real), len(cancel_spoof), len(fd_lifecycle), len(cfgs)))
