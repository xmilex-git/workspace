--------------------------- MODULE KillWakeTrace ---------------------------
(* Trace validation: is a run the instrumented build recorded a behavior of KillWake? The log is the events of one
   session's transaction from the first request its thread reads in the recorded window to its end of file. The
   build logs, in the step that does it: a request read from the driver's socket or its end of file (Read, Eof),
   the outermost enter_server and exit_server (Enter, Leave), an interrupt the session's own thread takes (Check),
   the suspend of SLEEP and what ended it (Sleep, Woken, SleepOver), the clear at the end of the driver's request
   (Reply), the killer's shutdown of the socket, its interrupt, its wake with whether a suspended thread was found,
   its count and the end of net_server_wakeup_workers (KShut, KIntr, KWake, KCount, KWake2), the shutdown's
   interrupt (XIntr), and the aborter's count with what it did (ACount, AAct).

   Not logged: the driver's send. The requests of the session's retirement after its end of file are cut from the
   log (the model has no retirement). *)
EXTENDS KillWake, KillWakeTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Read" /\ Read
     \/ Ev.a = "Eof" /\ Eof
     \/ Ev.a = "Enter" /\ Enter
     \/ Ev.a = "Check" /\ Check
     \/ Ev.a = "Leave" /\ Leave
     \/ Ev.a = "Sleep" /\ Sleep
     \/ Ev.a = "Woken" /\ Woken
     \/ Ev.a = "SleepOver" /\ SleepOver
     \/ Ev.a = "Reply" /\ Reply
     \/ Ev.a = "KShut" /\ KShut
     \/ Ev.a = "KIntr" /\ KIntr
     \/ Ev.a = "KWake" /\ ((Ev.w = 1) <=> (spc = "susp")) /\ KWake
     \/ Ev.a = "KCount" /\ ((Ev.n > 0) <=> inreq) /\ KCount
     \/ Ev.a = "KWake2" /\ KWake2
     \/ Ev.a = "XIntr" /\ XIntr
     \/ Ev.a = "ACount" /\ ((Ev.n > 0) <=> inreq) /\ ACount
     \/ Ev.a = "AAct" /\ ((Ev.abort = 1) <=> (acnt = 0)) /\ AAct

Hidden ==
  /\ i' = i
  /\ Send

TNext == Logged \/ Hidden
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
