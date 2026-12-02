-------------------------- MODULE OncePerExecTrace --------------------------
(* Trace validation: is a run of the instrumented head build (99cb66aa94 + TLATRACE, MAP.md "Trace validation") a
   behavior of OncePerExec's rules?  Compile events: Decide (expr_compile_generic's inputs: try step, WIDTH_BUCKET,
   the operator caches, every operand a cell, every cell fixed) and Owned (the step got a slot).  Run events, each with
   the program (pg) and the step (id): Exec (expr_prog_enter_execution: n_executions), Once (a slot step computed and
   kept its value), Hit (a slot step returned at once), Row (a step without a slot computed), Fail (copy = 1: the copy into the slot failed).  The rules are
   Decide in OncePerExec (once iff Qualifies), the Eval branches, and C2 (one Once per step and execution). *)
EXTENDS OncePerExec, OncePerExecTraceData, Sequences

CONSTANTS TraceLog
VARIABLES i, curEx, onceEx, onceSteps, rowSteps, pend
TVars == <<vars, i, curEx, onceEx, onceSteps, rowSteps, pend>>

Has(k, f) == f \in DOMAIN TraceLog[k]
Pgs == {TraceLog[k].pg : k \in {j \in DOMAIN TraceLog : Has(j, "pg")}}
Ids == {TraceLog[k].id : k \in {j \in DOMAIN TraceLog : Has(j, "id")}}
Ev == TraceLog[i + 1]

TInit == Init /\ i = 0 /\ curEx = [p \in Pgs |-> 0] /\ onceEx = [s \in Ids |-> 0] /\ onceSteps = {} /\ rowSteps = {}
         /\ pend = FALSE

Qual(e) == e.tried = 0 /\ e.wb = 0 /\ e.caches = 1 /\ e.cells = 1 /\ e.fixed = 1

TDecide == Ev.a = "Decide" /\ ~pend /\ pend' = Qual(Ev) /\ UNCHANGED <<curEx, onceEx, onceSteps, rowSteps>>
TOwned == Ev.a = "Owned" /\ pend /\ pend' = FALSE /\ UNCHANGED <<curEx, onceEx, onceSteps, rowSteps>>
\* an execution with an identity counts n_executions once
TExec == Ev.a = "Exec" /\ ~pend /\ Ev.ex = curEx[Ev.pg] + 1 /\ curEx' = [curEx EXCEPT ![Ev.pg] = Ev.ex]
         /\ UNCHANGED <<onceEx, onceSteps, rowSteps, pend>>
\* C2: a slot step computes at most once per execution
TOnce == Ev.a = "Once" /\ ~pend /\ Ev.ex = curEx[Ev.pg] /\ onceEx[Ev.id] # Ev.ex /\ Ev.id \notin rowSteps
         /\ onceEx' = [onceEx EXCEPT ![Ev.id] = Ev.ex] /\ onceSteps' = onceSteps \cup {Ev.id}
         /\ UNCHANGED <<curEx, rowSteps, pend>>
\* a slot step returns at once only in the execution that computed it
THit == Ev.a = "Hit" /\ ~pend /\ Ev.ex = curEx[Ev.pg] /\ onceEx[Ev.id] = Ev.ex
        /\ UNCHANGED <<curEx, onceEx, onceSteps, rowSteps, pend>>
\* a step without a slot computes on every row it is reached on
TRow == Ev.a = "Row" /\ ~pend /\ Ev.ex = curEx[Ev.pg] /\ Ev.id \notin onceSteps /\ rowSteps' = rowSteps \cup {Ev.id}
        /\ UNCHANGED <<curEx, onceEx, onceSteps, pend>>
\* a failed copy into a slot (copy = 1, expr_slot_clone ()) is a slot step's that has not computed in this execution;
\* it keeps nothing, so no Hit of that execution can follow (THit)
TFail == Ev.a = "Fail" /\ ~pend /\ Ev.ex = curEx[Ev.pg]
         /\ (Has(i + 1, "copy") /\ Ev.copy = 1 => (Ev.id \notin rowSteps /\ onceEx[Ev.id] # Ev.ex))
         /\ UNCHANGED <<curEx, onceEx, onceSteps, rowSteps, pend>>

TNext == i < Len(TraceLog) /\ (TDecide \/ TOwned \/ TExec \/ TOnce \/ THit \/ TRow \/ TFail) /\ i' = i + 1
         /\ UNCHANGED vars
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
