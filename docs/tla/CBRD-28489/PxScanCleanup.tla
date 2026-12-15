--------------------------- MODULE PxScanCleanup ---------------------------
(* Parallel scan worker initialization / finalize resource lifecycle and
   leader-worker error handoff (CBRD-28489).

   Engine reference: origin/develop 95d0fdc4cc
     - src/query/parallel/px_scan/px_scan_task.cpp (execute, initialize,
       clone_xasl, loop, finalize)
     - src/query/parallel/px_scan/px_scan_result_handler.cpp (write_initialize,
       write_finalize, read, get_valid_read_spec, signal_worker_done)
     - src/query/parallel/px_scan/px_scan.cpp (manager::next)
     - src/heaplayers/lea_heap.c (hl_lea_alloc)

   Design options modeled as constants:
     GuardDecacheFlag \in {"guard", "none"}
     ScanFuncMode     \in {"guarded_erset", "guarded_no_erset",
                           "code_leak_only", "code_oom_only"}
     SnapshotErrMode  \in {"fix_both", "fix_interrupt_only",
                           "fix_write_finalize_only", "code"}
     Mutant           \in {"none", "skip_free_scan_func", "skip_retire_clone",
                           "skip_free_unpack", "skip_signal_done"}
*)
EXTENDS Integers, FiniteSets

\* apalache-type: NW Int
\* apalache-type: GuardDecacheFlag Str
\* apalache-type: ScanFuncMode Str
\* apalache-type: SnapshotErrMode Str
\* apalache-type: Mutant Str
CONSTANTS NW, GuardDecacheFlag, ScanFuncMode, SnapshotErrMode, Mutant

\* apalache-type: resultType Str
\* apalache-type: usesClone Bool
\* apalache-type: hasInnerJoin Bool
\* apalache-type: useSysMalloc Bool
\* apalache-type: interrupt Str
\* apalache-type: firstErrValid Str
\* apalache-type: activeResults Int
\* apalache-type: bvCompleted Int
\* apalache-type: snapNextIdx Int
\* apalache-type: snapClosed Int -> Bool
\* apalache-type: lpc Str
\* apalache-type: wpc Int -> Str
\* apalache-type: wErr Int -> Str
\* apalache-type: wInitFailed Int -> Bool
\* apalache-type: wXasl Int -> Bool
\* apalache-type: wCloneHeld Int -> Bool
\* apalache-type: wCacheFixed Int -> Bool
\* apalache-type: wUnpackHeld Int -> Bool
\* apalache-type: wStateHeld Int -> Bool
\* apalache-type: wScansOpen Int -> Bool
\* apalache-type: wScanFuncHeld Int -> Bool
\* apalache-type: wHandlersInit Int -> Bool
\* apalache-type: wWriteInitOk Int -> Bool
\* apalache-type: wSnapHdr Int -> Int
\* apalache-type: wTplBufHeld Int -> Bool
\* apalache-type: nullDerefXasl Bool
\* apalache-type: nullDerefScanFunc Bool
\* apalache-type: nullDerefSnapHdr Bool
\* apalache-type: snapAllocScanFunc Bool
\* apalache-type: emptyErrMoved Bool
\* apalache-type: badLeaderErr Bool
\* apalache-type: anyCloneFail Bool
\* apalache-type: anyScanFuncOom Bool
\* apalache-type: anySnapInitFail Bool
VARIABLES resultType, usesClone, hasInnerJoin, useSysMalloc,
          interrupt, firstErrValid, activeResults, bvCompleted,
          snapNextIdx, snapClosed, lpc,
          wpc, wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
          wUnpackHeld, wStateHeld, wScansOpen, wScanFuncHeld,
          wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
          nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
          snapAllocScanFunc, emptyErrMoved, badLeaderErr,
          anyCloneFail, anyScanFuncOom, anySnapInitFail

vars == <<resultType, usesClone, hasInnerJoin, useSysMalloc,
          interrupt, firstErrValid, activeResults, bvCompleted,
          snapNextIdx, snapClosed, lpc,
          wpc, wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
          wUnpackHeld, wStateHeld, wScansOpen, wScanFuncHeld,
          wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
          nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
          snapAllocScanFunc, emptyErrMoved, badLeaderErr,
          anyCloneFail, anyScanFuncOom, anySnapInitFail>>

Workers == 1..NW
ResultTypes == {"MERGEABLE_LIST", "BUILDVALUE_OPT", "XASL_SNAPSHOT"}
Interrupts == {"NONE", "WORKER_ERR"}
FirstErrStates == {"none", "valid", "empty"}
LeaderPcs == {"read", "done_ok", "done_err"}
WorkerPcs == {
  "init_clone", "init_scans", "init_scan_func", "init_handlers",
  "loop", "fin_scan_func", "fin_handlers", "fin_xasl", "fin_backing", "done"
}
ErrStates == {"none", "err_set", "err_unset"}

IsJoinCapable == resultType \in {"MERGEABLE_LIST", "BUILDVALUE_OPT"}

AllSnapClosed == \A i \in Workers : snapClosed[i]

LeaderCanFinish ==
  IF resultType = "BUILDVALUE_OPT" THEN
    bvCompleted = NW
  ELSE IF resultType = "MERGEABLE_LIST" THEN
    activeResults = 0 \/ interrupt /= "NONE"
  ELSE
    \* XASL_SNAPSHOT: get_valid_read_spec()
    IF SnapshotErrMode \in {"fix_both", "fix_interrupt_only"} THEN
      AllSnapClosed \/ interrupt /= "NONE"
    ELSE
      AllSnapClosed

