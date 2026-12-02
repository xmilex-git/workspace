---- MODULE ScanLatchReleaseTrace ----
(* Trace validation wrapper for ScanLatchRelease against real TLATRACE runs
   recorded from the instrumented optdebug build of PR #8782 HEAD dd810a0e9a. *)
EXTENDS ScanLatchRelease, Sequences, RecordedTraces

CONSTANTS TraceName

VARIABLES idx

tvars == <<vars, idx>>

Trace ==
  CASE TraceName = "TraceHealthySeq"    -> TraceHealthySeq
    [] TraceName = "TraceHealthyPx"     -> TraceHealthyPx
    [] TraceName = "TraceBugBitmap"     -> TraceBugBitmap
    [] TraceName = "TraceBugOutlist"    -> TraceBugOutlist
    [] TraceName = "TraceRejectCorrupt" -> TraceRejectCorrupt

ProcToWorker(p) ==
  CASE p \in {"w4153", "t4153", "w4225", "t4225"} -> "w1"
    [] p \in {"w4155", "t4155", "w4167", "t4167"} -> "w2"
    [] OTHER -> "none"

TraceInit ==
  /\ Init
  /\ idx = 1

StepMatches(e) ==
  CASE e.a = "LeaderDecideFixed" ->
         IF mode = "serial_seq" /\ lpc = "init" /\ e.fixed = 0 /\ e.waits = 1
         THEN LeaderDecideSeq
         ELSE IF mode = "bitmap_heap" /\ lpc = "init" /\ e.fixed = 0 /\ e.waits = 1
         THEN UNCHANGED vars \* bitmap_heap's LeaderDecideFixed precedes LeaderBmSetCache
         ELSE IF mode \in PxModes /\ lpc = "px_open"
         THEN UNCHANGED vars \* inner subquery or outer scan_open fixed decision after precomp/skip
         ELSE FALSE
    [] e.a = "SeqEvalFilter" ->
         IF mode = "serial_seq" /\ lpc = "decided" /\ e.fixed = 0 /\ e.held = 0
         THEN LeaderSeqEval
         ELSE IF mode = "serial_seq" /\ lpc = "seq_filtered" /\ e.fixed = 0 /\ e.held = 0
         THEN LeaderSeqFinish
         ELSE FALSE
    [] e.a = "EvalWaitingOp" ->
         IF mode = "serial_seq" /\ lpc = "seq_filtered" /\ e.held = 0
         THEN UNCHANGED vars
         ELSE IF mode = "bitmap_heap" /\ lpc = "bm_filtered"
              /\ ((e.held = 1) <=> evalBad)
         THEN UNCHANGED vars
         ELSE FALSE
    [] e.a = "BmSetCache" ->
         /\ mode = "bitmap_heap" /\ lpc = "init"
         /\ e.keep = 0
         /\ ((e.cache = 1) <=> CodeBitmapBug)
         /\ LeaderBmSetCache
    [] e.a = "BmEvalFilter" ->
         /\ mode = "bitmap_heap" /\ lpc = "bm_cached"
         /\ ((e.held = 1) <=> (lHeld # "none"))
         /\ LeaderBmEvalFilter
    [] e.a = "LeaderPrecomp" ->
         /\ mode = "px_idx_where" /\ lpc = "init" /\ e.held = 0
         /\ LeaderPxPrecomp
         /\ subqPrecomp' = TRUE
    [] e.a = "LeaderSkipPrecomp" ->
         /\ mode = "px_idx_outlist" /\ lpc = "init" /\ e.held = 0
         /\ CodeOutlistBug
         /\ LeaderPxPrecomp
         /\ subqPrecomp' = FALSE
    [] e.a = "WorkerInject" ->
         LET w == ProcToWorker(e.p) IN
         /\ w \in Workers /\ subqPrecomp = TRUE
         /\ WorkerInject(w)
    [] e.a = "WorkerSkipInject" ->
         LET w == ProcToWorker(e.p) IN
         /\ w \in Workers /\ subqPrecomp = FALSE
         /\ WorkerInject(w)
    [] e.a = "WorkerLatchLeaf" ->
         LET w == ProcToWorker(e.p) IN
         /\ w \in Workers /\ e.held = 1
         /\ IF wpc[w] = "ready" THEN WorkerLatchLeaf(w)
            ELSE IF wpc[w] = "latched" THEN UNCHANGED vars \* subsequent leaf in multi-leaf scan
            ELSE FALSE
    [] e.a = "ExecSubq" ->
         IF mode = "px_idx_where" /\ lpc = "px_open" /\ subqPrecomp = TRUE /\ e.held = 0
         THEN UNCHANGED vars \* leader executing precomputed scalar subquery before scan open
         ELSE LET w == ProcToWorker(e.p) IN
              /\ mode = "px_idx_outlist" /\ w \in Workers /\ e.held = 1
              /\ ~subqPrecomp
              /\ WorkerEvalUnderLeaf(w)
    [] OTHER -> FALSE

TraceNext ==
  /\ idx <= Len(Trace)
  /\ StepMatches(Trace[idx])
  /\ idx' = idx + 1

TraceNotDone == idx <= Len(Trace)
====
