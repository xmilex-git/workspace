--------------------------- MODULE InnerRestartTrace ---------------------------
(* Trace validation: is a run the instrumented build of edb367ce8b recorded (leader
   thread only) a behavior of InnerRestart? Logged (leader thread): Reset (kind,
   wasopen, err, st), MEnd (did), Done (leak). Not logged: the pass choice, reads, the end
   of a serial pass, a move without reset. *)
EXTENDS InnerRestart, InnerRestartTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

ResetMatches ==
  /\ (Ev.kind = "start") <=> (status = "ended")
  /\ (Ev.wasopen = 1) <=> lsidOpen
  /\ (Ev.err = 1) <=> (failed' /\ ~failed)
  /\ Ev.st = status'

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Reset" /\ (RowReset \/ MoveReset) /\ ResetMatches
     \/ Ev.a = "MEnd"  /\ MEnd /\ ((Ev.did = 1) <=> (status = "started"))
     \/ Ev.a = "Done"  /\ phase = "done" /\ cnt = Ev.leak /\ UNCHANGED vars

\* Clear is not logged: the leader's inner is ended by the block iterator's close path when
\* the outer ends, before qexec_clear_xasl (whose SCAN_PROC event fired for worker clones only)
Hidden == (SerialPass \/ Read \/ EndRows \/ MovePlain \/ LastPart \/ Clear) /\ UNCHANGED i
TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
