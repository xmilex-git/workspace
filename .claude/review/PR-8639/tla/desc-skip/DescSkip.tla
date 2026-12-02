------------------------------ MODULE DescSkip ------------------------------
(* PR 8639 (CBRD-28211), head 81fa96bf1: the scan direction of a GROUP BY or ORDER BY skipped by an index
   (query_planner.c) and what a parallel GROUP BY skip makes of it (query_executor.c).
   - Skip: qo_top_plan_new () accepts the skip on the index scan plan.  It reads the index backward when the GROUP BY
     (qo_check_groupby_skip_descending ()) or ORDER BY (qo_check_orderby_skip_descending ()) runs against the
     index's first column: use_iscan_descending on the plan; the index entry's groupby_skip / orderby_skip mark it.
   - Wrap: a sort plan put over it (qo_sort_new ()): the ORDER BY or DISTINCT a GROUP BY skip does not cover
     (SORT_ORDERBY / SORT_DISTINCT), the final sort of an ORDER BY skip under a hash or merge join (need_final_sort),
     a SORT_LIMIT or SORT_TEMP over the plan.  Head: the sort carries its subplan's use_iscan_descending.
   - Final: qo_planner_search () reads use_iscan_descending of the top plan only, and qo_set_use_desc () marks the
     skipping index scans use_descending.
   - Run: the scan reads the index backward iff use_descending.  A parallel GROUP BY skip worker closes a run at
     every key that goes back in GROUP BY order (qexec_gby_skip_row ()), and the leader's merge fixes a page per run
     (qexec_gby_skip_merge_runs ()). *)
EXTENDS Naturals, FiniteSets

\* apalache-type: Mutant Str
\* apalache-type: Shapes Set({skip: Str, sdir: Str, idx: Str, wraps: Int, par: Bool})
\* apalache-type: shape {skip: Str, sdir: Str, idx: Str, wraps: Int, par: Bool}
\* apalache-type: phase Str
\* apalache-type: planDesc Bool
\* apalache-type: skipMark Bool
\* apalache-type: asked Bool
\* apalache-type: wrapsLeft Int
\* apalache-type: nfs Bool
\* apalache-type: useDesc Bool
\* apalache-type: perGroupRuns Bool
\* apalache-type: readOk Bool
\* apalache-type: wrapped Bool

\* Mutant: "none" (head) | "merge-base" (9ca709eef: a sort does not carry the direction; only the need_final_sort
\* ORDER BY sort restored it) | "always-desc" (a sort turns the direction on) | "no-final" (qo_set_use_desc not run)
CONSTANTS Shapes, \* the statements
  Mutant

\* shape: skip "gby" | "oby"; sdir the GROUP BY / ORDER BY first column's direction; idx the index's; wraps the sorts
\* above the skip plan; par a parallel scan
VARIABLES shape,  \* the statement
  phase,          \* "skip" | "wrap" | "final" | "run" | "done"
  planDesc,       \* use_iscan_descending of the plan on top
  skipMark,       \* the index entry's groupby_skip / orderby_skip
  asked,          \* ghost: the skip asked for the backward scan
  wrapsLeft,      \* sorts still to put on top
  nfs,            \* ghost: the first sort is the need_final_sort ORDER BY sort (merge-base restored only that one)
  useDesc,        \* use_descending of the index scan at execution
  perGroupRuns,   \* a parallel worker closed a run at every group (CBRD-28211)
  readOk,         \* the skip read its keys in the order it skips
  wrapped         \* ghost: a sort was put over a backward skip plan (witness)

vars == <<shape, phase, planDesc, skipMark, asked, wrapsLeft, nfs, useDesc, perGroupRuns, readOk, wrapped>>

Init ==
  /\ shape \in Shapes
  /\ phase = "skip" /\ planDesc = FALSE /\ skipMark = FALSE /\ asked = FALSE /\ wrapsLeft = 0 /\ nfs = FALSE
  /\ useDesc = FALSE /\ perGroupRuns = FALSE /\ readOk = TRUE /\ wrapped = FALSE

\* qo_top_plan_new on the index scan plan: a skip in the index's order or against it
Skip ==
  /\ phase = "skip"
  /\ asked' = (shape.sdir # shape.idx)
  /\ planDesc' = (shape.sdir # shape.idx)
  /\ skipMark' = TRUE
  /\ wrapsLeft' = shape.wraps
  \* an ORDER BY skip's first sort may be its need_final_sort sort
  /\ nfs' \in (IF shape.skip = "oby" /\ shape.wraps > 0 THEN BOOLEAN ELSE {FALSE})
  /\ phase' = "wrap"
  /\ UNCHANGED <<shape, useDesc, perGroupRuns, readOk, wrapped>>

