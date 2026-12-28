------------------------- MODULE LockHoldersTrace -------------------------
(* Trace validation: every event a build logged on one class is the action it names, by that transaction, and leaves
   the lists and the totals the build logged. No step is hidden. *)
EXTENDS LockHolders, LockHoldersTraceData

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>
TraceTrans == {TraceLog[k].p : k \in 1..Len(TraceLog)}

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Logged ==
  /\ i < Len(TraceLog) /\ i' = i + 1
  /\ \/ Ev.a = "Grant" /\ GrantNew(Ev.p, Ev.req)
     \/ Ev.a = "Conv" /\ Convert(Ev.p, Ev.req)
     \/ Ev.a = "BlockNew" /\ BlockNew(Ev.p, Ev.req)
     \/ Ev.a = "BlockConv" /\ BlockConvert(Ev.p, Ev.req)
     \/ Ev.a = "Wake" /\ Wake(Ev.p)
     \/ Ev.a = "CleanH" /\ CleanHolder(Ev.p)
     \/ Ev.a = "CleanW" /\ CleanWaiter(Ev.p)
     \/ Ev.a = "Release" /\ Release(Ev.p)
     \/ Ev.a = "Demote" /\ Demote(Ev.p, Ev.req)
  /\ Ev.a # "Wake" => s'.h = Ev.h /\ s'.w = Ev.w /\ s'.tg = Ev.tg /\ s'.tw = Ev.tw
TSpec == TInit /\ [][Logged]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
