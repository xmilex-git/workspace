--------------------------- MODULE NkSortTrace ---------------------------
(* Trace validation of PR 8906 (e423ca470cb6) against NkSort.
   Every event in TraceLog comes from TLATRACE lines emitted by the instrumented
   optdebug build /home/cubrid/optdebug/CUBRID-pr8906-instr.
   Logged events: InitSort, NkLimit, AcceptRec, CompareNk, RunSort, ReuseElimDup,
   EmitDirect, FlushRun, DoneSort.
   Hidden step: TriggerSort (the pointer increment index_area++ immediately before
   calling sort_run_sort (), which emits RunSort on exit). *)
EXTENDS NkSort, NkSortTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit ==
  /\ Init
  /\ i = 0

Ev == TraceLog[i + 1]

EvMode(m) ==
  IF m = "partial_bypass" THEN "partial" ELSE m

\* Match InitSort: choose hasInterp/interpIdx from whether the next event is NkLimit
NextIsNkLimit ==
  /\ i + 2 <= Len(TraceLog)
  /\ TraceLog[i + 2].a = "NkLimit"

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ /\ Ev.a = "InitSort"
        /\ InitSortStep(Ev.nk_key_cnt, Ev.nk_nkeys,
                        NextIsNkLimit,
                        IF NextIsNkLimit THEN TraceLog[i + 2].lim ELSE 0)
     \/ /\ Ev.a = "NkLimit"
        /\ NkLimitStep(Ev.lim)
        /\ nkNkeys' = Ev.nk_nkeys
     \/ /\ Ev.a = "AcceptRec"
        /\ AcceptRec
        /\ numrecs' = Ev.numrecs
        /\ NkSlots = Ev.nk_slots
        /\ (Ev.buf_ok = 1) <=> ~bufViolation'
     \/ /\ Ev.a = "CompareNk"
        /\ CompareNkStep(Ev.nkeys, EvMode(Ev.mode))
        /\ nkNkeys = Ev.nk_nkeys
        /\ nkKeyCnt = Ev.nk_key_cnt
     \/ /\ Ev.a = "RunSort"
        /\ option = Ev.opt
        /\ numrecs = Ev.n
        /\ RunSortStep(Ev.path, Ev.m)
        /\ (Ev.ents_ok = 1) <=> ~bufViolation'
     \/ /\ Ev.a = "ReuseElimDup"
        /\ ReuseElimDup
        /\ numrecs = Ev.numrecs
        /\ NkSlots = Ev.nk_slots
        /\ (Ev.buf_ok = 1) <=> ~bufViolation'
     \/ /\ Ev.a = "EmitDirect"
        /\ FlushOrEmit
        /\ phase' = "done"
        /\ numrecs = Ev.numrecs
        /\ flushedRuns' = Ev.runs
     \/ /\ Ev.a = "FlushRun"
        /\ FlushOrEmit
        /\ phase' = "fill"
        /\ numrecs = Ev.numrecs
        /\ flushedRuns' = Ev.runs
     \/ /\ Ev.a = "DoneSort"
        /\ ((Ev.err = 0 /\ phase = "done") \/ (Ev.err = 1 /\ phase = "err"))
        /\ flushedRuns = Ev.runs
        /\ UNCHANGED vars

Hidden == TriggerSort /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
