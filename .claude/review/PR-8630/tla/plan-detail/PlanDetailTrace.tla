------------------------- MODULE PlanDetailTrace -------------------------
(* Trace validation: is a run of the instrumented head build (36546d0562 + TLATRACE, MAP.md "Trace validation") a
   behavior of PlanDetail's rules?  Events: Add (trace_handler::add_expr_compile_dump () on a worker thread w: its
   ;plan detail flag, whether it took a page, whether it kept its listing -- logged under m_stats_mutex at the
   decision, or at the flag's early return), Plan (qexec_set_xasl_trace_to_session () wrote the plan section: the
   statement's flag, whether a block went to the session), Stats (the statistics, which free the storage, start).
   The rules: WorkerEnd's keep decision, every worker of a statement runs with the statement's flag (C4), the plan
   section before the statistics (C1), no worker ends after the plan section of its statement. *)
EXTENDS PlanDetail, PlanDetailTraceData, Sequences

CONSTANTS TraceLog
VARIABLES i, keptAny, kPaged, sFlag, planned
TVars == <<vars, i, keptAny, kPaged, sFlag, planned>>

Ev == TraceLog[i + 1]

TInit == Init /\ i = 0 /\ keptAny = FALSE /\ kPaged = FALSE /\ sFlag = -1 /\ planned = FALSE

TAdd == Ev.a = "Add" /\ ~planned /\ (sFlag = -1 \/ sFlag = Ev.flag) /\ sFlag' = Ev.flag
        /\ (IF Ev.flag = 0
             THEN Ev.kept = 0 /\ UNCHANGED <<keptAny, kPaged>>
             ELSE LET keep == (~keptAny \/ (~kPaged /\ Ev.paged = 1))
                  IN /\ Ev.kept = (IF keep THEN 1 ELSE 0)
                     /\ IF keep THEN keptAny' = TRUE /\ kPaged' = (Ev.paged = 1) ELSE UNCHANGED <<keptAny, kPaged>>)
        /\ UNCHANGED planned
TPlan == Ev.a = "Plan" /\ ~planned /\ (sFlag = -1 \/ sFlag = Ev.detail) /\ (Ev.block = 1 => Ev.detail = 1)
         /\ planned' = TRUE /\ UNCHANGED <<keptAny, kPaged, sFlag>>
TStats == Ev.a = "Stats" /\ planned /\ planned' = FALSE /\ keptAny' = FALSE /\ kPaged' = FALSE /\ sFlag' = -1

TNext == i < Len(TraceLog) /\ (TAdd \/ TPlan \/ TStats) /\ i' = i + 1 /\ UNCHANGED vars
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
