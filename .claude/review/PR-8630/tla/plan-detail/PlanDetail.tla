---------------------------- MODULE PlanDetail ----------------------------
(* PR 8630 (CBRD-28184), head 36546d0562: the trace's plan section of a statement with a parallel heap scan.
   - A statement runs with or without ;plan detail (thread_p->trace_plan_detail).  Its workers run on pool threads
     that inherit the flag (px_scan_task.cpp, px_task_manager.hpp) and drop it when the task ends.
   - A worker that ends (trace_handler::add_expr_compile_dump ()), only with the flag: under m_stats_mutex it keeps its
     listing when none is kept, or when the kept one is of a worker that took no page and it took one.
   - The leader (after every worker joined): qexec_set_xasl_trace_to_session () writes the plan section first
     (qdump_print_plan_detail_text (), reading the scan's accumulative_trace_storage) and hands it to the session
     (session_set_trace_plan_detail (), NULL included), then the statistics, which free the storage.
   One scan; S statements in a row on one session; W workers per statement. *)
EXTENDS Integers, FiniteSets

\* apalache-type: Mutant Str
\* apalache-type: S Int
\* apalache-type: W Int
\* apalache-type: st Int
\* apalache-type: detail Bool
\* apalache-type: phase Str
\* apalache-type: paged Int -> Bool
\* apalache-type: ended Set(Int)
\* apalache-type: kept Int
\* apalache-type: keptPaged Bool
\* apalache-type: freed Bool
\* apalache-type: uaf Bool
\* apalache-type: poolFlag Int -> Bool
\* apalache-type: sessBlock Int
\* apalache-type: sessOf Int
\* apalache-type: leak Bool

\* Mutant: "none" (head) | "merge-base" (de4bb116e5: the first worker to end keeps the slot) | "stats-first" (the
\* statistics before the plan section) | "keep-session" (the session's block set only when there is one) |
\* "flag-kept" (a pool thread keeps the flag after its task)
CONSTANTS S, W, Mutant

Workers == 1..W

VARIABLES st, detail, phase, paged, ended, kept, keptPaged, freed, uaf, poolFlag, sessBlock, sessOf, leak

vars == <<st, detail, phase, paged, ended, kept, keptPaged, freed, uaf, poolFlag, sessBlock, sessOf, leak>>

Init ==
  /\ st = 1 /\ detail \in BOOLEAN /\ phase = "run" /\ paged \in [Workers -> BOOLEAN] /\ ended = {}
  /\ kept = 0 /\ keptPaged = FALSE /\ freed = FALSE /\ uaf = FALSE
  /\ poolFlag = [w \in Workers |-> FALSE] /\ sessBlock = 0 /\ sessOf = 0 /\ leak = FALSE

\* a worker's task starts on a pool thread: the flag it runs with
FlagOf(w) == detail \/ (Mutant = "flag-kept" /\ poolFlag[w])

\* a worker ends: its listing kept under the mutex as add_expr_compile_dump () decides
WorkerEnd(w) ==
  /\ phase = "run" /\ w \notin ended
  /\ ended' = ended \cup {w}
  /\ IF FlagOf(w)
       THEN /\ leak' = (leak \/ ~detail)
            /\ IF kept = 0 \/ (Mutant # "merge-base" /\ ~keptPaged /\ paged[w])
                 THEN kept' = w /\ keptPaged' = paged[w]
                 ELSE UNCHANGED <<kept, keptPaged>>
       ELSE UNCHANGED <<kept, keptPaged, leak>>
  \* px_task_manager: the pool thread's flag set from the leader's and cleared when the task ends
  /\ poolFlag' = [poolFlag EXCEPT ![w] = IF Mutant = "flag-kept" THEN FlagOf(w) ELSE FALSE]
  /\ UNCHANGED <<st, detail, phase, paged, freed, uaf, sessBlock, sessOf>>

\* the leader after the join: the plan section, then the statistics (or the other way under "stats-first")
PlanSection ==
  /\ phase = "run" /\ ended = Workers
  /\ phase' = "planned"
  /\ uaf' = (uaf \/ (Mutant = "stats-first" /\ detail /\ kept # 0))
  /\ LET block == IF detail /\ ~(Mutant = "stats-first") THEN kept ELSE 0
     IN IF Mutant = "keep-session" /\ block = 0
          THEN UNCHANGED <<sessBlock, sessOf>>
          ELSE sessBlock' = block /\ sessOf' = st
  /\ UNCHANGED <<st, detail, paged, ended, kept, keptPaged, freed, poolFlag, leak>>

Stats ==
  /\ phase = "planned"
  /\ phase' = "done" /\ freed' = TRUE
  /\ UNCHANGED <<st, detail, paged, ended, kept, keptPaged, uaf, poolFlag, sessBlock, sessOf, leak>>

\* the next statement of the session: another ;plan detail setting, another set of workers' pages
NextStmt ==
  /\ phase = "done" /\ st < S
  /\ st' = st + 1 /\ detail' \in BOOLEAN /\ paged' \in [Workers -> BOOLEAN] /\ phase' = "run" /\ ended' = {}
  /\ kept' = 0 /\ keptPaged' = FALSE /\ freed' = FALSE
  /\ UNCHANGED <<uaf, poolFlag, sessBlock, sessOf, leak>>

Done == phase = "done" /\ st = S /\ UNCHANGED vars

Next == (\E w \in Workers : WorkerEnd(w)) \/ PlanSection \/ Stats \/ NextStmt \/ Done
Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
  /\ st \in 1..S /\ detail \in BOOLEAN /\ phase \in {"run", "planned", "done"} /\ paged \in [Workers -> BOOLEAN]
  /\ ended \in SUBSET Workers /\ kept \in 0..W /\ keptPaged \in BOOLEAN /\ freed \in BOOLEAN /\ uaf \in BOOLEAN
  /\ poolFlag \in [Workers -> BOOLEAN] /\ sessBlock \in 0..W /\ sessOf \in 0..S /\ leak \in BOOLEAN

\* C1 (PR Implementation, qexec_set_xasl_trace_to_session ()): the plan section reads the workers' listing before the
\* statistics free its storage
NoUseAfterFree == ~uaf
\* C2 (PR Remarks, self-review "페이지를 받지 않은 워커의 목록이 plan 블록을 차지하던 것"): when a worker took a page,
\* the kept listing is of a worker that took one
PagedListing == (phase # "run" /\ detail /\ \E w \in Workers : paged[w]) => keptPaged
\* C3 (PR Implementation, session): after a statement, the session's block is that statement's (NULL included)
SessionFresh == phase # "run" => sessOf = st
\* C4 (PR Implementation, px_task_manager.hpp): a statement without ;plan detail gets no worker listing
NoFlagLeak == ~leak

NotPagedOverUnpaged == ~(phase = "planned" /\ detail /\ keptPaged /\ \E w \in Workers : ~paged[w])

IndInv ==
  /\ TypeOK
  /\ NoUseAfterFree
  /\ PagedListing
  /\ SessionFresh
  /\ NoFlagLeak
  /\ (kept # 0 => (detail /\ kept \in ended /\ keptPaged = paged[kept]))
  /\ (phase = "run" /\ detail => (keptPaged \/ \A w \in ended : ~paged[w]))
  /\ (kept = 0 => \A w \in ended : ~detail)
  /\ (phase = "run" => ~freed)
  /\ (phase = "planned" => ~freed /\ ended = Workers)
  /\ (phase = "done" => freed /\ ended = Workers)
  /\ poolFlag = [w \in Workers |-> FALSE]
  /\ (phase # "run" => sessBlock = (IF detail THEN kept ELSE 0))

CInit == S = 2 /\ W = 3 /\ Mutant = "none"
=============================================================================