\* Count of workers satisfying a predicate (bounded over Workers = 1..NW).
CountDone == Cardinality({w \in Workers : wpc[w] = "done"})
CountActiveFinished ==
  Cardinality({w \in Workers :
    wpc[w] \in {"fin_xasl", "fin_backing", "done"} /\ wHandlersInit[w] /\ wWriteInitOk[w]})

-----------------------------------------------------------------------------
(* Initial state *)

Init ==
  /\ resultType \in ResultTypes
  /\ usesClone \in BOOLEAN
  /\ hasInnerJoin \in BOOLEAN
  /\ useSysMalloc \in BOOLEAN
  /\ interrupt = "NONE"
  /\ firstErrValid = "none"
  /\ activeResults = NW
  /\ bvCompleted = 0
  /\ snapNextIdx = 0
  /\ snapClosed = [i \in Workers |-> FALSE]
  /\ lpc = "read"
  /\ wpc = [w \in Workers |-> "init_clone"]
  /\ wErr = [w \in Workers |-> "none"]
  /\ wInitFailed = [w \in Workers |-> FALSE]
  /\ wXasl = [w \in Workers |-> FALSE]
  /\ wCloneHeld = [w \in Workers |-> FALSE]
  /\ wCacheFixed = [w \in Workers |-> FALSE]
  /\ wUnpackHeld = [w \in Workers |-> FALSE]
  /\ wStateHeld = [w \in Workers |-> FALSE]
  /\ wScansOpen = [w \in Workers |-> FALSE]
  /\ wScanFuncHeld = [w \in Workers |-> FALSE]
  /\ wHandlersInit = [w \in Workers |-> FALSE]
  /\ wWriteInitOk = [w \in Workers |-> FALSE]
  /\ wSnapHdr = [w \in Workers |-> 0]
  /\ wTplBufHeld = [w \in Workers |-> FALSE]
  /\ nullDerefXasl = FALSE
  /\ nullDerefScanFunc = FALSE
  /\ nullDerefSnapHdr = FALSE
  /\ snapAllocScanFunc = FALSE
  /\ emptyErrMoved = FALSE
  /\ badLeaderErr = FALSE
  /\ anyCloneFail = FALSE
  /\ anyScanFuncOom = FALSE
  /\ anySnapInitFail = FALSE

-----------------------------------------------------------------------------
(* Helper: move_top_error_message_to_this() + set_code(ERROR_INTERRUPTED_FROM_WORKER_THREAD) *)

RecordWorkerErr(errState) ==
  \* dead-ok: RecordWorkerErr` body when called from the `ScanFuncMode = "code_oom_only"` branch at line 311 (exercised by `mutant-...
  /\ interrupt' = "WORKER_ERR"
  /\ firstErrValid' =
       IF firstErrValid /= "none" THEN firstErrValid
       ELSE IF errState = "err_set" THEN "valid"
       ELSE "empty"
  \* dead-ok: RecordWorkerErr` body when called from the `ScanFuncMode = "code_oom_only"` branch at line 311 (exercised by `mutant-...
  /\ emptyErrMoved' = (emptyErrMoved \/ errState /= "err_set")

-----------------------------------------------------------------------------
(* Worker step 1: clone_xasl() — px_scan_task.cpp:750-821 *)

\* 1a. clone_xasl succeeds completely (xasl + backing + xasl_state)
WorkerCloneOk(w) ==
  /\ wpc[w] = "init_clone"
  /\ wpc' = [wpc EXCEPT ![w] = "init_scans"]
  /\ wXasl' = [wXasl EXCEPT ![w] = TRUE]
  /\ wCloneHeld' = [wCloneHeld EXCEPT ![w] = usesClone]
  /\ wCacheFixed' = [wCacheFixed EXCEPT ![w] = usesClone]
  /\ wUnpackHeld' = [wUnpackHeld EXCEPT ![w] = ~usesClone]
  /\ wStateHeld' = [wStateHeld EXCEPT ![w] = TRUE]
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 interrupt, firstErrValid, activeResults, bvCompleted,
                 snapNextIdx, snapClosed, lpc,
                 wErr, wInitFailed, wScansOpen, wScanFuncHeld,
                 wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, emptyErrMoved, badLeaderErr,
                 anyCloneFail, anyScanFuncOom, anySnapInitFail>>

\* 1b. clone_xasl fails before m_xasl is set (stx_map_stream_to_xasl or xcache_find_xasl_id_for_execute fails)
WorkerCloneFailEarly(w) ==
  /\ wpc[w] = "init_clone"
  /\ wpc' = [wpc EXCEPT ![w] = "fin_scan_func"]
  /\ wInitFailed' = [wInitFailed EXCEPT ![w] = TRUE]
  /\ wErr' = [wErr EXCEPT ![w] = "none"]
  /\ RecordWorkerErr("err_set")
  /\ anyCloneFail' = (anyCloneFail \/ ~usesClone)
  /\ anySnapInitFail' = (anySnapInitFail \/ resultType = "XASL_SNAPSHOT")
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 activeResults, bvCompleted, snapNextIdx, snapClosed, lpc,
                 wXasl, wCloneHeld, wCacheFixed, wUnpackHeld, wStateHeld,
                 wScansOpen, wScanFuncHeld, wHandlersInit, wWriteInitOk,
                 wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, badLeaderErr, anyScanFuncOom>>

