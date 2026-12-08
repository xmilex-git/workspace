------------------------- MODULE ApplyOwnerTrace -------------------------
(* Trace validation of ApplyOwner against the owner record code of an instrumented server (TLATRACE lines of
   fileio_lock_la_dbname and fileio_unlock_la_dbname, and of the applier's session). The unlock does not know
   its peer: it is the applier that holds. An unlock that leaves the record (the applier ends) is the model's
   GroupEnd, which the session's AppEnd line names. The end of the server is not logged. *)
EXTENDS ApplyOwner, ApplyOwnerTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
    /\ i < Len(TraceLog)
    /\ i' = i + 1
    /\ \/ Ev.a = "AppStart" /\ Start(Ev.p)
       \/ Ev.a = "AppEnd" /\ GroupEnd(Ev.p)
       \/ Ev.a = "LockEnter" /\ LockEnter(Ev.p)
       \/ Ev.a = "LockCheck" /\ LockCheck(Ev.p) /\ (Ev.r = "ok" <=> pc'[Ev.p] = "write")
       \/ Ev.a = "LockWrite" /\ LockWrite(Ev.p)
       \/ Ev.a = "UnlockEnter" /\ Ev.clear = 1 /\ \E p \in Peers : UnlockEnter(p)
       \/ Ev.a = "UnlockClear" /\ \E p \in Peers : UnlockClear(p)
       \/ Ev.a = "UnlockRelease" /\ Ev.clear = 1 /\ \E p \in Peers : UnlockRelease(p)
       \/ Ev.a \in {"UnlockEnter", "UnlockRelease"} /\ Ev.clear = 0 /\ (\E p \in Peers : pc[p] = "hold")
          /\ UNCHANGED vars
       \* the run's script edits the record file while no applier of this server holds it: the record another
       \* node's applier left there, and its removal
       \/ Ev.a \in {"EnvRecord", "EnvClear"} /\ (\A p \in Peers : pc[p] \in {"off", "idle"}) /\ mtx = "free"
          /\ rec' = (IF Ev.a = "EnvRecord" THEN Ev.p ELSE "none")
          /\ UNCHANGED <<pc, mtx, nEnd, stolen, ev>>

Hidden == ServerCrash /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
