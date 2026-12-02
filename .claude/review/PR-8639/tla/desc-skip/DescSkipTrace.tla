--------------------------- MODULE DescSkipTrace ---------------------------
(* Trace validation: is a run of the instrumented head build (81fa96bf1 + TLATRACE, MAP.md "Trace validation") a
   behavior of DescSkip's rules?  CS mode.  Client (csql, the planner): Desc (qo_top_plan_new accepted a skip against
   the index: use_iscan_descending on the scan plan), Sort (qo_sort_new: the sort type, the subplan's flag, the sort's
   flag), Final (qo_planner_search: the top plan's flag, multi-range opt), SetDesc (qo_set_use_desc on an index scan:
   its groupby_skip / orderby_skip marks and use_descending after it).  Server: Back (a parallel GROUP BY skip worker
   saw a key go back and closed a run), Merge (the leader merges st->run_cnt runs). *)
EXTENDS DescSkip, DescSkipTraceData, Sequences

CONSTANTS TraceLog, Workers
VARIABLES i, lastFinal
TVars == <<vars, i, lastFinal>>

Ev == TraceLog[i + 1]

TInit == Init /\ i = 0 /\ lastFinal = "none"

TDesc == Ev.a = "Desc" /\ UNCHANGED lastFinal
\* Wrap (head): a sort carries its subplan's direction
TSort == Ev.a = "Sort" /\ Ev.out = Ev.sub /\ UNCHANGED lastFinal
TFinal == Ev.a = "Final" /\ lastFinal' = (IF Ev.top = 1 /\ Ev.mro = 0 THEN "apply" ELSE "none")
\* Final: qo_set_use_desc runs only after a top plan that asked for it, and marks every skipping index scan backward
TSetDesc == Ev.a = "SetDesc" /\ lastFinal = "apply" /\ ((Ev.gby = 1 \/ Ev.oby = 1) => Ev.out = 1) /\ UNCHANGED lastFinal
\* Run: no worker closes a run because a key went back (C3); a merge has a run per worker at most
TMerge == Ev.a = "Merge" /\ Ev.runs <= Workers /\ UNCHANGED lastFinal

TNext == i < Len(TraceLog) /\ (TDesc \/ TSort \/ TFinal \/ TSetDesc \/ TMerge) /\ i' = i + 1 /\ UNCHANGED vars
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