\* 1c. clone_xasl fails at xasl_find_by_id == nullptr (backing held, m_xasl == NULL)
WorkerCloneFailFind(w) ==
  /\ wpc[w] = "init_clone"
  /\ wpc' = [wpc EXCEPT ![w] = "fin_scan_func"]
  /\ wInitFailed' = [wInitFailed EXCEPT ![w] = TRUE]
  /\ wCloneHeld' = [wCloneHeld EXCEPT ![w] = usesClone]
  /\ wCacheFixed' = [wCacheFixed EXCEPT ![w] = usesClone]
  /\ wUnpackHeld' = [wUnpackHeld EXCEPT ![w] = ~usesClone]
  /\ wErr' = [wErr EXCEPT ![w] = "none"]
  /\ RecordWorkerErr("err_set")
  /\ anyCloneFail' = (anyCloneFail \/ ~usesClone)
  /\ anySnapInitFail' = (anySnapInitFail \/ resultType = "XASL_SNAPSHOT")
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 activeResults, bvCompleted, snapNextIdx, snapClosed, lpc,
                 wXasl, wStateHeld, wScansOpen, wScanFuncHeld,
                 wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, badLeaderErr, anyScanFuncOom>>

\* 1d. clone_xasl fails at qexec_deep_copy_xasl_state == nullptr (m_xasl != NULL, m_xasl_state == NULL)
WorkerCloneFailState(w) ==
  /\ wpc[w] = "init_clone"
  /\ wpc' = [wpc EXCEPT ![w] = "fin_scan_func"]
  /\ wInitFailed' = [wInitFailed EXCEPT ![w] = TRUE]
  /\ wXasl' = [wXasl EXCEPT ![w] = TRUE]
  /\ wCloneHeld' = [wCloneHeld EXCEPT ![w] = usesClone]
  /\ wCacheFixed' = [wCacheFixed EXCEPT ![w] = usesClone]
  /\ wUnpackHeld' = [wUnpackHeld EXCEPT ![w] = ~usesClone]
  /\ wErr' = [wErr EXCEPT ![w] = "none"]
  /\ RecordWorkerErr("err_set")
  /\ anySnapInitFail' = (anySnapInitFail \/ resultType = "XASL_SNAPSHOT")
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 activeResults, bvCompleted, snapNextIdx, snapClosed, lpc,
                 wStateHeld, wScansOpen, wScanFuncHeld,
                 wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, badLeaderErr, anyCloneFail, anyScanFuncOom>>

-----------------------------------------------------------------------------
(* Worker step 2: open/start scans — px_scan_task.cpp:189-458 *)

WorkerOpenScansOk(w) ==
  /\ wpc[w] = "init_scans"
  /\ wpc' = [wpc EXCEPT ![w] = "init_scan_func"]
  /\ wScansOpen' = [wScansOpen EXCEPT ![w] = TRUE]
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 interrupt, firstErrValid, activeResults, bvCompleted,
                 snapNextIdx, snapClosed, lpc,
                 wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
                 wUnpackHeld, wStateHeld, wScanFuncHeld,
                 wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, emptyErrMoved, badLeaderErr,
                 anyCloneFail, anyScanFuncOom, anySnapInitFail>>

WorkerOpenScansFail(w) ==
  /\ wpc[w] = "init_scans"
  /\ wpc' = [wpc EXCEPT ![w] = "fin_scan_func"]
  /\ wInitFailed' = [wInitFailed EXCEPT ![w] = TRUE]
  /\ wScansOpen' = [wScansOpen EXCEPT ![w] = TRUE]
  /\ RecordWorkerErr("err_set")
  /\ anySnapInitFail' = (anySnapInitFail \/ resultType = "XASL_SNAPSHOT")
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 activeResults, bvCompleted, snapNextIdx, snapClosed, lpc,
                 wErr, wXasl, wCloneHeld, wCacheFixed, wUnpackHeld, wStateHeld,
                 wScanFuncHeld, wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, badLeaderErr, anyCloneFail, anyScanFuncOom>>

-----------------------------------------------------------------------------
(* Worker step 3: m_scan_func_ptr allocation — px_scan_task.cpp:460-471 *)

ShouldAllocScanFunc ==
  IF ScanFuncMode \in {"guarded_erset", "guarded_no_erset"} THEN
    IsJoinCapable /\ hasInnerJoin
  ELSE
    hasInnerJoin

\* 3a. No allocation needed, or allocation succeeds
WorkerAllocScanFuncOk(w) ==
  /\ wpc[w] = "init_scan_func"
  /\ wpc' = [wpc EXCEPT ![w] = "init_handlers"]
  /\ wScanFuncHeld' = [wScanFuncHeld EXCEPT ![w] = ShouldAllocScanFunc]
  /\ snapAllocScanFunc' =
       (snapAllocScanFunc \/ (ShouldAllocScanFunc /\ resultType = "XASL_SNAPSHOT"))
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 interrupt, firstErrValid, activeResults, bvCompleted,
                 snapNextIdx, snapClosed, lpc,
                 wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
                 wUnpackHeld, wStateHeld, wScansOpen,
                 wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 emptyErrMoved, badLeaderErr,
                 anyCloneFail, anyScanFuncOom, anySnapInitFail>>

