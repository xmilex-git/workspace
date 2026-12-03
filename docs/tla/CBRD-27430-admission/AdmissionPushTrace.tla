------------------------- MODULE AdmissionPushTrace -------------------------
(* Trace validation: is a run of the instrumented build a behavior of AdmissionPush? The broker and the server
   append TLATRACE lines to one file; events.py orders them and names the databases, the changer threads and the
   client as the model does (MAP.md "Trace validation"). Every action is logged; Retry is put in before each
   connect after the first. Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS AdmissionPush, AdmissionPushTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
B(x) == IF x THEN 1 ELSE 0

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Start" /\ Start(Ev.s)
     \/ Ev.a = "Stop" /\ Stop(Ev.s)
     \/ Ev.a = "Write" /\ Write(Ev.s, Ev.t) /\ B(st'[Ev.s]) = Ev.v
     \/ Ev.a = "LockRead" /\ LockRead(Ev.s, Ev.t) /\ B(val'[Ev.s][Ev.t]) = Ev.v
     \/ Ev.a = "Send" /\ Send(Ev.s, Ev.t)
     \/ Ev.a = "Dial" /\ Dial(Ev.s)
     \/ Ev.a = "HelloAck" /\ HelloAck(Ev.s)
     \/ Ev.a = "HLockRead" /\ HLockRead(Ev.s) /\ B(hv'[Ev.s]) = Ev.v
     \/ Ev.a = "HSend" /\ HSend(Ev.s)
     \/ Ev.a = "Publish" /\ Publish(Ev.s)
     \/ Ev.a = "Deliver" /\ Deliver(Ev.s) /\ B(cache'[Ev.s]) = Ev.v
     \/ Ev.a = "ChanDie" /\ ChanDie(Ev.s)
     \/ Ev.a = "Notice" /\ Notice(Ev.s)
     \/ Ev.a = "Park" /\ Ev.res = "ackref0" /\ ParkNoChan(Ev.p)
     \/ Ev.a = "Park" /\ Ev.res # "ackref0" /\ Park(Ev.p) /\ cl'[Ev.p] = Ev.res
     \/ Ev.a = "Admit" /\ cd[Ev.p] = Ev.s /\ Admit(Ev.p) /\ cl'[Ev.p] = Ev.res
     \/ Ev.a = "Retry" /\ Retry(Ev.p)

TSpec == TInit /\ [][Logged]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
