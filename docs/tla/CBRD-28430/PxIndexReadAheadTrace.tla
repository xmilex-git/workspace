------------------------ MODULE PxIndexReadAheadTrace ------------------------
(* CBRD-28430: SHOW TRACE readahead accounting for a parallel index scan.
   Models concurrent workers (px_scan_task.cpp / px_scan_index_leaf_slot_walker.cpp),
   per-pass handoff via trace_handler::add_trace / merge_stats / clear,
   cross-pass and per-partition storage via accumulative_trace_storage::add_stats /
   set_last_partition_stats (px_scan_trace_handler.cpp, query_executor.c),
   and text/JSON trace rendering (scan_manager.c, query_dump.c). *)
EXTENDS Integers

CONSTANTS NW, NP, MaxSteps, MaxHint, MaxResets, PartMode, WorkerLine, Mutant
\* NW: parallel workers (2 in main, 3 in scale)
\* NP: partitions (2 in main, 3 in scale)
\* MaxSteps: max read-ahead calls per worker per pass
\* MaxHint: max pages hinted in a single scan_index_read_ahead call
\* MaxResets: max scan_reset_scan_block resets per partition (0: single pass, >=1: multi-pass)
\* PartMode (open Q2): "none" (do not copy to partition_stats),
\*                     "last" (m_stats_last reset in add_stats, '=' in set_last_partition_stats),
\*                     "accum" (m_stats_last accumulated across resets, '+=' & clear in set_last_partition_stats)
\* WorkerLine (open Q1): "omit" (outer SCAN/PARTITION lines only, like fetch/ioread),
\*                       "range" (also print readahead: min..max on parallel workers line)
\* Mutant: "none" | "code" | "drop_worker_ret" | "drop_merge" | "no_merged_guard" |
\*         "no_wait_before_merge" | "no_clear_on_reset" | "count_bitmap" | "print_zero" |
\*         "no_part_stats" | "clobber_serial_part" | "worker_line_mismatch"

\* apalache-type: NW Int
\* apalache-type: NP Int
\* apalache-type: MaxSteps Int
\* apalache-type: MaxHint Int
\* apalache-type: MaxResets Int
\* apalache-type: PartMode Str
\* apalache-type: WorkerLine Str
\* apalache-type: Mutant Str
\* apalache-type: scanKind Str
\* apalache-type: onTrace Bool
\* apalache-type: partExecMode Int -> Str
\* apalache-type: curPart Int
\* apalache-type: resetsLeft Int
\* apalache-type: lpc Str
\* apalache-type: wpc Int -> Str
\* apalache-type: wStat Int -> Int
\* apalache-type: wHinted Int -> Int
\* apalache-type: wSteps Int -> Int
\* apalache-type: reported Int -> Bool
\* apalache-type: childVal Int -> Int
\* apalache-type: merged Bool
\* apalache-type: outerStat Int
\* apalache-type: partStat Int -> Int
\* apalache-type: tsAllocated Bool
\* apalache-type: tsAdded Bool
\* apalache-type: tsLast Int
\* apalache-type: tsHasWorker Int -> Bool
\* apalache-type: tsWorker Int -> Int
\* apalache-type: groundTruth Int
\* apalache-type: partTruth Int -> Int
\* apalache-type: passTruth Int
\* apalache-type: bitmapHinted Int
\* apalache-type: anyInitFail Bool
\* apalache-type: anyResetBothHinted Bool
\* apalache-type: passHintedPrior Bool
\* apalache-type: outerShown Bool
\* apalache-type: outerPrinted Int
\* apalache-type: partShown Int -> Bool
\* apalache-type: partPrinted Int -> Int
\* apalache-type: workerRangeShown Bool
\* apalache-type: workerMin Int
\* apalache-type: workerMax Int
\* apalache-type: mergeRaced Bool
\* apalache-type: mergeOverflow Bool

ASSUME NW \in {2, 3}
ASSUME NP \in {2, 3}
ASSUME MaxSteps >= 0 /\ MaxHint >= 1 /\ MaxResets >= 0

Workers == 1..NW
Parts == 1..NP

\* @type: (Int, Int) => Int;
Min2(a, b) == IF a <= b THEN a ELSE b

\* @type: (Int, Int) => Int;
Max2(a, b) == IF a >= b THEN a ELSE b

\* @type: (Int -> Int) => Int;
SumW(f) == IF NW = 2 THEN f[1] + f[2] ELSE f[1] + f[2] + f[3]

\* @type: (Int -> Int) => Int;
SumP(g) == IF NP = 2 THEN g[1] + g[2] ELSE g[1] + g[2] + g[3]

\* @type: (Int -> Bool, Int -> Int) => Int;
MinReported(has, f) ==
  LET v1 == f[1]
      v2 == f[2]
      v3 == IF NW = 3 THEN f[3] ELSE v1
      m12 == IF has[1] /\ has[2] THEN Min2(v1, v2)
             ELSE IF has[1] THEN v1
             ELSE v2
  IN IF NW = 2 THEN m12
     ELSE IF (has[1] \/ has[2]) /\ has[3] THEN Min2(m12, v3)
     ELSE IF has[1] \/ has[2] THEN m12
     ELSE v3