\* 3b. Allocation attempted and returns NULL (OOM)
WorkerAllocScanFuncOom(w) ==
  /\ wpc[w] = "init_scan_func"
  /\ ShouldAllocScanFunc
  /\ ScanFuncMode /= "code_leak_only"
  /\ IF ScanFuncMode = "code_oom_only" THEN
       \* Pre-fix code: dereferences m_scan_func_ptr[i] without NULL check
       \* dead-ok: ScanFuncMode = "code_oom_only"` pre-fix NULL dereference branch (exercised by `mutant-code-scanfunc-oom.cfg`).
       /\ nullDerefScanFunc' = TRUE
       /\ wpc' = [wpc EXCEPT ![w] = "fin_scan_func"]
       /\ wInitFailed' = [wInitFailed EXCEPT ![w] = TRUE]
       /\ RecordWorkerErr(IF useSysMalloc THEN "err_unset" ELSE "err_set")
       \* dead-ok: ScanFuncMode = "code_oom_only"` pre-fix NULL dereference branch (exercised by `mutant-code-scanfunc-oom.cfg`).
       /\ anyScanFuncOom' = TRUE
       /\ anySnapInitFail' = (anySnapInitFail \/ resultType = "XASL_SNAPSHOT")
     ELSE
       \* NULL check present; whether er_set() is ensured depends on ScanFuncMode
       LET errAfter ==
         IF ScanFuncMode = "guarded_erset" THEN "err_set"
         ELSE IF useSysMalloc THEN "err_unset"
         ELSE "err_set"
       IN
       /\ nullDerefScanFunc' = nullDerefScanFunc
       /\ wpc' = [wpc EXCEPT ![w] = "fin_scan_func"]
       /\ wInitFailed' = [wInitFailed EXCEPT ![w] = TRUE]
       /\ RecordWorkerErr(errAfter)
       /\ anyScanFuncOom' = TRUE
       /\ anySnapInitFail' = (anySnapInitFail \/ resultType = "XASL_SNAPSHOT")
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 activeResults, bvCompleted, snapNextIdx, snapClosed, lpc,
                 wErr, wXasl, wCloneHeld, wCacheFixed, wUnpackHeld, wStateHeld,
                 wScansOpen, wScanFuncHeld, wHandlersInit, wWriteInitOk,
                 wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefSnapHdr,
                 snapAllocScanFunc, badLeaderErr, anyCloneFail>>

-----------------------------------------------------------------------------
(* Worker step 4: handler initialization — px_scan_task.cpp:473-577 *)

\* 4a. write_initialize succeeds
WorkerInitHandlersOk(w) ==
  /\ wpc[w] = "init_handlers"
  /\ wpc' = [wpc EXCEPT ![w] = "loop"]
  /\ wHandlersInit' = [wHandlersInit EXCEPT ![w] = TRUE]
  /\ wWriteInitOk' = [wWriteInitOk EXCEPT ![w] = TRUE]
  /\ wTplBufHeld' = [wTplBufHeld EXCEPT ![w] = TRUE]
  /\ IF resultType = "XASL_SNAPSHOT" THEN
       /\ snapNextIdx < NW
       /\ snapNextIdx' = snapNextIdx + 1
       /\ wSnapHdr' = [wSnapHdr EXCEPT ![w] = snapNextIdx + 1]
     ELSE
       /\ UNCHANGED <<snapNextIdx, wSnapHdr>>
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 interrupt, firstErrValid, activeResults, bvCompleted,
                 snapClosed, lpc,
                 wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
                 wUnpackHeld, wStateHeld, wScansOpen, wScanFuncHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, emptyErrMoved, badLeaderErr,
                 anyCloneFail, anyScanFuncOom, anySnapInitFail>>

\* 4b. write_initialize fails (OOM on tpl_buf / list_id) — moves error out & sets interrupt,
\*     then task::initialize still sets m_handlers_initialized = true (px_scan_task.cpp:572).
WorkerInitHandlersFail(w) ==
  /\ wpc[w] = "init_handlers"
  /\ resultType \in {"MERGEABLE_LIST", "XASL_SNAPSHOT"}
  /\ wpc' = [wpc EXCEPT ![w] = "loop"]
  /\ wHandlersInit' = [wHandlersInit EXCEPT ![w] = TRUE]
  /\ wWriteInitOk' = [wWriteInitOk EXCEPT ![w] = FALSE]
  /\ RecordWorkerErr("err_set")
  /\ anySnapInitFail' = (anySnapInitFail \/ resultType = "XASL_SNAPSHOT")
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 activeResults, bvCompleted, snapNextIdx, snapClosed, lpc,
                 wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
                 wUnpackHeld, wStateHeld, wScansOpen, wScanFuncHeld,
                 wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, badLeaderErr, anyCloneFail, anyScanFuncOom>>

-----------------------------------------------------------------------------
(* Worker step 5: loop() — px_scan_task.cpp:1204-1320 *)

WorkerLoopDone(w) ==
  /\ wpc[w] = "loop"
  /\ wpc' = [wpc EXCEPT ![w] = "fin_scan_func"]
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 interrupt, firstErrValid, activeResults, bvCompleted,
                 snapNextIdx, snapClosed, lpc,
                 wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
                 wUnpackHeld, wStateHeld, wScansOpen, wScanFuncHeld,
                 wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, emptyErrMoved, badLeaderErr,
                 anyCloneFail, anyScanFuncOom, anySnapInitFail>>

-----------------------------------------------------------------------------
(* Worker step 6: finalize() — px_scan_task.cpp:581-726 *)

