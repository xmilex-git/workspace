---------------------------- MODULE SubqueryDegreeTrace ----------------------------
(* Trace validation: is every decision the instrumented build logged a behavior of
   SubqueryDegree? An event is one decision: a Degree event is compute_parallel_degree () for
   SCAN, HASH_JOIN, MERGE_JOIN or SORT, a SubqueryExec event is the SUBQUERY degree and the
   reservation in qexec_execute_mainblock_internal (). The trace spec takes each event as one
   behavior of the spec (Init with in = the logged inputs, then Decide) and checks the logged
   degree and executed_parallelism against the model's. Inputs come from the event's own
   fields (cubrid-tla P51). The events do not log the hints of blocks under the top-most one (sub = -1):
   C10 is checked at runtime by the scope smoke, not by these traces (MAP.md). *)
EXTENDS SubqueryDegree, SubqueryDegreeTraceData, Sequences

CONSTANT TraceLog
VARIABLE k
TVars == <<vars, k>>

Ev == TraceLog[k + 1]

EvInput == [type |-> Ev.type, pages |-> Ev.pages, hint |-> Ev.hint, par |-> Ev.par, cores |-> Ev.cores,
            thr |-> Ev.thr, sub |-> -1, sysop |-> Ev.sysop = 1, elig |-> Ev.a = "SubqueryExec",
            resOk |-> Ev.a = "SubqueryExec" /\ Ev.resok = 1]

TInit ==
  /\ in = [type |-> "SCAN", pages |-> 0, hint |-> -1, par |-> 0, cores |-> 0, thr |-> 2, sub |-> -1,
           sysop |-> FALSE, elig |-> FALSE, resOk |-> FALSE]
  /\ deg = 0
  /\ execd = 0
  /\ done = FALSE
  /\ k = 0

Logged ==
  /\ k < Len(TraceLog)
  /\ LET i == EvInput IN
     LET d == Degree(i) IN
       /\ InputOK(i)
       /\ d = Ev.deg
       /\ (Ev.a = "SubqueryExec" => Exec(i, d) = Ev.execd)
       /\ in' = i
       /\ deg' = d
       /\ execd' = Exec(i, d)
  /\ done' = TRUE
  /\ k' = k + 1

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == k < Len(TraceLog)
=============================================================================