\* @type: (Int -> Bool, Int -> Int) => Int;
MaxReported(has, f) ==
  LET v1 == f[1]
      v2 == f[2]
      v3 == IF NW = 3 THEN f[3] ELSE v1
      m12 == IF has[1] /\ has[2] THEN Max2(v1, v2)
             ELSE IF has[1] THEN v1
             ELSE v2
  IN IF NW = 2 THEN m12
     ELSE IF (has[1] \/ has[2]) /\ has[3] THEN Max2(m12, v3)
     ELSE IF has[1] \/ has[2] THEN m12
     ELSE v3

VARIABLES scanKind, onTrace, partExecMode, curPart, resetsLeft, lpc,
          wpc, wStat, wHinted, wSteps, reported, childVal, merged,
          outerStat, partStat, tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker,
          groundTruth, partTruth, passTruth, bitmapHinted,
          anyInitFail, anyResetBothHinted, passHintedPrior,
          outerShown, outerPrinted, partShown, partPrinted,
          workerRangeShown, workerMin, workerMax, mergeRaced, mergeOverflow

vars == <<scanKind, onTrace, partExecMode, curPart, resetsLeft, lpc,
          wpc, wStat, wHinted, wSteps, reported, childVal, merged,
          outerStat, partStat, tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker,
          groundTruth, partTruth, passTruth, bitmapHinted,
          anyInitFail, anyResetBothHinted, passHintedPrior,
          outerShown, outerPrinted, partShown, partPrinted,
          workerRangeShown, workerMin, workerMax, mergeRaced, mergeOverflow>>

AllRetired == \A w \in Workers : wpc[w] = "retired"

MStatsSum ==
  LET cv == [w \in Workers |-> IF reported[w] THEN childVal[w] ELSE 0]
  IN SumW(cv)

UnfinalizedSum ==
  LET uh == [w \in Workers |-> IF wpc[w] \in {"init", "loop"} THEN wHinted[w] ELSE 0]
  IN SumW(uh)

TsTotal ==
  LET tv == [w \in Workers |-> IF tsHasWorker[w] THEN tsWorker[w] ELSE 0]
  IN SumW(tv)

WaitGuard == IF Mutant = "no_wait_before_merge" THEN TRUE ELSE AllRetired
MergeAdd == IF Mutant \in {"code", "drop_merge"} THEN 0 ELSE MStatsSum
DoMerge == (~merged) \/ (Mutant = "no_merged_guard")

Init ==
  /\ scanKind \in {"lookup", "covered", "bitmap"}
  /\ onTrace \in BOOLEAN
  /\ partExecMode \in [Parts -> {"parallel", "serial"}]
  /\ curPart = 1
  /\ resetsLeft = MaxResets
  /\ lpc = "open"
  /\ wpc = [w \in Workers |-> "idle"]
  /\ wStat = [w \in Workers |-> 0]
  /\ wHinted = [w \in Workers |-> 0]
  /\ wSteps = [w \in Workers |-> 0]
  /\ reported = [w \in Workers |-> FALSE]
  /\ childVal = [w \in Workers |-> 0]
  /\ merged = FALSE
  /\ outerStat = 0
  /\ partStat = [p \in Parts |-> 0]
  /\ tsAllocated = FALSE
  /\ tsAdded = FALSE
  /\ tsLast = 0
  /\ tsHasWorker = [w \in Workers |-> FALSE]
  /\ tsWorker = [w \in Workers |-> 0]
  /\ groundTruth = 0
  /\ partTruth = [p \in Parts |-> 0]
  /\ passTruth = 0
  /\ bitmapHinted = 0
  /\ anyInitFail = FALSE
  /\ anyResetBothHinted = FALSE
  /\ passHintedPrior = FALSE
  /\ outerShown = FALSE
  /\ outerPrinted = 0
  /\ partShown = [p \in Parts |-> FALSE]
  /\ partPrinted = [p \in Parts |-> 0]
  /\ workerRangeShown = FALSE
  /\ workerMin = 0
  /\ workerMax = 0
  /\ mergeRaced = FALSE
  /\ mergeOverflow = FALSE

\* qexec_open_scan / qexec_init_next_partition + scan_try_promote_parallel_index_scan + manager::start_tasks
LeaderOpen ==
  /\ lpc = "open"
  /\ lpc' = "running"
  /\ merged' = FALSE
  /\ tsAdded' = FALSE
  /\ passTruth' = 0
  /\ passHintedPrior' = FALSE
  /\ IF partExecMode[curPart] = "parallel"
       THEN /\ wpc' = [w \in Workers |-> "init"]
            /\ wStat' = [w \in Workers |-> 0]
            /\ wHinted' = [w \in Workers |-> 0]
            /\ wSteps' = [w \in Workers |-> 0]
            /\ reported' = [w \in Workers |-> FALSE]
            /\ childVal' = [w \in Workers |-> 0]
       ELSE UNCHANGED <<wpc, wStat, wHinted, wSteps, reported, childVal>>
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft,
                 outerStat, partStat, tsAllocated, tsLast, tsHasWorker, tsWorker,
                 groundTruth, partTruth, bitmapHinted, anyInitFail, anyResetBothHinted,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax, mergeRaced, mergeOverflow>>

