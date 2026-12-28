---------------------- MODULE BatchFilterDecisionTrace ----------------------
(* Trace validation of BatchFilterDecision: the plan decisions recorded by an optdebug
   build of PR #8868 head c18bdd3fd7 with additive TLATRACE lines at every return of
   scan_batch_open_internal that leaves or declines a plan (PlanOpen: a kept plan or a
   kept decline taken back, or a build; whether it declined; whether the scan reads a
   copy; whether the precomputed subquery became a leaf, counted in
   expr_scan_pred_node_raw_info).  Each run's inputs are the query's own: the kid
   term's kind and the subquery's value per open (TKind, TVal).  The load of the
   constants and the chunk's run are not logged. *)
EXTENDS BatchFilterDecision, BatchFilterDecisionTraceData, Sequences

CONSTANTS TraceLog, TKind, TVal1, TVal2
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0 /\ kind = TKind /\ val[1] = TVal1 /\ val[2] = TVal2
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ Ev.a = "PlanOpen"
  /\ mode[o] = (IF Ev.copy = 1 THEN "copy" ELSE "held")
  /\ (KeepMatches <=> Ev.keep = 1)
  /\ Open
  /\ (pDecl' <=> Ev.decl = 1)
  /\ (Ev.pleaf >= 0 => (pLeaf' <=> Ev.pleaf = 1))

Hidden ==
  /\ (Load \/ Run)
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
