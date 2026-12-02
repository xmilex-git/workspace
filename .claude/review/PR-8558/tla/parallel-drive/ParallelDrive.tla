--------------------------- MODULE ParallelDrive ---------------------------
(* PR 8558 (CBRD-28121), head 92c4c2dce: the parallel discount of a nested-loop join's cost and its plan dump label
   (query_planner.c).
   - qo_plan_drives_parallel (outer): a heap scan drives a parallel chain iff qo_scan_runs_parallel () (a sequential
     scan of a table with at least parallel_scan_page_threshold pages, no NO_PARALLEL_SCAN, not serial) and, on the
     head, its estimated rows reach QO_PARALLEL_DRIVE_MIN_ROWS (256); a nested loop by its own parallel_driven; a
     materialized outer (hash join, merge join, sort) by its list size.
   - qo_nljoin_cost (): parallel_driven = divisor > 1 and the outer drives parallel; then the inner work is divided.
     Head: the outer heap scan's own cost is divided whenever divisor > 1 and it runs parallel; merge-base 5755e1c95:
     only when the chain is parallel_driven.
   - qo_plan_child_parallel_mark (): how the dump labels the NL's outer: inside a parallel block (the NL printed
     "parallel"), a "parallel sscan" (head: a parallel-read driving scan of a serial NL), or nothing.
   One step decides one NL plan of one statement; the planner compares the costs of every candidate. *)
EXTENDS Naturals

\* apalache-type: Mutant Str
\* apalache-type: Degrees Set(Int)
\* apalache-type: Shapes Set({outer: Str, pages: Bool, many: Bool, degree: Int, lim: Bool, odrv: Bool, list: Bool})
\* apalache-type: shape {outer: Str, pages: Bool, many: Bool, degree: Int, lim: Bool, odrv: Bool, list: Bool}
\* apalache-type: phase Str
\* apalache-type: drv Bool
\* apalache-type: innerDiv Bool
\* apalache-type: outerDiv Bool
\* apalache-type: mark Str

