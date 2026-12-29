--------------------------- MODULE LimitKillTrace ---------------------------
(* Trace validation: is a run the instrumented build recorded a behavior of LimitKill? The log is the events of the
   session that the memory limit kills, from its first request to the free of its state, with the killer's steps and
   the login that takes its transaction index after it. Each event is logged inside its step (MAP.md).

   Not logged: that the driver closes its socket (Leave), so an end of file with the socket not shut is one; and that
   the session is unreferenced (Detach), which the end of its state or the mark of the connection shows. The build
   marks the connection inside KShut's critical section; KLock of the model does both in one step. *)
EXTENDS LimitKill, LimitKillTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>
Log == TraceLog

TInit == Init /\ i = 0
Ev == Log[i + 1]

Hidden == /\ i' = i /\ Detach
Logged ==
  /\ i < Len(Log)
  /\ i' = i + 1
  /\ \/ Ev.a = "Read" /\ Read
     \/ Ev.a = "Suspend" /\ Suspend
     \/ Ev.a = "Woken" /\ Woken
     \/ Ev.a = "WaitOver" /\ WaitOver
     \/ Ev.a = "Take" /\ Take
     \/ Ev.a = "Reply" /\ Reply /\ ((Ev.up = 1) <=> intr')
     \/ Ev.a = "Eof" /\ (Eof \/ (~shut /\ Leave))
     \/ Ev.a = "Mark" /\ Mark
     \/ Ev.a = "Release" /\ Release
     \/ Ev.a = "FreeConn" /\ FreeConn
     \/ Ev.a = "Reuse" /\ Reuse
     \/ Ev.a = "Choose" /\ Choose
     \/ Ev.a = "KLock" /\ KLock /\ saw'
     \/ Ev.a = "KShut" /\ KShut
     \/ Ev.a = "KRaise" /\ KRaise
     \/ Ev.a = "KUnlock" /\ KUnlock
     \/ Ev.a = "KWake" /\ ((Ev.w = 1) <=> (idx = "v" /\ intr /\ vpc = "susp")) /\ KWake
     \/ Ev.a = "Remove" /\ Remove

TNext == Logged \/ Hidden
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(Log)
=============================================================================