\* Serial fallback partition: scan_next_scan_local (scan_manager.c:5754) + scan_next_index_scan (scan_manager.c:7178)
SerialStep(h) ==
  /\ lpc = "running"
  /\ partExecMode[curPart] = "serial"
  /\ IF scanKind = "lookup"
       THEN /\ outerStat' = outerStat + h
            /\ partStat' = IF onTrace THEN [partStat EXCEPT ![curPart] = @ + h] ELSE partStat
            /\ groundTruth' = groundTruth + h
            /\ partTruth' = [partTruth EXCEPT ![curPart] = @ + h]
            /\ bitmapHinted' = bitmapHinted
       ELSE IF scanKind = "bitmap"
              THEN /\ bitmapHinted' = bitmapHinted + h
                   /\ outerStat' = IF Mutant = "count_bitmap" THEN outerStat + h ELSE outerStat
                   /\ partStat' = IF Mutant = "count_bitmap" /\ onTrace
                                    THEN [partStat EXCEPT ![curPart] = @ + h]
                                    ELSE partStat
                   /\ UNCHANGED <<groundTruth, partTruth>>
              ELSE UNCHANGED <<outerStat, partStat, groundTruth, partTruth, bitmapHinted>>
  /\ lpc' = "closed"
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft,
                 wpc, wStat, wHinted, wSteps, reported, childVal, merged,
                 tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker,
                 passTruth, anyInitFail, anyResetBothHinted, passHintedPrior,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax, mergeRaced, mergeOverflow>>

\* px_scan_task.cpp: task::initialize succeeds and sets m_handlers_initialized = true
WorkerInitOk(w) ==
  /\ lpc = "running"
  /\ partExecMode[curPart] = "parallel"
  /\ wpc[w] = "init"
  /\ wpc' = [wpc EXCEPT ![w] = "loop"]
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft, lpc,
                 wStat, wHinted, wSteps, reported, childVal, merged,
                 outerStat, partStat, tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker,
                 groundTruth, partTruth, passTruth, bitmapHinted,
                 anyInitFail, anyResetBothHinted, passHintedPrior,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax, mergeRaced, mergeOverflow>>

\* px_scan_task.cpp: task::initialize fails before m_handlers_initialized = true (0 hints, finalize skips add_trace)
WorkerInitFail(w) ==
  /\ lpc = "running"
  /\ partExecMode[curPart] = "parallel"
  /\ wpc[w] = "init"
  /\ wpc' = [wpc EXCEPT ![w] = "retired"]
  /\ anyInitFail' = TRUE
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft, lpc,
                 wStat, wHinted, wSteps, reported, childVal, merged,
                 outerStat, partStat, tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker,
                 groundTruth, partTruth, passTruth, bitmapHinted,
                 anyResetBothHinted, passHintedPrior,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax, mergeRaced, mergeOverflow>>

\* px_scan_index_leaf_slot_walker.cpp: leaf_slot_walker::read_ahead (L916) / bitmap_heap_step (px_scan_task.cpp:1498)
WorkerReadAhead(w, h) ==
  /\ lpc = "running"
  /\ partExecMode[curPart] = "parallel"
  /\ wpc[w] = "loop"
  /\ wSteps[w] < MaxSteps
  /\ wSteps' = [wSteps EXCEPT ![w] = @ + 1]
  /\ IF scanKind = "lookup"
       THEN /\ groundTruth' = groundTruth + h
            /\ partTruth' = [partTruth EXCEPT ![curPart] = @ + h]
            /\ passTruth' = passTruth + h
            /\ wHinted' = [wHinted EXCEPT ![w] = @ + h]
            /\ wStat' = IF Mutant \in {"code", "drop_worker_ret"}
                          THEN wStat
                          ELSE [wStat EXCEPT ![w] = @ + h]
            /\ bitmapHinted' = bitmapHinted
       ELSE IF scanKind = "bitmap"
              THEN /\ bitmapHinted' = bitmapHinted + h
                   /\ wStat' = IF Mutant = "count_bitmap"
                                 THEN [wStat EXCEPT ![w] = @ + h]
                                 ELSE wStat
                   /\ UNCHANGED <<groundTruth, partTruth, passTruth, wHinted>>
              ELSE UNCHANGED <<groundTruth, partTruth, passTruth, wHinted, wStat, bitmapHinted>>
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft, lpc,
                 wpc, reported, childVal, merged,
                 outerStat, partStat, tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker,
                 anyInitFail, anyResetBothHinted, passHintedPrior,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax, mergeRaced, mergeOverflow>>