\* 6a. Free m_scan_func_ptr (lines 592-598)
WorkerFinScanFunc(w) ==
  /\ wpc[w] = "fin_scan_func"
  /\ wpc' = [wpc EXCEPT ![w] = "fin_handlers"]
  /\ IF IsJoinCapable /\ Mutant /= "skip_free_scan_func" THEN
       wScanFuncHeld' = [wScanFuncHeld EXCEPT ![w] = FALSE]
     ELSE
       UNCHANGED wScanFuncHeld
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 interrupt, firstErrValid, activeResults, bvCompleted,
                 snapNextIdx, snapClosed, lpc,
                 wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
                 wUnpackHeld, wStateHeld, wScansOpen,
                 wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, emptyErrMoved, badLeaderErr,
                 anyCloneFail, anyScanFuncOom, anySnapInitFail>>

\* 6b. Finalize handlers if m_handlers_initialized (lines 618-623) + XASL_SNAPSHOT scan close (lines 660-667)
WorkerFinHandlers(w) ==
  /\ wpc[w] = "fin_handlers"
  /\ wpc' = [wpc EXCEPT ![w] = "fin_xasl"]
  /\ IF wHandlersInit[w] THEN
       /\ wTplBufHeld' = [wTplBufHeld EXCEPT ![w] = FALSE]
       /\ IF resultType = "MERGEABLE_LIST" THEN
            /\ IF wWriteInitOk[w] THEN
                 activeResults' = activeResults - 1
               ELSE
                 UNCHANGED activeResults
            /\ UNCHANGED <<snapClosed, wSnapHdr, wScansOpen, nullDerefSnapHdr>>
          ELSE IF resultType = "XASL_SNAPSHOT" THEN
            /\ wScansOpen' = [wScansOpen EXCEPT ![w] = FALSE]
            /\ IF wSnapHdr[w] = 0 THEN
                 \* tl.list_id_header_p == nullptr after write_initialize OOM!
                 /\ nullDerefSnapHdr' =
                      (nullDerefSnapHdr \/ SnapshotErrMode \in {"code", "fix_interrupt_only"})
                 /\ UNCHANGED <<snapClosed, wSnapHdr, activeResults>>
               ELSE
                 /\ snapClosed' = [snapClosed EXCEPT ![wSnapHdr[w]] = TRUE]
                 /\ wSnapHdr' = [wSnapHdr EXCEPT ![w] = 0]
                 /\ UNCHANGED <<activeResults, nullDerefSnapHdr>>
          ELSE
            \* BUILDVALUE_OPT
            UNCHANGED <<activeResults, snapClosed, wSnapHdr, wScansOpen, nullDerefSnapHdr>>
     ELSE
       UNCHANGED <<activeResults, snapClosed, wSnapHdr, wScansOpen, wTplBufHeld, nullDerefSnapHdr>>
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 interrupt, firstErrValid, bvCompleted, snapNextIdx, lpc,
                 wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
                 wUnpackHeld, wStateHeld, wScanFuncHeld,
                 wHandlersInit, wWriteInitOk,
                 nullDerefXasl, nullDerefScanFunc,
                 snapAllocScanFunc, emptyErrMoved, badLeaderErr,
                 anyCloneFail, anyScanFuncOom, anySnapInitFail>>

