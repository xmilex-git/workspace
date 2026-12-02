---------------------------- MODULE OncePerExec ----------------------------
(* PR 8623 (CBRD-28120), head 99cb66aa94 (r1 reviewed ab85c1240): a compiled generic step (expr_compile.c) that computes once per execution.
   - Decide (expr_compile_generic (), XASL generation or the server's compile): the step owns a slot (once) iff no
     try step around an operand, not WIDTH_BUCKET, the operator caches (fetch_opcode_caches (), no predicate), every
     operand is a cell, and every cell is fixed for the execution (expr_generic_operand_fixed (): a literal, a host
     variable, a value computed from those, or another once step's slot).
   - Enter (expr_prog_enter_execution ()): an execution with an identity (the query id) counts n_executions once;
     one without it enters again on every row.
   - Check: a '?' rule over a NULL left operand marks the right operand unfetched (step->skip) on that row.
   - Eval (expr_k_generic ()): read and clear step->skip; a once step whose once_exec equals n_executions returns at
     once; otherwise the body computes (it may fail: the statement stops with the body's error); a once step then
     copies the node's value into its slot (expr_slot_clone (), b02c917b5: a failed copy fails the step and keeps
     nothing) and only then sets once_exec.
   - Next row / next execution (expr_prog_reset () clears the slot values at the end of an execution).
   One program of one XASL clone; a parallel worker runs its own clone (px_scan task::clone_xasl), so no step is
   shared between threads. *)
EXTENDS Integers

\* apalache-type: Mutant Str
\* apalache-type: E Int
\* apalache-type: R Int
\* apalache-type: Oom Bool
\* apalache-type: Shapes Set({fixed: Bool, caches: Bool, tried: Bool, valid: Bool, nullLeft: Int})
\* apalache-type: shape {fixed: Bool, caches: Bool, tried: Bool, valid: Bool, nullLeft: Int}
\* apalache-type: once Bool
\* apalache-type: ex Int
\* apalache-type: row Int
\* apalache-type: n Int
\* apalache-type: onceExec Int
\* apalache-type: slot Int
\* apalache-type: mark Bool
\* apalache-type: computes Int
\* apalache-type: overCompute Bool
\* apalache-type: wrong Bool
\* apalache-type: failed Bool
\* apalache-type: hit Bool
\* apalache-type: stale Bool
\* apalache-type: copyFail Bool

\* Mutant: "none" (head) | "merge-base" (5f5a345cf: a generic step never computes once) | "row-once" (the fixed
\* check dropped) | "no-clear-on-hit" (the skip mark cleared only when the body computes) | "no-exec-check" (a once
\* step returns at once whenever it computed before, in any execution) | "clone-drops-error" (r1 head ab85c1240:
\* pr_clone_value () drops a failed copy, the slot keeps NULL and once_exec is set)
\* Shapes: fixed (every operand fixed for the execution), caches (the operator caches), tried (a try step around an
\* operand), valid (the execution has an identity), nullLeft (the execution, 1..E, whose host variable left operand
\* is NULL, 0 none)
CONSTANTS E,      \* executions of the program
  R,              \* rows each execution evaluates the step on
  Oom,            \* fault: the copy into the slot fails (out of memory)
  Shapes,
  Mutant

VARIABLES shape, once, ex, row, n, onceExec, slot, mark, computes, overCompute, wrong, failed, hit, stale, copyFail

vars == <<shape, once, ex, row, n, onceExec, slot, mark, computes, overCompute, wrong, failed, hit, stale, copyFail>>

\* the value the interpreter gives the node on a row: fixed operands give the execution's value, a row operand the
\* row's; a NULL left operand (the '?' rule) gives NULL
\* values: 0 NULL, -1 no value (an empty slot), e * 10 an execution's value, e * 10 + r a row's
\* @type: (Int, Int) => Int;
Truth(e, r) == IF shape.nullLeft = e THEN 0 ELSE IF shape.fixed THEN e * 10 ELSE e * 10 + r

\* the node the interpreter keeps for the rest of the execution (FETCH_ALL_CONST)
Qualifies == shape.fixed /\ shape.caches /\ ~shape.tried

Init ==
  /\ shape \in Shapes
  /\ once = (Mutant # "merge-base" /\ (Qualifies \/ (Mutant = "row-once" /\ shape.caches /\ ~shape.tried)))
  /\ ex = 1 /\ row = 1 /\ n = 1 /\ onceExec = 0 /\ slot = -1 /\ mark = FALSE /\ computes = 0
  /\ overCompute = FALSE /\ wrong = FALSE /\ failed = FALSE /\ hit = FALSE /\ stale = FALSE /\ copyFail = FALSE

\* one row: the '?' check, then the step (reached on this row or not: the step sits under the filter's guard)
Row ==
  /\ ex <= E /\ row <= R /\ ~failed
  \* the check over the NULL left operand marks the right one; it sits in the step's guarded region with the step
  /\ LET m0 == mark \/ (shape.nullLeft = ex)
     IN \E reached \in BOOLEAN, fails \in BOOLEAN, copyFails \in (IF Oom THEN BOOLEAN ELSE {FALSE}) :
       IF ~reached THEN
         UNCHANGED <<mark, onceExec, slot, computes, overCompute, wrong, failed, hit, stale, copyFail>>
       ELSE IF once /\ onceExec # 0 /\ (onceExec = n \/ Mutant = "no-exec-check") THEN
         \* returns at once: the consumer reads the slot
         /\ mark' = IF Mutant = "no-clear-on-hit" THEN m0 ELSE FALSE
         /\ wrong' = (wrong \/ slot # Truth(ex, row))
         /\ hit' = TRUE
         /\ UNCHANGED <<onceExec, slot, computes, overCompute, failed, stale, copyFail>>
       ELSE
         /\ mark' = FALSE
         \* the right operand read as NULL by a mark the left operand of this execution did not set
         /\ LET v == IF m0 /\ shape.nullLeft # ex THEN 0 ELSE Truth(ex, row)
            IN IF fails THEN
                 \* the body's error: the statement stops, nothing kept
                 /\ failed' = TRUE
                 /\ UNCHANGED <<onceExec, slot, computes, overCompute, wrong, hit, copyFail>>
               ELSE IF once /\ copyFails /\ Mutant # "clone-drops-error" THEN
                 \* expr_slot_clone () failed: the step fails and keeps nothing.  The statement stops with the error,
                 \* or -- under the page batch -- the chunk goes to the row path, the error is cleared
                 \* (expr_batch_run ()) and the step computes again on the row path (the next Row)
                 /\ failed' \in BOOLEAN
                 /\ copyFail' = TRUE
                 /\ UNCHANGED <<onceExec, slot, computes, overCompute, wrong, hit>>
               ELSE
                 /\ computes' = computes + 1
                 /\ overCompute' = (overCompute \/ (Qualifies /\ shape.valid /\ computes >= 1))
                 /\ IF once
                      THEN /\ slot' = (IF copyFails THEN 0 ELSE v)
                           /\ onceExec' = n
                           /\ wrong' = (wrong \/ (IF copyFails THEN 0 ELSE v) # Truth(ex, row))
                      ELSE /\ wrong' = (wrong \/ v # Truth(ex, row))
                           /\ UNCHANGED <<slot, onceExec>>
                 /\ UNCHANGED <<failed, hit, copyFail>>
         /\ stale' = (stale \/ (m0 /\ shape.nullLeft # ex))
  /\ row' = row + 1
  \* an execution without an identity enters again on the next row
  /\ n' = IF shape.valid THEN n ELSE n + 1
  /\ UNCHANGED <<shape, once, ex>>

\* the end of an execution (or its error): expr_prog_reset clears the slot; the next execution counts once more
NextExec ==
  /\ ex <= E /\ (row > R \/ failed)
  /\ ex' = ex + 1 /\ row' = 1 /\ n' = n + 1
  /\ slot' = -1 /\ computes' = 0 /\ failed' = FALSE
  /\ UNCHANGED <<shape, once, onceExec, mark, overCompute, wrong, hit, stale, copyFail>>

Done == ex > E /\ UNCHANGED vars

Next == Row \/ NextExec \/ Done
Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
AllShapes == [fixed : BOOLEAN, caches : BOOLEAN, tried : BOOLEAN, valid : BOOLEAN, nullLeft : 0..2]
ScaleShapes == [fixed : BOOLEAN, caches : BOOLEAN, tried : BOOLEAN, valid : BOOLEAN, nullLeft : 0..3]

TypeOK ==
  /\ shape \in Shapes /\ once \in BOOLEAN /\ ex \in 1..(E + 1) /\ row \in 1..(R + 1) /\ n \in Nat
  /\ slot \in -1..((E + 1) * 10 + R) /\ onceExec \in Nat /\ mark \in BOOLEAN /\ computes \in 0..R
  /\ overCompute \in BOOLEAN /\ wrong \in BOOLEAN /\ failed \in BOOLEAN /\ hit \in BOOLEAN /\ stale \in BOOLEAN
  /\ copyFail \in BOOLEAN

\* C1 (PR Remarks "스펙 변화: 결과·오류는 그대로"): every row reads the value the interpreter gives it
SameAnswer == ~wrong
\* C2 (JIRA Expected Result, PR Purpose; a cost claim, cubrid-tla P83): a once step of an execution with an identity
\* computes its body at most once per execution
OncePerExecution == ~overCompute
\* C3 (PR Implementation, CONCAT's '?' rule): no row reads its right operand as unfetched by a mark another execution
\* or row left
NoStaleSkip == ~stale

NotHit == ~hit
\* the copy failure is reachable on the head: the statement fails with the error
NotCopyFail == ~copyFail
NotOnce == ~once

IndInv ==
  /\ TypeOK
  /\ SameAnswer
  /\ OncePerExecution
  /\ NoStaleSkip
  /\ (once => (shape.caches /\ ~shape.tried /\ shape.fixed))
  /\ (onceExec # 0 => once)
  /\ (slot # -1 => (once /\ ex <= E /\ slot = Truth(ex, 1) /\ (shape.valid => onceExec = n)))
  /\ (computes >= 1 /\ once /\ shape.valid => slot # -1)
  /\ (~shape.valid => onceExec < n)
  /\ (mark => FALSE)
  /\ (onceExec <= n)
  /\ n >= ex
  /\ computes <= row - 1
  /\ (shape.valid => n = ex)
  /\ (shape.valid /\ onceExec = n => (once /\ computes >= 1 /\ slot # -1))
  /\ once = (Mutant # "merge-base" /\ (Qualifies \/ (Mutant = "row-once" /\ shape.caches /\ ~shape.tried)))
  /\ (once /\ shape.valid /\ computes >= 1 => onceExec = n)
  /\ (shape.valid /\ once => computes <= 1)

CInit == E = 2 /\ R = 2 /\ Oom = TRUE /\ Mutant = "none"
         /\ Shapes = {[fixed |-> TRUE, caches |-> TRUE, tried |-> FALSE, valid |-> TRUE, nullLeft |-> 1],
                      [fixed |-> FALSE, caches |-> TRUE, tried |-> FALSE, valid |-> FALSE, nullLeft |-> 0]}
=============================================================================