\* px_scan_task.cpp: task::finalize -> trace_handler::add_trace (under m_stats_mutex)
\* Enabled at any wSteps <= MaxSteps (covers normal end, late-joiner overflow help, LIMIT / INST_NUM_SATISFIED, error)
WorkerFinalize(w) ==
  /\ wpc[w] = "loop"
  /\ wpc' = [wpc EXCEPT ![w] = "finalized"]
  /\ IF onTrace
       THEN /\ reported' = [reported EXCEPT ![w] = TRUE]
            /\ childVal' = [childVal EXCEPT ![w] = IF Mutant = "code" THEN 0 ELSE wStat[w]]
       ELSE UNCHANGED <<reported, childVal>>
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft, lpc,
                 wStat, wHinted, wSteps, merged,
                 outerStat, partStat, tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker,
                 groundTruth, partTruth, passTruth, bitmapHinted,
                 anyInitFail, anyResetBothHinted, passHintedPrior,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax, mergeRaced, mergeOverflow>>

\* px_scan_task.cpp: task::retire -> worker_manager::pop_task
WorkerRetire(w) ==
  /\ wpc[w] = "finalized"
  /\ wpc' = [wpc EXCEPT ![w] = "retired"]
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft, lpc,
                 wStat, wHinted, wSteps, reported, childVal, merged,
                 outerStat, partStat, tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker,
                 groundTruth, partTruth, passTruth, bitmapHinted,
                 anyInitFail, anyResetBothHinted, passHintedPrior,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax, mergeRaced, mergeOverflow>>

\* scan_end_parallel_index_scan -> manager::end: release_workers + merge_stats
LeaderEnd ==
  /\ lpc = "running"
  /\ partExecMode[curPart] = "parallel"
  /\ WaitGuard
  /\ mergeRaced' = (mergeRaced \/ ~AllRetired)
  /\ LET add == IF DoMerge THEN MergeAdd ELSE 0
         newOuter == outerStat + add
     IN /\ outerStat' = newOuter
        /\ mergeOverflow' = (mergeOverflow \/ (onTrace /\ (newOuter > groundTruth \/ (merged /\ add > 0))))
  /\ merged' = TRUE
  /\ lpc' = "ended"
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft,
                 wpc, wStat, wHinted, wSteps, reported, childVal,
                 partStat, tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker,
                 groundTruth, partTruth, passTruth, bitmapHinted,
                 anyInitFail, anyResetBothHinted, passHintedPrior,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax>>

\* scan_close_parallel_index_scan after scan_end_scan: wait_for_workers + merge_stats (idempotent) + add_stats + close
LeaderCloseAfterEnd ==
  /\ lpc = "ended"
  /\ partExecMode[curPart] = "parallel"
  /\ WaitGuard
  /\ mergeRaced' = (mergeRaced \/ ~AllRetired)
  /\ LET add == IF DoMerge THEN MergeAdd ELSE 0
         newOuter == outerStat + add
     IN /\ outerStat' = newOuter
        /\ mergeOverflow' = (mergeOverflow \/ (onTrace /\ (newOuter > groundTruth \/ (merged /\ add > 0))))
  /\ merged' = TRUE
  /\ IF onTrace
       THEN /\ tsAllocated' = TRUE
            /\ tsAdded' = TRUE
            /\ tsLast' = IF PartMode = "accum" THEN tsLast + MStatsSum ELSE MStatsSum
            /\ tsHasWorker' = [w \in Workers |-> tsHasWorker[w] \/ reported[w]]
            /\ tsWorker' = [w \in Workers |-> tsWorker[w] + (IF reported[w] THEN childVal[w] ELSE 0)]
       ELSE UNCHANGED <<tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker>>
  /\ anyResetBothHinted' = (anyResetBothHinted \/ (passHintedPrior /\ passTruth > 0))
  /\ lpc' = "closed"
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft,
                 wpc, wStat, wHinted, wSteps, reported, childVal,
                 partStat, groundTruth, partTruth, passTruth, bitmapHinted,
                 anyInitFail, passHintedPrior,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax>>

\* scan_close_parallel_index_scan when apply_pre_execution_info skipped scan_end_scan
LeaderCloseDirect ==
  /\ lpc = "running"
  /\ partExecMode[curPart] = "parallel"
  /\ WaitGuard
  /\ mergeRaced' = (mergeRaced \/ ~AllRetired)
  /\ LET add == IF DoMerge THEN MergeAdd ELSE 0
         newOuter == outerStat + add
     IN /\ outerStat' = newOuter
        /\ mergeOverflow' = (mergeOverflow \/ (onTrace /\ (newOuter > groundTruth \/ (merged /\ add > 0))))
  /\ merged' = TRUE
  /\ IF onTrace
       THEN /\ tsAllocated' = TRUE
            /\ tsAdded' = TRUE
            /\ tsLast' = IF PartMode = "accum" THEN tsLast + MStatsSum ELSE MStatsSum
            /\ tsHasWorker' = [w \in Workers |-> tsHasWorker[w] \/ reported[w]]
            /\ tsWorker' = [w \in Workers |-> tsWorker[w] + (IF reported[w] THEN childVal[w] ELSE 0)]
       ELSE UNCHANGED <<tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker>>
  /\ anyResetBothHinted' = (anyResetBothHinted \/ (passHintedPrior /\ passTruth > 0))
  /\ lpc' = "closed"
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft,
                 wpc, wStat, wHinted, wSteps, reported, childVal,
                 partStat, groundTruth, partTruth, passTruth, bitmapHinted,
                 anyInitFail, passHintedPrior,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax>>