\* 6c. Free xasl_state, unbind rtf, clear_xasl + XASL_SET_FLAG(XASL_DECACHE_CLONE) (lines 669-692)
WorkerFinXasl(w) ==
  /\ wpc[w] = "fin_xasl"
  /\ wpc' = [wpc EXCEPT ![w] = "fin_backing"]
  /\ wStateHeld' = [wStateHeld EXCEPT ![w] = FALSE]
  /\ IF wXasl[w] THEN
       wScansOpen' = [wScansOpen EXCEPT ![w] = FALSE]
     ELSE
       UNCHANGED wScansOpen
  /\ IF ~usesClone /\ ~wXasl[w] /\ GuardDecacheFlag = "none" THEN
       \* Pre-fix code: XASL_SET_FLAG(m_xasl, XASL_DECACHE_CLONE) dereferences NULL m_xasl!
       \* dead-ok: GuardDecacheFlag = "none"` pre-fix `XASL_SET_FLAG(m_xasl, XASL_DECACHE_CLONE)` NULL dereference branch (exercised by...
       nullDerefXasl' = TRUE
     ELSE
       UNCHANGED nullDerefXasl
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 interrupt, firstErrValid, activeResults, bvCompleted,
                 snapNextIdx, snapClosed, lpc,
                 wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
                 wUnpackHeld, wScanFuncHeld,
                 wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
                 nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, emptyErrMoved, badLeaderErr,
                 anyCloneFail, anyScanFuncOom, anySnapInitFail>>

\* 6d. Retire XASL clone + unfix cache entry OR free unpack_info (lines 694-715) + done_guard (lines 54-59)
WorkerFinBacking(w) ==
  /\ wpc[w] = "fin_backing"
  /\ wpc' = [wpc EXCEPT ![w] = "done"]
  /\ IF usesClone THEN
       /\ IF Mutant /= "skip_retire_clone" THEN
            /\ wCloneHeld' = [wCloneHeld EXCEPT ![w] = FALSE]
            /\ wCacheFixed' = [wCacheFixed EXCEPT ![w] = FALSE]
          ELSE
            \* dead-ok: Mutant = "skip_retire_clone"` branch (exercised by `mutant-skip-retire-clone.cfg`).
            UNCHANGED <<wCloneHeld, wCacheFixed>>
       /\ UNCHANGED wUnpackHeld
     ELSE
       /\ IF Mutant /= "skip_free_unpack" THEN
            wUnpackHeld' = [wUnpackHeld EXCEPT ![w] = FALSE]
          ELSE
            \* dead-ok: Mutant = "skip_free_unpack"` branch (exercised by `mutant-skip-free-unpack.cfg`).
            UNCHANGED wUnpackHeld
       /\ UNCHANGED <<wCloneHeld, wCacheFixed>>
  /\ IF resultType = "BUILDVALUE_OPT" /\ Mutant /= "skip_signal_done" THEN
       bvCompleted' = bvCompleted + 1
     ELSE
       UNCHANGED bvCompleted
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 interrupt, firstErrValid, activeResults,
                 snapNextIdx, snapClosed, lpc,
                 wErr, wInitFailed, wXasl, wStateHeld, wScansOpen,
                 wScanFuncHeld, wHandlersInit, wWriteInitOk,
                 wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, emptyErrMoved, badLeaderErr,
                 anyCloneFail, anyScanFuncOom, anySnapInitFail>>

-----------------------------------------------------------------------------
(* Leader step: result_handler::read() + manager::next() error handoff *)

LeaderFinish ==
  /\ lpc = "read"
  /\ LeaderCanFinish
  /\ IF interrupt /= "NONE" THEN
       /\ lpc' = "done_err"
       /\ badLeaderErr' = (badLeaderErr \/ firstErrValid /= "valid")
     ELSE
       /\ lpc' = "done_ok"
       /\ UNCHANGED badLeaderErr
  /\ UNCHANGED <<resultType, usesClone, hasInnerJoin, useSysMalloc,
                 interrupt, firstErrValid, activeResults, bvCompleted,
                 snapNextIdx, snapClosed,
                 wpc, wErr, wInitFailed, wXasl, wCloneHeld, wCacheFixed,
                 wUnpackHeld, wStateHeld, wScansOpen, wScanFuncHeld,
                 wHandlersInit, wWriteInitOk, wSnapHdr, wTplBufHeld,
                 nullDerefXasl, nullDerefScanFunc, nullDerefSnapHdr,
                 snapAllocScanFunc, emptyErrMoved,
                 anyCloneFail, anyScanFuncOom, anySnapInitFail>>

\* Stuttering terminal step once leader and all workers are done
SystemDone ==
  /\ lpc \in {"done_ok", "done_err"}
  /\ \A w \in Workers : wpc[w] = "done"
  /\ UNCHANGED vars

Next ==
  \/ (\E w \in Workers :
        \/ WorkerCloneOk(w)
        \/ WorkerCloneFailEarly(w)
        \/ WorkerCloneFailFind(w)
        \/ WorkerCloneFailState(w)
        \/ WorkerOpenScansOk(w)
        \/ WorkerOpenScansFail(w)
        \/ WorkerAllocScanFuncOk(w)
        \/ WorkerAllocScanFuncOom(w)
        \/ WorkerInitHandlersOk(w)
        \/ WorkerInitHandlersFail(w)
        \/ WorkerLoopDone(w)
        \/ WorkerFinScanFunc(w)
        \/ WorkerFinHandlers(w)
        \/ WorkerFinXasl(w)
        \/ WorkerFinBacking(w))
  \/ LeaderFinish
  \/ SystemDone

Spec == Init /\ [][Next]_vars

FairSpec ==
  /\ Spec
  /\ \A w \in Workers : WF_vars(
        \/ WorkerCloneOk(w) \/ WorkerCloneFailEarly(w) \/ WorkerCloneFailFind(w)
        \/ WorkerCloneFailState(w) \/ WorkerOpenScansOk(w) \/ WorkerOpenScansFail(w)
        \/ WorkerAllocScanFuncOk(w) \/ WorkerAllocScanFuncOom(w)
        \/ WorkerInitHandlersOk(w) \/ WorkerInitHandlersFail(w)
        \/ WorkerLoopDone(w) \/ WorkerFinScanFunc(w) \/ WorkerFinHandlers(w)
        \/ WorkerFinXasl(w) \/ WorkerFinBacking(w))
  /\ WF_vars(LeaderFinish)

-----------------------------------------------------------------------------
(* Claims & Safety properties *)

\* C1: No NULL pointer dereference in initialize() or finalize()
NoNullDeref ==
  /\ ~nullDerefXasl
  /\ ~nullDerefScanFunc
  /\ ~nullDerefSnapHdr

\* C2: XASL_SNAPSHOT never allocates m_scan_func_ptr; no leaked resources on worker done
NoScanFuncLeak ==
  /\ ~snapAllocScanFunc
  /\ \A w \in Workers : wpc[w] = "done" => ~wScanFuncHeld[w]

CleanResources ==
  \A w \in Workers :
    wpc[w] = "done" =>
      /\ ~wScanFuncHeld[w]
      /\ ~wStateHeld[w]
      /\ ~wCloneHeld[w]
      /\ ~wCacheFixed[w]
      /\ ~wUnpackHeld[w]
      /\ ~wScansOpen[w]
      /\ ~wTplBufHeld[w]

\* C3: Every worker init failure reports a non-empty error to the leader
ValidErrorReported ==
  /\ ~emptyErrMoved
  /\ ~badLeaderErr

\* C4 (safety form): Once all workers finish, leader can never be stuck in read()
NoLeaderHang ==
  ((\A w \in Workers : wpc[w] = "done") /\ lpc = "read") => LeaderCanFinish

\* C4 (liveness form, checked in .live.cfg)
LeaderTerminates == <>(lpc \in {"done_ok", "done_err"})

-----------------------------------------------------------------------------
(* Inductive invariant *)

TypeOK ==
  /\ resultType \in ResultTypes
  /\ usesClone \in BOOLEAN
  /\ hasInnerJoin \in BOOLEAN
  /\ useSysMalloc \in BOOLEAN
  /\ interrupt \in Interrupts
  /\ firstErrValid \in FirstErrStates
  /\ activeResults \in 0..NW
  /\ bvCompleted \in 0..NW
  /\ snapNextIdx \in 0..NW
  /\ DOMAIN snapClosed = Workers
  /\ \A i \in Workers : snapClosed[i] \in BOOLEAN
  /\ lpc \in LeaderPcs
  /\ DOMAIN wpc = Workers
  /\ \A w \in Workers : wpc[w] \in WorkerPcs
  /\ DOMAIN wErr = Workers
  /\ \A w \in Workers : wErr[w] \in ErrStates
  /\ DOMAIN wInitFailed = Workers
  /\ \A w \in Workers : wInitFailed[w] \in BOOLEAN
  /\ DOMAIN wXasl = Workers
  /\ \A w \in Workers : wXasl[w] \in BOOLEAN
  /\ DOMAIN wCloneHeld = Workers
  /\ \A w \in Workers : wCloneHeld[w] \in BOOLEAN
  /\ DOMAIN wCacheFixed = Workers
  /\ \A w \in Workers : wCacheFixed[w] \in BOOLEAN
  /\ DOMAIN wUnpackHeld = Workers
  /\ \A w \in Workers : wUnpackHeld[w] \in BOOLEAN
  /\ DOMAIN wStateHeld = Workers
  /\ \A w \in Workers : wStateHeld[w] \in BOOLEAN
  /\ DOMAIN wScansOpen = Workers
  /\ \A w \in Workers : wScansOpen[w] \in BOOLEAN
  /\ DOMAIN wScanFuncHeld = Workers
  /\ \A w \in Workers : wScanFuncHeld[w] \in BOOLEAN
  /\ DOMAIN wHandlersInit = Workers
  /\ \A w \in Workers : wHandlersInit[w] \in BOOLEAN
  /\ DOMAIN wWriteInitOk = Workers
  /\ \A w \in Workers : wWriteInitOk[w] \in BOOLEAN
  /\ DOMAIN wSnapHdr = Workers
  /\ \A w \in Workers : wSnapHdr[w] \in 0..NW
  /\ DOMAIN wTplBufHeld = Workers
  /\ \A w \in Workers : wTplBufHeld[w] \in BOOLEAN
  /\ nullDerefXasl \in BOOLEAN
  /\ nullDerefScanFunc \in BOOLEAN
  /\ nullDerefSnapHdr \in BOOLEAN
  /\ snapAllocScanFunc \in BOOLEAN
  /\ emptyErrMoved \in BOOLEAN
  /\ badLeaderErr \in BOOLEAN
  /\ anyCloneFail \in BOOLEAN
  /\ anyScanFuncOom \in BOOLEAN
  /\ anySnapInitFail \in BOOLEAN

InvWorkerResourceShape ==
  \A w \in Workers :
    /\ (wpc[w] = "init_clone" =>
          /\ ~wXasl[w] /\ ~wCloneHeld[w] /\ ~wCacheFixed[w] /\ ~wUnpackHeld[w]
          /\ ~wStateHeld[w] /\ ~wScansOpen[w] /\ ~wScanFuncHeld[w]
          /\ ~wHandlersInit[w] /\ ~wWriteInitOk[w] /\ wSnapHdr[w] = 0
          /\ ~wTplBufHeld[w] /\ ~wInitFailed[w])
    /\ (wpc[w] \in {"init_scans", "init_scan_func", "init_handlers", "loop"} =>
          /\ wXasl[w]
          /\ wStateHeld[w]
          /\ (usesClone => (wCloneHeld[w] /\ wCacheFixed[w] /\ ~wUnpackHeld[w]))
          /\ (~usesClone => (~wCloneHeld[w] /\ ~wCacheFixed[w] /\ wUnpackHeld[w])))
    /\ (wpc[w] = "init_scans" =>
          ~wScansOpen[w] /\ ~wScanFuncHeld[w] /\ ~wHandlersInit[w] /\ wSnapHdr[w] = 0 /\ ~wTplBufHeld[w])
    /\ (wpc[w] = "init_scan_func" =>
          wScansOpen[w] /\ ~wScanFuncHeld[w] /\ ~wHandlersInit[w] /\ wSnapHdr[w] = 0 /\ ~wTplBufHeld[w])
    /\ (wpc[w] = "init_handlers" =>
          wScansOpen[w] /\ ~wHandlersInit[w] /\ wSnapHdr[w] = 0 /\ ~wTplBufHeld[w])
    /\ (wpc[w] = "loop" =>
          wScansOpen[w] /\ wHandlersInit[w])
    /\ (wpc[w] \in {"fin_handlers", "fin_xasl", "fin_backing", "done"} =>
          ~wScanFuncHeld[w])
    /\ (wpc[w] \in {"fin_xasl", "fin_backing", "done"} =>
          ~wTplBufHeld[w] /\ wSnapHdr[w] = 0)
    /\ (wpc[w] \in {"fin_backing", "done"} =>
          ~wStateHeld[w] /\ ~wScansOpen[w])
    /\ (wpc[w] = "done" =>
          ~wCloneHeld[w] /\ ~wCacheFixed[w] /\ ~wUnpackHeld[w])

InvScanFuncConsistency ==
  \A w \in Workers :
    wScanFuncHeld[w] => (IsJoinCapable /\ hasInnerJoin)

InvXaslBackingConsistency ==
  \A w \in Workers :
    /\ (usesClone => ~wUnpackHeld[w])
    /\ (~usesClone => (~wCloneHeld[w] /\ ~wCacheFixed[w]))
    /\ (wScansOpen[w] => wXasl[w])
    /\ (wHandlersInit[w] => wXasl[w])
    /\ (wWriteInitOk[w] => wHandlersInit[w])
    /\ (wTplBufHeld[w] => (wHandlersInit[w] /\ wWriteInitOk[w]))
    /\ (wSnapHdr[w] /= 0 => (resultType = "XASL_SNAPSHOT" /\ wHandlersInit[w] /\ wWriteInitOk[w]))

InvInterruptConsistency ==
  /\ (interrupt /= "NONE" <=> firstErrValid /= "none")
  /\ (interrupt /= "NONE" => firstErrValid = "valid")
  /\ (\A w \in Workers : wInitFailed[w] => interrupt /= "NONE")
  /\ (\A w \in Workers : (wHandlersInit[w] /\ ~wWriteInitOk[w]) => interrupt /= "NONE")
  /\ (\A w \in Workers :
        (wpc[w] \in {"fin_scan_func", "fin_handlers", "fin_xasl", "fin_backing", "done"}
         /\ ~wHandlersInit[w]) => interrupt /= "NONE")
  /\ (lpc = "done_err" => interrupt /= "NONE")

InvCompletionCounters ==
  /\ (resultType = "BUILDVALUE_OPT" => bvCompleted = CountDone)
  /\ (resultType = "MERGEABLE_LIST" => activeResults = NW - CountActiveFinished)
  /\ (resultType = "MERGEABLE_LIST" =>
        (\A w \in Workers : wpc[w] = "done" => (wHandlersInit[w] /\ wWriteInitOk[w]) \/ interrupt /= "NONE"))

InvSnapshotSlots ==
  resultType = "XASL_SNAPSHOT" =>
    /\ (\A w \in Workers : wSnapHdr[w] <= snapNextIdx)
    /\ (\A w1 \in Workers : \A w2 \in Workers :
          (w1 /= w2 /\ wSnapHdr[w1] /= 0 /\ wSnapHdr[w2] /= 0) => wSnapHdr[w1] /= wSnapHdr[w2])
    /\ (\A i \in Workers : i > snapNextIdx => ~snapClosed[i])
    /\ (\A w \in Workers : wSnapHdr[w] /= 0 => ~snapClosed[wSnapHdr[w]])
    /\ (Cardinality({w \in Workers : wSnapHdr[w] /= 0})
        + Cardinality({i \in Workers : snapClosed[i]}) = snapNextIdx)
    /\ (Cardinality({w \in Workers :
          wpc[w] \in {"loop", "fin_scan_func", "fin_handlers", "fin_xasl", "fin_backing", "done"}
          /\ wHandlersInit[w] /\ wWriteInitOk[w]}) = snapNextIdx)
    /\ ((\A w \in Workers : wpc[w] = "done") /\ interrupt = "NONE" =>
          snapNextIdx = NW /\ AllSnapClosed)
    /\ (\A w \in Workers :
          (wpc[w] \in {"loop", "fin_scan_func", "fin_handlers"} /\ wHandlersInit[w] /\ wWriteInitOk[w])
            <=> (wSnapHdr[w] /= 0))
    /\ (\A w \in Workers :
          (wpc[w] \in {"fin_xasl", "fin_backing", "done"} /\ ~wHandlersInit[w]) => interrupt /= "NONE")
    /\ (\A w \in Workers :
          wpc[w] = "done" =>
            (wHandlersInit[w] /\ wWriteInitOk[w]) \/ interrupt /= "NONE")

IndInv ==
  /\ TypeOK
  /\ NoNullDeref
  /\ NoScanFuncLeak
  /\ CleanResources
  /\ ValidErrorReported
  /\ NoLeaderHang
  /\ InvWorkerResourceShape
  /\ InvScanFuncConsistency
  /\ InvXaslBackingConsistency
  /\ InvInterruptConsistency
  /\ InvCompletionCounters
  /\ InvSnapshotSlots

-----------------------------------------------------------------------------
(* Witness negations — expected violated in *.witness-*.cfg *)

NotCloneFailClean ==
  ~(anyCloneFail /\ lpc = "done_err" /\ \A w \in Workers : wpc[w] = "done")

NotScanFuncOomClean ==
  ~(anyScanFuncOom /\ useSysMalloc /\ lpc = "done_err" /\ \A w \in Workers : wpc[w] = "done")

NotSnapInitFailClean ==
  ~(resultType = "XASL_SNAPSHOT" /\ anySnapInitFail /\ lpc = "done_err" /\ \A w \in Workers : wpc[w] = "done")

NotAllOk ==
  ~(lpc = "done_ok" /\ \A w \in Workers : wpc[w] = "done")

=============================================================================
