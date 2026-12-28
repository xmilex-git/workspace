------------------------- MODULE PxDptrHashJoinTrace -------------------------
(* Trace validation of PxDptrHashJoin against runs of an instrumented optdebug build
   of b965baeaee (TLATRACE lines, see MAP.md "Trace validation").  traces/convert.py
   names the worker threads w1.. and the clones c1.. by first appearance and folds the
   WProbeErr the dptr logs right after its own HASHBUILD's WBuildErr into that step. *)
EXTENDS PxDptrHashJoin, PxDptrHashJoinTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "WStart"    /\ WStart(Ev.p) /\ wc'[Ev.p] = Ev.c
     \/ Ev.a = "WBuild"    /\ WBuild(Ev.p)
     \/ Ev.a = "WAttach"   /\ WAttach(Ev.p)
     \/ Ev.a = "WRelease"  /\ WRelease(Ev.p)
     \/ Ev.a = "WBuildErr" /\ WBuildErr(Ev.p) /\ bs'[wc[Ev.p]] = (IF Ev.bs = 1 THEN Ev.p ELSE "none")
     \/ Ev.a = "WProbeErr" /\ WProbeErr(Ev.p)
     \* cp: xasl_merge_hash_join_stats copied this clone's stats into the leader's
     \/ Ev.a = "WMerge"    /\ WMerge(Ev.p) /\ ((Ev.cp = 1) = (mB' # mB))
     \* hz: every hash build / probe stat of the clone is reset after its qexec_clear_xasl
     \/ Ev.a = "WRetire"   /\ wc[Ev.p] = Ev.c /\ WRetire(Ev.p)
                           /\ ((Ev.hz = 1) = (hb'[Ev.c] = 0 /\ hp'[Ev.c] = 0))
     \* hz: the same for the leader's tree after qexec_execute_query's final clear
     \/ Ev.a = "LClear"    /\ LNext /\ ((Ev.hz = 1) = (mB' = 0 /\ mP' = 0))
\* not logged: the checker verdict, the leader's join, the row hand-out and the probe loop
Hidden == /\ \/ LDecide \/ LJoin
             \/ \E w \in Workers : WTake(w) \/ WProbe(w) \/ WScanErr(w)
          /\ UNCHANGED i
TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