\* scan_reset_scan_block_parallel_index_scan: wait_for_workers + merge_stats + add_stats + manager::reset (clear + reopen)
LeaderReset ==
  /\ lpc = "running"
  /\ partExecMode[curPart] = "parallel"
  /\ resetsLeft > 0
  /\ WaitGuard
  \* dead-ok: dead only in `MaxResets = 0` cfgs (`opt-part-last-single`, `scale-3w`, `scale-3p`); fired in `PxIndexReadAheadTrace`,...
  /\ mergeRaced' = (mergeRaced \/ ~AllRetired)
  /\ LET add == IF DoMerge THEN MergeAdd ELSE 0
         newOuter == outerStat + add
     \* dead-ok: dead only in `MaxResets = 0` cfgs (`opt-part-last-single`, `scale-3w`, `scale-3p`); fired in `PxIndexReadAheadTrace`,...
     IN /\ outerStat' = newOuter
        /\ mergeOverflow' = (mergeOverflow \/ (onTrace /\ (newOuter > groundTruth \/ (merged /\ add > 0))))
  /\ IF onTrace
       \* dead-ok: dead only in `MaxResets = 0` cfgs (`opt-part-last-single`, `scale-3w`, `scale-3p`); fired in `PxIndexReadAheadTrace`,...
       THEN /\ tsAllocated' = TRUE
            /\ tsLast' = IF PartMode = "accum" THEN tsLast + MStatsSum ELSE MStatsSum
            /\ tsHasWorker' = [w \in Workers |-> tsHasWorker[w] \/ reported[w]]
            /\ tsWorker' = [w \in Workers |-> tsWorker[w] + (IF reported[w] THEN childVal[w] ELSE 0)]
       ELSE UNCHANGED <<tsAllocated, tsLast, tsHasWorker, tsWorker>>
  /\ anyResetBothHinted' = (anyResetBothHinted \/ (passHintedPrior /\ passTruth > 0))
  /\ passHintedPrior' = (passHintedPrior \/ (passTruth > 0))
  /\ resetsLeft' = resetsLeft - 1
  /\ wpc' = [w \in Workers |-> "init"]
  /\ wStat' = [w \in Workers |-> 0]
  /\ wHinted' = [w \in Workers |-> 0]
  /\ wSteps' = [w \in Workers |-> 0]
  /\ passTruth' = 0
  /\ tsAdded' = FALSE
  /\ merged' = FALSE
  /\ IF Mutant = "no_clear_on_reset"
       \* dead-ok: `UNCHANGED <<reported, childVal>>` in `LeaderReset`; mutant-only branch (`Mutant = "no_clear_on_reset"`); fired by `m...
       THEN UNCHANGED <<reported, childVal>>
       ELSE /\ reported' = [w \in Workers |-> FALSE]
            /\ childVal' = [w \in Workers |-> 0]
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, lpc,
                 partStat, groundTruth, partTruth, bitmapHinted, anyInitFail,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax>>

\* qexec_init_next_partition (query_executor.c:14959-14965): set_last_partition_stats + advance partition
LeaderNextPart ==
  /\ lpc = "closed"
  /\ IF onTrace /\ tsAllocated /\ (partExecMode[curPart] = "parallel" \/ Mutant = "clobber_serial_part")
       THEN IF Mutant = "clobber_serial_part" /\ partExecMode[curPart] = "serial"
              \* dead-ok: mutant-only branch (`Mutant = "clobber_serial_part"`); fired by `mutant-clobber-serial-part`
              THEN /\ partStat' = [partStat EXCEPT ![curPart] = tsLast]
                   /\ tsLast' = tsLast
              ELSE IF PartMode = "none" \/ Mutant \in {"code", "no_part_stats"}
                     \* dead-ok: `UNCHANGED <<partStat, tsLast>>` in `LeaderNextPart`; mutant/option-only branch (`PartMode = "none"` or `Mutant \in {...
                     THEN UNCHANGED <<partStat, tsLast>>
                     ELSE IF PartMode = "last"
                            \* dead-ok: `PartMode = "last"` arm in `LeaderNextPart`; open Q2 option branch; fired by `opt-part-last-single` and `mutant-part-...
                            THEN /\ partStat' = [partStat EXCEPT ![curPart] = tsLast]
                                 /\ tsLast' = tsLast
                            ELSE \* PartMode = "accum"
                                 \* dead-ok: `PartMode = "accum"` arm in `LeaderNextPart`; open Q2 option branch; dead in `opt-part-last-single`, fired in `PxInde...
                                 /\ partStat' = [partStat EXCEPT ![curPart] = @ + tsLast]
                                 /\ tsLast' = 0
       ELSE UNCHANGED <<partStat, tsLast>>
  /\ wpc' = [w \in Workers |-> "idle"]
  /\ wStat' = [w \in Workers |-> 0]
  /\ wHinted' = [w \in Workers |-> 0]
  /\ wSteps' = [w \in Workers |-> 0]
  /\ reported' = [w \in Workers |-> FALSE]
  /\ childVal' = [w \in Workers |-> 0]
  /\ merged' = FALSE
  /\ tsAdded' = FALSE
  /\ passTruth' = 0
  /\ passHintedPrior' = FALSE
  /\ IF curPart < NP
       THEN /\ curPart' = curPart + 1
            /\ resetsLeft' = MaxResets
            /\ lpc' = "open"
       ELSE /\ curPart' = curPart
            /\ resetsLeft' = resetsLeft
            /\ lpc' = "dump"
  /\ UNCHANGED <<scanKind, onTrace, partExecMode,
                 outerStat, tsAllocated, tsHasWorker, tsWorker,
                 groundTruth, partTruth, bitmapHinted, anyInitFail, anyResetBothHinted,
                 outerShown, outerPrinted, partShown, partPrinted,
                 workerRangeShown, workerMin, workerMax, mergeRaced, mergeOverflow>>

\* scan_print_stats_text / scan_print_stats_json + accumulative_trace_storage::dump_stats_text / json
LeaderDump ==
  /\ lpc = "dump"
  /\ IF onTrace
       THEN /\ outerPrinted' = outerStat
            /\ outerShown' = (outerStat > 0 \/ Mutant = "print_zero")
            /\ partPrinted' = partStat
            /\ partShown' = [p \in Parts |-> partStat[p] > 0 \/ Mutant = "print_zero"]
            /\ IF WorkerLine = "range" /\ tsAllocated /\ TsTotal > 0
                 \* dead-ok: `WorkerLine = "range"` arm in `LeaderDump`; open Q1 option branch; fired by `opt-worker-range`
                 THEN /\ workerRangeShown' = (Mutant # "worker_line_mismatch")
                      /\ workerMin' = MinReported(tsHasWorker, tsWorker)
                      /\ workerMax' = MaxReported(tsHasWorker, tsWorker)
                 ELSE /\ workerRangeShown' = (Mutant = "worker_line_mismatch")
                      /\ workerMin' = 0
                      /\ workerMax' = 0
       ELSE UNCHANGED <<outerShown, outerPrinted, partShown, partPrinted,
                        workerRangeShown, workerMin, workerMax>>
  /\ lpc' = "done"
  /\ UNCHANGED <<scanKind, onTrace, partExecMode, curPart, resetsLeft,
                 wpc, wStat, wHinted, wSteps, reported, childVal, merged,
                 outerStat, partStat, tsAllocated, tsAdded, tsLast, tsHasWorker, tsWorker,
                 groundTruth, partTruth, passTruth, bitmapHinted,
                 anyInitFail, anyResetBothHinted, passHintedPrior,
                 mergeRaced, mergeOverflow>>

Done == lpc = "done" /\ UNCHANGED vars

Next ==
  \/ LeaderOpen
  \/ (\E h \in 0..MaxHint : SerialStep(h))
  \/ (\E w \in Workers : WorkerInitOk(w))
  \/ (\E w \in Workers : WorkerInitFail(w))
  \/ (\E w \in Workers : \E h \in 0..MaxHint : WorkerReadAhead(w, h))
  \/ (\E w \in Workers : WorkerFinalize(w))
  \/ (\E w \in Workers : WorkerRetire(w))
  \/ LeaderEnd
  \/ LeaderCloseAfterEnd
  \/ LeaderCloseDirect
  \/ LeaderReset
  \/ LeaderNextPart
  \/ LeaderDump
  \/ Done

Spec == Init /\ [][Next]_vars

(* ---------------- claims ---------------- *)

\* C1: outer SCAN readahead equals exact sum of lookup read-ahead pages across all workers, passes and partitions
OuterMatchesGroundTruth ==
  (lpc = "done" /\ onTrace) => outerPrinted = groundTruth

\* C2: zero count is omitted from trace (text & JSON), and covered/bitmap scans always report 0 and omit readahead
ZeroOmittedAndNonLookupZero ==
  (lpc = "done" /\ onTrace) =>
    /\ (outerShown <=> outerPrinted > 0)
    /\ (\A p \in Parts : partShown[p] <=> partPrinted[p] > 0)
    /\ (scanKind # "lookup" =>
          /\ outerPrinted = 0
          /\ ~outerShown
          /\ (\A p \in Parts : partPrinted[p] = 0 /\ ~partShown[p]))

\* C3: merge_stats never races with an unretired worker and never double-counts or exceeds ground truth
ExactMergeOnce ==
  /\ ~mergeRaced
  /\ ~mergeOverflow

\* C4: each PARTITION line's readahead equals that partition's ground truth (and their sum equals outer)
PartitionMatchesGroundTruth ==
  (lpc = "done" /\ onTrace) =>
    /\ (\A p \in Parts : partPrinted[p] = partTruth[p])
    /\ SumP(partPrinted) = outerPrinted

\* C5: parallel workers line matches WorkerLine decision ("omit" never shows it; "range" shows valid min..max iff > 0)
WorkerLineConsistent ==
  (lpc = "done" /\ onTrace) =>
    IF WorkerLine = "omit"
      THEN ~workerRangeShown
      ELSE /\ (workerRangeShown <=> (tsAllocated /\ TsTotal > 0))
           /\ (workerRangeShown => (0 <= workerMin /\ workerMin <= workerMax /\ workerMax <= TsTotal))

(* ---------------- inductive invariant (for PartMode = "accum", Mutant = "none") ---------------- *)

TypeOK ==
  /\ scanKind \in {"lookup", "covered", "bitmap"}
  /\ onTrace \in BOOLEAN
  /\ DOMAIN partExecMode = Parts /\ (\A p \in Parts : partExecMode[p] \in {"parallel", "serial"})
  /\ curPart \in Parts
  /\ resetsLeft \in Int /\ 0 <= resetsLeft /\ resetsLeft <= MaxResets
  /\ lpc \in {"open", "running", "ended", "closed", "dump", "done"}
  /\ DOMAIN wpc = Workers /\ (\A w \in Workers : wpc[w] \in {"idle", "init", "loop", "finalized", "retired"})
  /\ DOMAIN wStat = Workers /\ (\A w \in Workers : wStat[w] \in Int /\ 0 <= wStat[w])
  /\ DOMAIN wHinted = Workers /\ (\A w \in Workers : wHinted[w] \in Int /\ 0 <= wHinted[w])
  /\ DOMAIN wSteps = Workers /\ (\A w \in Workers : wSteps[w] \in Int /\ 0 <= wSteps[w] /\ wSteps[w] <= MaxSteps)
  /\ DOMAIN reported = Workers /\ (\A w \in Workers : reported[w] \in BOOLEAN)
  /\ DOMAIN childVal = Workers /\ (\A w \in Workers : childVal[w] \in Int /\ 0 <= childVal[w])
  /\ merged \in BOOLEAN
  /\ outerStat \in Int /\ 0 <= outerStat
  /\ DOMAIN partStat = Parts /\ (\A p \in Parts : partStat[p] \in Int /\ 0 <= partStat[p])
  /\ tsAllocated \in BOOLEAN
  /\ tsAdded \in BOOLEAN
  /\ tsLast \in Int /\ 0 <= tsLast
  /\ DOMAIN tsHasWorker = Workers /\ (\A w \in Workers : tsHasWorker[w] \in BOOLEAN)
  /\ DOMAIN tsWorker = Workers /\ (\A w \in Workers : tsWorker[w] \in Int /\ 0 <= tsWorker[w])
  /\ groundTruth \in Int /\ 0 <= groundTruth
  /\ DOMAIN partTruth = Parts /\ (\A p \in Parts : partTruth[p] \in Int /\ 0 <= partTruth[p])
  /\ passTruth \in Int /\ 0 <= passTruth
  /\ bitmapHinted \in Int /\ 0 <= bitmapHinted
  /\ anyInitFail \in BOOLEAN
  /\ anyResetBothHinted \in BOOLEAN
  /\ passHintedPrior \in BOOLEAN
  /\ outerShown \in BOOLEAN
  /\ outerPrinted \in Int /\ 0 <= outerPrinted
  /\ DOMAIN partShown = Parts /\ (\A p \in Parts : partShown[p] \in BOOLEAN)
  /\ DOMAIN partPrinted = Parts /\ (\A p \in Parts : partPrinted[p] \in Int /\ 0 <= partPrinted[p])
  /\ workerRangeShown \in BOOLEAN
  /\ workerMin \in Int /\ 0 <= workerMin
  /\ workerMax \in Int /\ 0 <= workerMax
  /\ mergeRaced \in BOOLEAN
  /\ mergeOverflow \in BOOLEAN

WorkerStateInv ==
  /\ (lpc \in {"open", "dump", "done"} \/ partExecMode[curPart] = "serial") =>
       /\ (\A w \in Workers : wpc[w] = "idle" /\ wStat[w] = 0 /\ wHinted[w] = 0
                              /\ wSteps[w] = 0 /\ ~reported[w] /\ childVal[w] = 0)
       /\ ~merged /\ ~tsAdded /\ passTruth = 0
  /\ (lpc \in {"running", "ended", "closed"} /\ partExecMode[curPart] = "parallel") =>
       (\A w \in Workers :
          /\ wpc[w] # "idle"
          /\ (wpc[w] = "init" => wStat[w] = 0 /\ wHinted[w] = 0 /\ wSteps[w] = 0 /\ ~reported[w] /\ childVal[w] = 0)
          /\ (wpc[w] = "loop" => wStat[w] = wHinted[w] /\ ~reported[w] /\ childVal[w] = 0)
          /\ (wpc[w] \in {"finalized", "retired"} =>
                /\ wStat[w] = wHinted[w]
                /\ (onTrace => ((reported[w] => childVal[w] = wStat[w])
                                /\ (~reported[w] => wHinted[w] = 0 /\ childVal[w] = 0)))
                /\ (~onTrace => ~reported[w] /\ childVal[w] = 0)))
  /\ (lpc = "running" /\ partExecMode[curPart] = "parallel") => (~merged /\ ~tsAdded)
  /\ (lpc = "ended") => (partExecMode[curPart] = "parallel" /\ merged /\ ~tsAdded /\ AllRetired)
  /\ (lpc = "closed" /\ partExecMode[curPart] = "parallel") =>
       (merged /\ AllRetired /\ (onTrace => (tsAllocated /\ tsAdded)) /\ (~onTrace => ~tsAdded))
  /\ (~onTrace => (~tsAllocated /\ tsLast = 0 /\ (\A w \in Workers : ~tsHasWorker[w] /\ tsWorker[w] = 0)))
  /\ (\A w \in Workers : ~tsHasWorker[w] => tsWorker[w] = 0)
  /\ (~tsAllocated => (tsLast = 0 /\ (\A w \in Workers : ~tsHasWorker[w] /\ tsWorker[w] = 0)))

NonLookupZeroInv ==
  scanKind # "lookup" =>
    /\ groundTruth = 0
    /\ passTruth = 0
    /\ outerStat = 0
    /\ tsLast = 0
    /\ (\A p \in Parts : partTruth[p] = 0 /\ partStat[p] = 0)
    /\ (\A w \in Workers : wStat[w] = 0 /\ wHinted[w] = 0 /\ childVal[w] = 0 /\ tsWorker[w] = 0)

ConservationInv ==
  /\ groundTruth = SumP(partTruth)
  /\ (lpc \in {"running", "ended", "closed"} /\ partExecMode[curPart] = "parallel" /\ onTrace) =>
       passTruth = UnfinalizedSum + MStatsSum
  /\ onTrace =>
       /\ ((lpc = "running" /\ partExecMode[curPart] = "parallel") => outerStat + passTruth = groundTruth)
       /\ ((lpc # "running" \/ partExecMode[curPart] = "serial") => outerStat = groundTruth)
  /\ (~onTrace => outerStat <= groundTruth)

PartitionInv ==
  /\ (\A p \in Parts : p > curPart => partStat[p] = 0 /\ partTruth[p] = 0)
  /\ (onTrace =>
        /\ (\A p \in Parts : p < curPart => partStat[p] = partTruth[p])
        /\ (lpc = "open" => tsLast = 0 /\ partStat[curPart] = 0 /\ partTruth[curPart] = 0)
        /\ (lpc = "running" /\ partExecMode[curPart] = "serial" => tsLast = 0 /\ partStat[curPart] = 0 /\ partTruth[curPart] = 0)
        /\ (lpc \in {"running", "ended"} /\ partExecMode[curPart] = "parallel" =>
              partStat[curPart] = 0 /\ tsLast + passTruth = partTruth[curPart])
        /\ (lpc = "closed" /\ partExecMode[curPart] = "serial" =>
              tsLast = 0 /\ partStat[curPart] = partTruth[curPart])
        /\ (lpc = "closed" /\ partExecMode[curPart] = "parallel" =>
              partStat[curPart] = 0 /\ tsLast = partTruth[curPart])
        /\ (lpc \in {"dump", "done"} =>
              tsLast = 0 /\ curPart = NP /\ (\A p \in Parts : partStat[p] = partTruth[p])))

DumpStateInv ==
  lpc # "done" =>
    /\ ~outerShown /\ outerPrinted = 0
    /\ (\A p \in Parts : ~partShown[p] /\ partPrinted[p] = 0)
    /\ ~workerRangeShown /\ workerMin = 0 /\ workerMax = 0

IndInv ==
  /\ TypeOK
  /\ WorkerStateInv
  /\ NonLookupZeroInv
  /\ ConservationInv
  /\ PartitionInv
  /\ DumpStateInv
  /\ OuterMatchesGroundTruth
  /\ ZeroOmittedAndNonLookupZero
  /\ ExactMergeOnce
  /\ PartitionMatchesGroundTruth
  /\ WorkerLineConsistent

(* ---------------- witnesses (expected violated) ---------------- *)

NotParallelHintedDone ==
  ~(lpc = "done" /\ onTrace /\ scanKind = "lookup"
    /\ partExecMode[1] = "parallel" /\ outerPrinted > 0 /\ outerShown /\ partPrinted[1] > 0)

NotMixedPartitionsDone ==
  ~(lpc = "done" /\ onTrace /\ scanKind = "lookup"
    /\ partExecMode[1] = "parallel" /\ partExecMode[2] = "serial"
    /\ partPrinted[1] > 0 /\ partPrinted[2] > 0 /\ outerPrinted = partPrinted[1] + partPrinted[2])

NotResetMultiPassDone ==
  ~(lpc = "done" /\ onTrace /\ scanKind = "lookup" /\ anyResetBothHinted /\ outerPrinted > 1)

NotBitmapHintedZeroTrace ==
  ~(lpc = "done" /\ onTrace /\ scanKind = "bitmap" /\ bitmapHinted > 0 /\ outerPrinted = 0 /\ ~outerShown)

NotPartialInitFailDone ==
  ~(lpc = "done" /\ onTrace /\ scanKind = "lookup" /\ anyInitFail /\ outerPrinted > 0)

=============================================================================
