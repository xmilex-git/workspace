--------------------------- MODULE DispatchTrace ---------------------------
(* Trace validation of Dispatch. events_dispatch.py orders the TLATRACE lines of the instrumented cub_broker by
   CLOCK_MONOTONIC and renames them (MAP.md "Trace validation"). No hidden step: a step the build takes without a line
   of its own (a lane's Resume) is written by the converter from the lines around it. *)
EXTENDS Dispatch, DispatchTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Arrive" /\ Arrive(Ev.c)
     \/ Ev.a = "RecvGo" /\ RecvGo
     \/ Ev.a = "RouteStep" /\ RouteStep(Ev.c)
     \/ Ev.a = "Take" /\ TakeC(Ev.w, Ev.c)
     \/ Ev.a = "Reply" /\ Reply(Ev.x, Ev.ok = 1) /\ ServerOps
     \/ Ev.a = "Timeout" /\ Timeout(Ev.x) /\ ServerOps
     \/ Ev.a = "Resume" /\ Resume(Ev.w)

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