\* qo_sort_new over the plan on top
Wrap ==
  /\ phase = "wrap" /\ wrapsLeft > 0
  /\ planDesc' = (IF Mutant = "merge-base" THEN (nfs /\ wrapsLeft = shape.wraps /\ planDesc)
                  ELSE IF Mutant = "always-desc" THEN TRUE
                  ELSE planDesc)
  /\ wrapped' = (wrapped \/ planDesc)
  /\ wrapsLeft' = wrapsLeft - 1
  /\ UNCHANGED <<shape, phase, skipMark, asked, nfs, useDesc, perGroupRuns, readOk>>

\* qo_planner_search: the top plan's flag -> qo_set_use_desc
Final ==
  /\ phase = "wrap" /\ wrapsLeft = 0
  /\ useDesc' = (Mutant # "no-final" /\ planDesc /\ skipMark)
  /\ phase' = "run"
  /\ UNCHANGED <<shape, planDesc, skipMark, asked, wrapsLeft, nfs, perGroupRuns, readOk, wrapped>>

\* the scan reads backward iff use_descending; the order it reads is the skip's iff the direction matches
Run ==
  /\ phase = "run"
  /\ LET backward == useDesc
         matches == (backward = (shape.sdir # shape.idx))
     IN /\ readOk' = matches
        /\ perGroupRuns' = (shape.skip = "gby" /\ shape.par /\ ~matches)
  /\ phase' = "done"
  /\ UNCHANGED <<shape, planDesc, skipMark, asked, wrapsLeft, nfs, useDesc, wrapped>>

Next == Skip \/ Wrap \/ Final \/ Run \/ (phase = "done" /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
Dir == {"asc", "desc"}
AllShapes == [skip : {"gby", "oby"}, sdir : Dir, idx : Dir, wraps : 0..2, par : BOOLEAN]
ScaleShapes == [skip : {"gby", "oby"}, sdir : Dir, idx : Dir, wraps : 0..3, par : BOOLEAN]

TypeOK ==
  /\ shape \in Shapes /\ phase \in {"skip", "wrap", "run", "done"}
  /\ planDesc \in BOOLEAN /\ skipMark \in BOOLEAN /\ asked \in BOOLEAN /\ wrapsLeft \in 0..3 /\ nfs \in BOOLEAN
  /\ useDesc \in BOOLEAN /\ perGroupRuns \in BOOLEAN /\ readOk \in BOOLEAN /\ wrapped \in BOOLEAN

\* C1 (PR Purpose and Implementation): a skip that asked for the backward scan reads the index backward whatever
\* sorts are put on top (ORDER BY / DISTINCT over a GROUP BY skip, the final sort of an ORDER BY skip)
BackwardKept == phase = "done" /\ asked => useDesc
\* C2 (PR Implementation: "SORT_TEMP와 SORT_LIMIT는 ... 동작이 바뀌지 않습니다"): no sort turns the backward scan on for
\* a skip that reads in the index's order
NoBackwardUnasked == phase = "done" /\ ~asked => ~useDesc
\* C3 (JIRA Expected Result, no hang / -1123 / assert): a parallel GROUP BY skip never closes a run per group
NoPerGroupRuns == ~perGroupRuns
\* C4 (the skip's meaning): the skip reads its keys in the order it skips
ReadInOrder == phase = "done" => readOk

NotWrapped == ~wrapped

IndInv ==
  /\ TypeOK
  /\ BackwardKept
  /\ NoBackwardUnasked
  /\ NoPerGroupRuns
  /\ ReadInOrder
  /\ (phase \in {"wrap", "run", "done"} => (asked = (shape.sdir # shape.idx) /\ planDesc = asked /\ skipMark))
  /\ (phase \in {"run", "done"} => (wrapsLeft = 0 /\ useDesc = asked))
  /\ (phase = "skip" => (~useDesc /\ ~perGroupRuns /\ readOk))
  /\ (phase \in {"wrap", "run"} => (~perGroupRuns /\ readOk))
  /\ (phase = "wrap" => (~useDesc /\ wrapsLeft <= shape.wraps))

\* one shape: the trace spec checks the logged rules
\* @type: Set({skip: Str, sdir: Str, idx: Str, wraps: Int, par: Bool});
TShapes == {[skip |-> "gby", sdir |-> "desc", idx |-> "asc", wraps |-> 1, par |-> TRUE]}

CInit == Shapes = {[skip |-> "gby", sdir |-> "desc", idx |-> "asc", wraps |-> 2, par |-> TRUE],
                   [skip |-> "oby", sdir |-> "asc", idx |-> "asc", wraps |-> 1, par |-> FALSE]}
         /\ Mutant = "none"
=============================================================================
