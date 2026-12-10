------------------------- MODULE ExecLifetimeTrace -------------------------
(* Trace validation of ExecLifetime (Variant "A_top") against runs of the instrumented optdebug build of
   a79ddee9dc: QA's statement of CBRD-28247 (comment 4780944) executed twice in one session, the second
   execution ended by an injected error before the root's run_jobs () (CUBRID_TLA_ERR_EXEC=2).
   The tree maps T = XASL id 0, Z = XASL id 1 (derived table z), P = XASL id 5 (the body of CTE c), Y = XASL id 13
   (derived table y); the jobs inside Z and P (XASL ids 2, 3, 6, 8) are not logged.  Each logged event is the
   action it names with the logged values; Visit and Done are not logged (under A_top they move no executor). *)
EXTENDS ExecLifetime, ExecLifetimeTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Build" /\ Build /\ k = Ev.k
        /\ px'["T"] = Ev.x0 /\ px'["Z"] = Ev.x1 /\ px'["P"] = Ev.x5
        /\ (sawOld' = sawOld \/ Ev.stale > 0) /\ (Ev.stale > 0) = (\E n \in Nodes : px[n] # NoId)
     \/ Ev.a = "ZStart" /\ \E w \in Workers : ZStart(w)
     \/ Ev.a = "ZCte" /\ \E w \in Workers : ZCte(w)
     \/ Ev.a = "ZEnd" /\ \E w \in Workers : ZEnd(w)
     \/ Ev.a = "YStart" /\ \E w \in Workers : YStart(w)
     \/ Ev.a = "YEnd" /\ \E w \in Workers : YEnd(w)
     \/ Ev.a = "RunEnd" /\ RunEnd
     \/ Ev.a = "ErrEnd" /\ ErrEnd
     \/ Ev.a = "EndTop" /\ EndTop /\ root = Ev.e
     \/ Ev.a = "Stop" /\ Stop /\ target = Ev.e
     \/ Ev.a = "FreeRoot" /\ FreeRoot /\ target = Ev.e
     \/ Ev.a = "Sweep" /\ Sweep /\ Cardinality(Left) = Ev.n
Hidden == (Visit("T") \/ Visit("D") \/ Visit("Z") \/ Visit("P") \/ Done) /\ UNCHANGED i
TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
