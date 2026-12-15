--------------------------- MODULE HaNoticeTrace ---------------------------
(* Trace validation of HaNotice: a run of the instrumented build (tools/fold-v2/harness/r680: instrument.py,
   trace/run.sh, events.py) is a behavior of the spec. Every model action is logged, so no step is hidden; each event
   names its client and the outcome the code took, which the matching action must produce. *)
EXTENDS HaNotice, HaNoticeTraceData, Sequences

CONSTANT TraceLog

VARIABLE i

tvars == <<vars, i>>

B(x) == x = 1

TInit == Init /\ i = 0

Logged ==
  /\ i < Len(TraceLog)
  /\ LET e == TraceLog[i + 1]
     IN \/ e.a = "Write" /\ Write /\ st' = B(e.st)
        \/ e.a = "Push" /\ Push
        \/ e.a = "Take" /\ Take /\ cv' = B(e.st)
        \/ e.a = "Ack" /\ Ack
        \/ e.a = "RecvAck" /\ RecvAck /\ nv' = B(e.st)
        \/ e.a = "ChanDown" /\ ChanDown
        \/ e.a = "ChanUp" /\ ChanUp /\ cv' = B(e.st)
        \/ e.a = "BeginReq" /\ BeginReq(e.p) /\ dr'[e.p] = "busy"
        \/ e.a = "EndTran" /\ EndTran(e.p) /\ (dr'[e.p] = "closed") = B(e.reset)
        \/ e.a = "EndReq" /\ EndReq(e.p)
        \/ e.a = "IdleCheck" /\ IdleCheck(e.p) /\ nv = B(e.refused)
        \/ e.a = "Close" /\ Close(e.p)
        \/ e.a = "Park" /\ Park(e.p) /\ (dr'[e.p] = "check") = B(e.ok)
        \/ e.a = "Admit" /\ Admit(e.p) /\ (dr'[e.p] = "done") = B(e.ok)
  /\ i' = i + 1

TSpec == TInit /\ [][Logged]_tvars

TraceNotDone == i < Len(TraceLog)
=============================================================================
