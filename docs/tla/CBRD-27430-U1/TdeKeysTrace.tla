----------------------------- MODULE TdeKeysTrace -----------------------------
(* Trace validation: is a run the instrumented build recorded a behavior of TdeKeys? Every action is logged; the
   key file of the recorded database starts with its first key (slot 1). *)
EXTENDS TdeKeys, TdeKeysTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit ==
  /\ lock = "none" /\ keys = {1}
  /\ tpc = [t \in Tde |-> "start"]
  /\ pick = [t \in Tde |-> 0]
  /\ shared = [t \in Tde |-> FALSE]
  /\ bpc = "idle" /\ bfd = "none" /\ lost = FALSE /\ badRead = FALSE
  /\ i = 0
Ev == TraceLog[i + 1]
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "TryLock" /\ TryLock(Ev.p) /\ ((Ev.ok = 1) <=> (tpc'[Ev.p] = "locked"))
     \/ Ev.a = "Open" /\ Open(Ev.p)
     \/ Ev.a = "Pick" /\ Pick(Ev.p) /\ pick'[Ev.p] = Ev.slot
     \/ Ev.a = "Write" /\ Write(Ev.p)
     \/ Ev.a = "Close" /\ Close(Ev.p)
     \/ Ev.a = "BackupMount" /\ BackupMount
     \/ Ev.a = "BackupRead" /\ BackupRead
     \/ Ev.a = "BackupDismount" /\ BackupDismount
TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
===============================================================================
