------------------------- MODULE ExactCompareTrace -------------------------
(* Replays TLATRACE Decide events of an instrumented PR 8855 head build (PR 8855 head ae6d98d4d9; one event per call of
   qo_is_exact_compare_const (), inputs and answer logged by a wrapper around the unchanged
   function).  Load puts the logged inputs into the spec (they must be a legal input class);
   Decide must give the logged answer.
   witness-trace-*.cfg expect violation TraceNotDone (the whole run consumed);
   reject-*.cfg expect pass (a corrupted run stops before its end). *)
EXTENDS ExactCompare, Sequences, ExactCompareTraceData

CONSTANT TraceLog

VARIABLE idx

TInit ==
  /\ idx = 1
  /\ pc = "done" /\ expr = "date" /\ prec = 0 /\ vnode = "value" /\ vtype = "date"
  /\ hostok = FALSE /\ dom = "none" /\ res = FALSE

Load ==
  LET e == TraceLog[idx] IN
  /\ idx <= Len(TraceLog)
  /\ e.a = "Decide"
  /\ pc = "done"
  /\ Legal(e.expr, e.prec, e.vnode, e.vtype, e.hostok = 1, e.dom)
  /\ pc' = "init" /\ expr' = e.expr /\ prec' = e.prec /\ vnode' = e.vnode /\ vtype' = e.vtype
  /\ hostok' = (e.hostok = 1) /\ dom' = e.dom /\ res' = FALSE
  /\ UNCHANGED idx

LoggedDecide ==
  LET e == TraceLog[idx] IN
  /\ Decide
  /\ res' = (e.res = 1)
  /\ idx' = idx + 1

TNext == Load \/ LoggedDecide

TSpec == TInit /\ [][TNext]_<<vars, idx>>

TraceNotDone == idx <= Len(TraceLog)
=============================================================================
