---------------------------- MODULE FoldOwnerTrace ----------------------------
(* Trace validation: is a run the instrumented build recorded a behavior of FoldOwner? Each logged event is the
   action it names, by that connection, with the logged outcome. What the build does not log may happen in
   between: a connection opening or closing, a request arriving, the end of a tool's session that never owned
   the flashback session (it calls no reset). Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS FoldOwner, FoldOwnerTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ /\ Ev.a = "Claim"
        /\ SumClaim(Ev.p) \/ SumClaimLate(Ev.p) \/ SumClaimClosed(Ev.p)
        /\ (Ev.res = 0) <=> (pc'[Ev.p] = "idle")
        /\ (Ev.res = 1) <=> (ownerId' = Ev.p /\ pc'[Ev.p] = "sum_clear")
        /\ (Ev.res = 2) <=> (ownerId' = "none" /\ pc'[Ev.p] = "sum_clear")
        /\ (Ev.k = "sess") <=> (Ev.p \in Sess)
     \/ Ev.a = "Clear" /\ SumClear(Ev.p) /\ ((Ev.own = 1) <=> IsOwner(Ev.p))
     \/ Ev.a = "Range" /\ SumRange(Ev.p) /\ ((Ev.own = 1) <=> IsOwner(Ev.p))
     \/ Ev.a = "End" /\ (SumEnd(Ev.p) \/ LogMore(Ev.p)) /\ ((Ev.own = 1) <=> IsOwner(Ev.p))
     \/ Ev.a = "Begin" /\ LogBegin(Ev.p) /\ ((Ev.ok = 1) <=> (pc'[Ev.p] = "log"))
     \/ Ev.a = "Reset" /\ (SumFail(Ev.p) \/ LogFinish(Ev.p) \/ SessEndReset(Ev.p)) /\ ((Ev.own = 1) <=> IsOwner(Ev.p))
Hidden ==
  /\ UNCHANGED i
  /\ \E c \in Conn :
        \/ SockOpen(c) \/ SockClose(c) \/ SessOpen(c) \/ SessEndFree(c) \/ SumReceive(c)
        \/ (~IsOwner(c) /\ SessEndReset(c))
TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
===============================================================================
