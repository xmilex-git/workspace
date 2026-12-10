---------------------------- MODULE LogUnitTrace ----------------------------
(* Trace validation: is a run of the instrumented build a behavior of LogUnit? broker_changer, the broker and the
   server append TLATRACE lines to one file; events.py orders them by CLOCK_MONOTONIC and renames tokens into
   sessions, seqs into 0 (the broker's start), 1, 2, ... in the order they were taken, and log numbers into the
   numbers of their sessions (MAP.md "Trace validation"). Every action is logged; there is no hidden step.
   Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS LogUnit, LogUnitTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Bit(x) == IF x THEN 1 ELSE 0

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "AChangeSql" /\ AChangeSql
     \/ Ev.a = "AChangeOther" /\ AChangeOther
     \/ Ev.a = "ATarget" /\ ATarget(Ev.id)
     \/ Ev.a = "BRestart" /\ BRestart
     \/ Ev.a = "SStart" /\ SStart(Ev.s) /\ bq'[Ev.s] = Ev.q /\ bsq'[Ev.s] = Ev.sq
     \/ Ev.a = "SLogin" /\ SLogin(Ev.s)
     \/ Ev.a = "SFinish" /\ SFinish(Ev.s)
     \/ Ev.a = "CStartPush" /\ CStartPush
     \/ Ev.a = "CStartTarget" /\ \E r \in treq : r.id = Ev.id /\ CStartTarget(r)
     \/ Ev.a = "CSnap" /\ CSnap /\ cq' = Ev.q /\ (ckind = "C" => csq' = Ev.sq)
     \/ Ev.a = "CSend" /\ CSend(1)
     \/ Ev.a = "CReply" /\ CReply(1)
     \/ Ev.a = "CTimeout" /\ CTimeout(1)
     \/ Ev.a = "CDone" /\ CDone /\ (ckind = "T" => caff = Ev.aff)
     \/ Ev.a = "HBegin" /\ \E m \in net : m.q = Ev.q /\ HBegin(m)
     \/ Ev.a = "HWrite" /\ HWrite(Ev.s) /\ Bit(wph'[Ev.s] = "flag") = Ev.take
     \/ Ev.a = "HFlag" /\ HFlag(Ev.s)
     \/ Ev.a = "HEnd" /\ HEnd(1)
     \/ Ev.a = "TClear" /\ TClear(Ev.s)
     \/ Ev.a = "TRead" /\ TRead(Ev.s) /\ hq'[Ev.s] = Ev.q /\ hoq'[Ev.s] = Ev.oq

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
