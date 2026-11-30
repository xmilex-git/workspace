------------------------- MODULE StreamBoundaryTrace ------------------------
(* Trace validation of StreamBoundary: checks that recorded single-session
   in-process boundary runs (cancel/H2 late-cancel clearing, read-only write
   gate C5, enter_server -> body -> unuse -> exit_server -> cl_post) are
   behaviors of StreamBoundary. Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS StreamBoundary, StreamBoundaryTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
B(x) == IF x THEN 1 ELSE 0

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "EnvReadOnly" /\ EnvReadOnly
     \/ Ev.a = "EnvCancel" /\ EnvCancel
     \/ Ev.a = "Dispatch" /\ Dispatch(Ev.op) /\ B(clUp) = Ev.clUp /\ B(~clUp) = Ev.cleared
     \/ Ev.a = "EnterSrv" /\ EnterSrv /\ B(er' = "ro") = Ev.ro
     \/ Ev.a = "BodyFinish" /\ BodyFinish(Ev.out)
     \/ Ev.a = "Unuse" /\ Unuse /\ B(srvPend) = Ev.pend
     \/ Ev.a = "ExitSrv" /\ ExitSrv /\ er' = Ev.er
     \/ Ev.a = "ClPost" /\ ClPost /\ B(clUp') = Ev.clUp /\ B(clDl') = Ev.clDl

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
