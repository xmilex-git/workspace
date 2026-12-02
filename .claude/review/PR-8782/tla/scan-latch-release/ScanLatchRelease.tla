---- MODULE ScanLatchRelease ----
(* Models CUBRID PR #8782 (CBRD-28426, HEAD dd810a0e9a) scan page-latch release
   and uncorrelated scalar subquery precomputation protocol across five query paths:
     - serial_seq:    sequential heap scan with waiting op/SP (query_executor.c:25130)
     - bitmap_heap:   serial bitmap heap scan data filter (scan_manager.c:8384-8486)
     - px_idx_where:  parallel index scan + WHERE scalar subquery (xasl_generation.c:10043)
     - px_idx_outlist: parallel index scan + SELECT-list scalar subquery (xasl_generation.c:19063)
     - mvcc_reeval:   UPDATE MVCC reevaluation with SP (locator_sr.c:16590)
   CodeBitmapBug=TRUE and CodeOutlistBug=TRUE reflect exact PR #8782 HEAD dd810a0e9a;
   FALSE models the proposed fixes. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Workers, Modes, CodeBitmapBug, CodeOutlistBug, Mutant

\* apalache-type: Workers Set(Str)
\* apalache-type: Modes Set(Str)
\* apalache-type: CodeBitmapBug Bool
\* apalache-type: CodeOutlistBug Bool
\* apalache-type: Mutant Str

VARIABLES mode, lpc, wpc, upc, lHeld, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch

\* apalache-type: mode Str
\* apalache-type: lpc Str
\* apalache-type: wpc Str -> Str
\* apalache-type: upc Str
\* apalache-type: lHeld Str
\* apalache-type: wHeld Str -> Str
\* apalache-type: subqPrecomp Bool
\* apalache-type: subqRuns Int
\* apalache-type: evalBad Bool
\* apalache-type: nestedBad Bool
\* apalache-type: deadlatch Bool

vars == <<mode, lpc, wpc, upc, lHeld, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

AllModes == {"serial_seq", "bitmap_heap", "px_idx_where", "px_idx_outlist", "mvcc_reeval"}
PxModes == {"px_idx_where", "px_idx_outlist"}
LeaderPCs == {"init", "decided", "seq_filtered", "bm_cached", "bm_filtered", "reeval_copied", "px_open", "done"}
WorkerPCs == {"idle", "ready", "latched", "eval_done", "done"}
WriterPCs == {"idle", "want_write", "writing", "done"}

Init ==
  /\ mode \in Modes
  /\ lpc = "init"
  /\ wpc = [w \in Workers |-> "idle"]
  /\ upc = "idle"
  /\ lHeld = "none"
  /\ wHeld = [w \in Workers |-> "none"]
  /\ subqPrecomp = FALSE
  /\ subqRuns = 0
  /\ evalBad = FALSE
  /\ nestedBad = FALSE
  /\ deadlatch = FALSE

(* --- Serial sequential heap scan (query_executor.c:25130, scan_manager.c:6204) --- *)
LeaderDecideSeq ==
  /\ mode = "serial_seq"
  /\ lpc = "init"
  /\ (Mutant # "keep_fixed" \/ upc # "writing")
  /\ lHeld' = IF Mutant = "keep_fixed" THEN "heap" ELSE "none"
  /\ lpc' = "decided"
  /\ UNCHANGED <<mode, wpc, upc, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

LeaderSeqEval ==
  /\ mode = "serial_seq"
  /\ lpc = "decided"
  /\ evalBad' = (evalBad \/ lHeld # "none")
  /\ deadlatch' = (deadlatch \/ (lHeld # "none" /\ upc = "want_write"))
  /\ lpc' = "seq_filtered"
  /\ UNCHANGED <<mode, wpc, upc, lHeld, wHeld, subqPrecomp, subqRuns, nestedBad>>

LeaderSeqFinish ==
  /\ mode = "serial_seq"
  /\ lpc = "seq_filtered"
  /\ lHeld' = "none"
  /\ lpc' = "done"
  /\ UNCHANGED <<mode, wpc, upc, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

(* --- Serial bitmap heap scan (scan_manager.c:8384-8391, 8486) --- *)
LeaderBmSetCache ==
  /\ mode = "bitmap_heap"
  /\ lpc = "init"
  /\ (~CodeBitmapBug \/ upc # "writing")
  /\ lHeld' = IF CodeBitmapBug THEN "heap" ELSE "none"
  /\ lpc' = "bm_cached"
  /\ UNCHANGED <<mode, wpc, upc, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

LeaderBmEvalFilter ==
  /\ mode = "bitmap_heap"
  /\ lpc = "bm_cached"
  /\ evalBad' = (evalBad \/ lHeld # "none")
  /\ deadlatch' = (deadlatch \/ (lHeld # "none" /\ upc = "want_write"))
  /\ lpc' = "bm_filtered"
  /\ UNCHANGED <<mode, wpc, upc, lHeld, wHeld, subqPrecomp, subqRuns, nestedBad>>

LeaderBmUnfixAfter ==
  /\ mode = "bitmap_heap"
  /\ lpc = "bm_filtered"
  /\ lHeld' = "none"
  /\ lpc' = "done"
  /\ UNCHANGED <<mode, wpc, upc, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

(* --- UPDATE MVCC reevaluation (locator_sr.c:16590) --- *)
LeaderReevalCopy ==
  /\ mode = "mvcc_reeval"
  /\ lpc = "init"
  /\ (Mutant # "reeval_keep" \/ upc # "writing")
  /\ lHeld' = IF Mutant = "reeval_keep" THEN "heap" ELSE "none"
  /\ lpc' = "reeval_copied"
  /\ UNCHANGED <<mode, wpc, upc, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

LeaderReevalEval ==
  /\ mode = "mvcc_reeval"
  /\ lpc = "reeval_copied"
  /\ evalBad' = (evalBad \/ lHeld # "none")
  /\ deadlatch' = (deadlatch \/ (lHeld # "none" /\ upc = "want_write"))
  /\ lHeld' = "none"
  /\ lpc' = "done"
  /\ UNCHANGED <<mode, wpc, upc, wHeld, subqPrecomp, subqRuns, nestedBad>>

(* --- Parallel index scan + uncorrelated scalar subquery (xasl_generation.c:10043, 19063; query_executor.c:24983; px_scan_task.cpp:138) --- *)
LeaderPxPrecomp ==
  /\ mode \in PxModes
  /\ lpc = "init"
  /\ LET shouldPrecomp ==
       (mode = "px_idx_where" /\ Mutant # "skip_precomp")
       \/ (mode = "px_idx_outlist" /\ ~CodeOutlistBug)
     IN
     /\ subqPrecomp' = shouldPrecomp
     /\ subqRuns' = IF shouldPrecomp THEN subqRuns + 1 ELSE subqRuns
     /\ lpc' = "px_open"
  /\ UNCHANGED <<mode, wpc, upc, lHeld, wHeld, evalBad, nestedBad, deadlatch>>

WorkerInject(w) ==
  /\ mode \in PxModes
  /\ lpc = "px_open"
  /\ wpc[w] = "idle"
  /\ wpc' = [wpc EXCEPT ![w] = "ready"]
  /\ UNCHANGED <<mode, lpc, upc, lHeld, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

WorkerLatchLeaf(w) ==
  /\ mode \in PxModes
  /\ lpc = "px_open"
  /\ wpc[w] = "ready"
  /\ upc # "writing"
  /\ wHeld' = [wHeld EXCEPT ![w] = "leaf"]
  /\ wpc' = [wpc EXCEPT ![w] = "latched"]
  /\ UNCHANGED <<mode, lpc, upc, lHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

WorkerEvalUnderLeaf(w) ==
  /\ mode \in PxModes
  /\ lpc = "px_open"
  /\ wpc[w] = "latched"
  /\ LET runsSubq == (~subqPrecomp \/ Mutant = "rerun_subq")
     IN
     /\ subqRuns' = IF runsSubq THEN subqRuns + 1 ELSE subqRuns
     /\ nestedBad' = (nestedBad \/ (runsSubq /\ wHeld[w] # "none"))
     /\ deadlatch' = (deadlatch \/ (runsSubq /\ wHeld[w] # "none" /\ upc = "want_write"))
     /\ wpc' = [wpc EXCEPT ![w] = "eval_done"]
  /\ UNCHANGED <<mode, lpc, upc, lHeld, wHeld, subqPrecomp, evalBad>>

WorkerUnfixLeaf(w) ==
  /\ mode \in PxModes
  /\ lpc = "px_open"
  /\ wpc[w] = "eval_done"
  /\ wHeld' = [wHeld EXCEPT ![w] = "none"]
  /\ wpc' = [wpc EXCEPT ![w] = "done"]
  /\ UNCHANGED <<mode, lpc, upc, lHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

LeaderPxFinish ==
  /\ mode \in PxModes
  /\ lpc = "px_open"
  /\ \A w \in Workers : wpc[w] = "done"
  /\ lpc' = "done"
  /\ UNCHANGED <<mode, wpc, upc, lHeld, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

(* --- Concurrent writer (UPDATE / B-tree split acquiring WRITE latch) --- *)
WriterRequest ==
  /\ upc = "idle"
  /\ upc' = "want_write"
  /\ UNCHANGED <<mode, lpc, wpc, lHeld, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

WriterAcquire ==
  /\ upc = "want_write"
  /\ (Mutant = "writer_race" \/ (lHeld = "none" /\ \A w \in Workers : wHeld[w] = "none"))
  /\ upc' = "writing"
  /\ UNCHANGED <<mode, lpc, wpc, lHeld, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

WriterFinish ==
  /\ upc = "writing"
  /\ upc' = "done"
  /\ UNCHANGED <<mode, lpc, wpc, lHeld, wHeld, subqPrecomp, subqRuns, evalBad, nestedBad, deadlatch>>

DoneStutter ==
  /\ lpc = "done"
  /\ upc = "done"
  /\ UNCHANGED vars

Next ==
  \/ LeaderDecideSeq
  \/ LeaderSeqEval
  \/ LeaderSeqFinish
  \/ LeaderBmSetCache
  \/ LeaderBmEvalFilter
  \/ LeaderBmUnfixAfter
  \/ LeaderReevalCopy
  \/ LeaderReevalEval
  \/ LeaderPxPrecomp
  \/ (\E w \in Workers : WorkerInject(w))
  \/ (\E w \in Workers : WorkerLatchLeaf(w))
  \/ (\E w \in Workers : WorkerEvalUnderLeaf(w))
  \/ (\E w \in Workers : WorkerUnfixLeaf(w))
  \/ LeaderPxFinish
  \/ WriterRequest
  \/ WriterAcquire
  \/ WriterFinish
  \/ DoneStutter

Fairness ==
  /\ WF_vars(LeaderDecideSeq)
  /\ WF_vars(LeaderSeqEval)
  /\ WF_vars(LeaderSeqFinish)
  /\ WF_vars(LeaderBmSetCache)
  /\ WF_vars(LeaderBmEvalFilter)
  /\ WF_vars(LeaderBmUnfixAfter)
  /\ WF_vars(LeaderReevalCopy)
  /\ WF_vars(LeaderReevalEval)
  /\ WF_vars(LeaderPxPrecomp)
  /\ (\A w \in Workers :
        /\ WF_vars(WorkerInject(w))
        /\ WF_vars(WorkerLatchLeaf(w))
        /\ WF_vars(WorkerEvalUnderLeaf(w))
        /\ WF_vars(WorkerUnfixLeaf(w)))
  /\ WF_vars(LeaderPxFinish)
  /\ WF_vars(WriterRequest)
  /\ WF_vars(WriterAcquire)
  /\ WF_vars(WriterFinish)

Spec == Init /\ [][Next]_vars /\ Fairness

(* --- Safety claims (all named conjuncts of IndInv, cubrid-tla P64) --- *)
TypeOK ==
  /\ mode \in Modes
  /\ lpc \in LeaderPCs
  /\ wpc \in [Workers -> WorkerPCs]
  /\ upc \in WriterPCs
  /\ lHeld \in {"none", "heap"}
  /\ wHeld \in [Workers -> {"none", "leaf"}]
  /\ subqPrecomp \in BOOLEAN
  /\ subqRuns \in 0..(Cardinality(Workers) + 1)
  /\ evalBad \in BOOLEAN
  /\ nestedBad \in BOOLEAN
  /\ deadlatch \in BOOLEAN

\* C1: No heap/B-tree latch held while evaluating waiting op or SP (fetch.c:818)
NoLatchAtEval == ~evalBad

\* C2: No heap/B-tree latch held while executing nested subquery (fetch.c:1784)
NoLatchAtNested == ~nestedBad

\* C3: Uncorrelated scalar subquery runs at most once per outer query
SubqAtMostOnce == subqRuns <= 1

\* C4: No reverse-wait / dead-latch between waiting/nested scan eval and concurrent writer
NoReverseWait == ~deadlatch

\* C5: Writer WRITE latch and reader READ latches are mutually exclusive; terminal actors hold none
LatchConsistent ==
  /\ (upc = "writing" => (lHeld = "none" /\ \A w \in Workers : wHeld[w] = "none"))
  /\ (lpc \in {"init", "done"} => lHeld = "none")
  /\ (\A w \in Workers : (wpc[w] \in {"latched", "eval_done"}) <=> (wHeld[w] = "leaf"))

(* --- Inductive strengthening conjuncts (for Apalache IndInv) --- *)
ModeStateCompat ==
  /\ (mode = "serial_seq" => lpc \in {"init", "decided", "seq_filtered", "done"})
  /\ (mode = "bitmap_heap" => lpc \in {"init", "bm_cached", "bm_filtered", "done"})
  /\ (mode = "mvcc_reeval" => lpc \in {"init", "reeval_copied", "done"})
  /\ (mode \in PxModes => lpc \in {"init", "px_open", "done"})

LeaderNoHeapHeld == lHeld = "none"

PxPrecompInv ==
  /\ (lpc = "init" => (~subqPrecomp /\ subqRuns = 0 /\ \A w \in Workers : wpc[w] = "idle"))
  /\ (lpc = "px_open" => (subqPrecomp /\ subqRuns = 1))
  /\ (mode \notin PxModes => (~subqPrecomp /\ subqRuns = 0 /\ \A w \in Workers : wpc[w] = "idle"))
  /\ ((mode \in PxModes /\ lpc = "done") => (subqPrecomp /\ subqRuns = 1 /\ \A w \in Workers : wpc[w] = "done"))

IndInv ==
  /\ TypeOK
  /\ NoLatchAtEval
  /\ NoLatchAtNested
  /\ SubqAtMostOnce
  /\ NoReverseWait
  /\ LatchConsistent
  /\ ModeStateCompat
  /\ LeaderNoHeapHeld
  /\ PxPrecompInv

(* --- Liveness & Witnesses --- *)
EventuallyDone == <>(lpc = "done" /\ upc = "done")

WitnessNotDone == ~(lpc = "done" /\ upc = "done" /\ mode = "px_idx_outlist")
WitnessWriterNotDone == ~(upc = "done" /\ lpc = "done" /\ mode = "bitmap_heap")
====
