---------------------------- MODULE QrSharedTrace ----------------------------
(* Trace validation of QrShared against a recorded runtime trace of
   query_replace.c (bridge_qr_shared_ functions).  No hidden step. *)
EXTENDS QrShared, QrSharedTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "BrokerRestart" /\ BrokerRestart /\ gen' = Ev.gen
     \/ Ev.a = "AdminReenable" /\ AdminReenable /\ adminSeq' = Ev.seq
     \/ Ev.a = "Observe" /\ Observe(Ev.s) /\ obsGen'[Ev.s] = Ev.gen
     \/ Ev.a = "Acquire" /\ Acquire(Ev.s)
        /\ held'[Ev.s] # 0
        /\ refcnt'[held'[Ev.s]] = Ev.ref
        /\ stale'[held'[Ev.s]] = (Ev.stale = 1)
     \/ Ev.a = "RecordStrikeAtomic" /\ RecordStrikeAtomic(Ev.s)
        /\ streak'[held[Ev.s]] = Ev.streak
        /\ dis'[held[Ev.s]] = (Ev.dis = 1)
     \/ Ev.a = "SetDisabled" /\ SetDisabled(Ev.s)
        /\ dis'[held[Ev.s]] = (Ev.dis = 1)
     \/ Ev.a = "IsDisabled" /\ IsDisabled(Ev.s)
        /\ dis'[held[Ev.s]] = (Ev.dis = 1)
     \/ Ev.a = "Release" /\ Release(Ev.s)
        /\ refcnt'[held[Ev.s]] = Ev.ref
        /\ (est'[held[Ev.s]] = "freed") = (Ev.freed = 1)

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
===============================================================================