\* Mutant: "none" (head) | "merge-base" (5755e1c95) | "no-row-gate" (the threshold dropped) | "outer-only-when-driven"
\* (the outer's own discount tied to parallel_driven again) | "no-scan-mark" (92c4c2dce reverted: no parallel sscan
\* label on a serial NL's outer)
\* Shapes: outer "heap" | "index" | "nl" | "list"; pages: at least the threshold; many: rows >= 256; degree: the
\* parallelism (PARALLEL hint or the parameter); lim: a LIMIT the planner applies to the cardinality; odrv: an outer
\* NL's parallel_driven; list: a materialized outer's list size
CONSTANTS Shapes, \* the NL plans
  Degrees,        \* the parallelism degrees the shapes take
  Mutant

VARIABLES shape, phase, drv, innerDiv, outerDiv, mark

vars == <<shape, phase, drv, innerDiv, outerDiv, mark>>

\* qo_parallel_cost_divisor () > 1: MIN (QO_PARALLEL_COST_DIVISOR, degree / 2) > 1 and no LIMIT the planner applies
\* @type: ({outer: Str, pages: Bool, many: Bool, degree: Int, lim: Bool, odrv: Bool, list: Bool}) => Bool;
Div(sh) == sh.degree > 2 /\ ~sh.lim

\* qo_scan_runs_parallel
\* @type: ({outer: Str, pages: Bool, many: Bool, degree: Int, lim: Bool, odrv: Bool, list: Bool}) => Bool;
RunsPar(sh) == sh.outer = "heap" /\ sh.pages
\* qo_plan_drives_parallel
\* @type: ({outer: Str, pages: Bool, many: Bool, degree: Int, lim: Bool, odrv: Bool, list: Bool}) => Bool;
DrivesPar(sh) ==
  IF sh.outer = "heap" THEN RunsPar(sh) /\ (sh.many \/ Mutant \in {"merge-base", "no-row-gate"})
  ELSE IF sh.outer = "nl" THEN sh.odrv
  ELSE IF sh.outer = "list" THEN sh.list
  ELSE FALSE

Init == shape \in Shapes /\ phase = "start" /\ drv = FALSE /\ innerDiv = FALSE /\ outerDiv = FALSE /\ mark = "none"

\* qo_nljoin_cost, then the dump's qo_plan_child_parallel_mark (parent, outer)
Cost ==
  /\ phase = "start"
  /\ LET d == Div(shape) /\ DrivesPar(shape)
         od == IF Mutant \in {"merge-base", "outer-only-when-driven"} THEN d /\ shape.outer = "heap"
               ELSE Div(shape) /\ RunsPar(shape)
     IN /\ drv' = d
        /\ innerDiv' = d
        /\ outerDiv' = od
        /\ mark' = IF d /\ shape.outer \in {"heap", "nl"} THEN "block"
                   ELSE IF Mutant \notin {"merge-base", "no-scan-mark"} /\ shape.outer = "heap" /\ Div(shape) /\ RunsPar(shape)
                        THEN "scan"
                   ELSE "none"
  /\ phase' = "done"
  /\ UNCHANGED shape

Next == Cost \/ (phase = "done" /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
AllShapes == [outer : {"heap", "index", "nl", "list"}, pages : BOOLEAN, many : BOOLEAN, degree : Degrees,
              lim : BOOLEAN, odrv : BOOLEAN, list : BOOLEAN]

TypeOK == shape \in Shapes /\ phase \in {"start", "done"} /\ drv \in BOOLEAN /\ innerDiv \in BOOLEAN
          /\ outerDiv \in BOOLEAN /\ mark \in {"none", "scan", "block"}

\* C1 (JIRA, PR Purpose): a heap scan estimated to return fewer than 256 rows does not make the chain parallel, and
\* the inner work above it is not divided
FewRowsSerial == phase = "done" /\ shape.outer = "heap" /\ ~shape.many => (~drv /\ ~innerDiv)
\* C2 (PR Implementation 2): a driving heap scan the executor reads in parallel has its own cost divided, whether or
\* not the chain is parallel
OuterScanDivided == phase = "done" /\ Div(shape) /\ RunsPar(shape) => outerDiv
\* C3 (PR Remarks: "driving 결과가 많은 병렬 NL ... 동일"): every other NL decides as on the merge-base
\* (merge-base: parallel_driven = div /\ (heap: runs parallel; nl: its own; list: its size))
\* @type: ({outer: Str, pages: Bool, many: Bool, degree: Int, lim: Bool, odrv: Bool, list: Bool}) => Bool;
BaseDrv(sh) == Div(sh) /\ (IF sh.outer = "heap" THEN RunsPar(sh) ELSE IF sh.outer = "nl" THEN sh.odrv
                          ELSE IF sh.outer = "list" THEN sh.list ELSE FALSE)
SameElsewhere == phase = "done" /\ ~(shape.outer = "heap" /\ ~shape.many) => drv = BaseDrv(shape)
\* C4 (PR Implementation 3, review 4625092121): the dump shows every discount the cost takes: a divided inner is a
\* "parallel" NL, a divided outer scan is labeled parallel (inside the block or as parallel sscan), and a label
\* means a discount
DumpMatchesCost ==
  phase = "done" =>
    /\ (innerDiv <=> drv)
    /\ (shape.outer = "heap" => (outerDiv <=> mark \in {"block", "scan"}))

IndInv ==
  /\ TypeOK
  /\ FewRowsSerial
  /\ OuterScanDivided
  /\ SameElsewhere
  /\ DumpMatchesCost
  /\ (phase = "start" => (~drv /\ ~innerDiv /\ ~outerDiv /\ mark = "none"))

NotSerialMarked == ~(phase = "done" /\ mark = "scan")
NotBlock == ~(phase = "done" /\ mark = "block")

\* one shape: the trace spec checks the logged rules
\* @type: Set({outer: Str, pages: Bool, many: Bool, degree: Int, lim: Bool, odrv: Bool, list: Bool});
TShapes == {[outer |-> "heap", pages |-> TRUE, many |-> FALSE, degree |-> 4, lim |-> FALSE, odrv |-> FALSE, list |-> FALSE]}

CInit == Shapes = {[outer |-> "heap", pages |-> TRUE, many |-> FALSE, degree |-> 4, lim |-> FALSE, odrv |-> FALSE, list |-> FALSE],
                   [outer |-> "nl", pages |-> FALSE, many |-> TRUE, degree |-> 2, lim |-> FALSE, odrv |-> TRUE, list |-> FALSE]}
         /\ Degrees = {2, 4} /\ Mutant = "none"
=============================================================================
