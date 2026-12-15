-------------------------- MODULE ProbeExchangeQueue --------------------------
(* CBRD-28345: Adaptive Serial-to-Parallel Probe Exchange Queue
   (e.g., A nl B nl C hj D hj E where driving scan A is serial below
   parallel_scan_page_threshold, while the serial prefix emits enough bytes
   at dist_stage_idx to exceed parallel_hash_join_page_threshold) built on
   the hardened bounded MPMC px_thread_safe_queue (two-queue fixed buffer pool:
   free_q <-> work_q with Dekker waiter wakeups and abort()).

   Protocol:
     1. Serial prefix produces rows 1..NR arriving at dist_stage_idx (immediately
        before the first TARGET_HASH_PROBE stage). Each parallel row has size in
        {1, 2, BufCap + 1} (BufCap = 2: size 1 packs multiple rows per buffer,
        size 2 fills/rolls over a buffer boundary, size 3 > BufCap is an oversize
        row) and either hits resident HT[0] or spills to a Phase 2 partition.
     2. While serialBytes < Threshold (or after worker reservation fails),
        the leader probes serially (direct emit or leaderSpill).
     3. On first crossing serialBytes >= Threshold, the leader invokes
        compute_parallel_degree + try_reserve_workers once:
          - If reserved: mode switches to "Parallel", fixed pool of NB buffers
            starts in FreeQ, and Workers begin consuming WorkQ.
          - If reservation fails: stays "Serial" cleanly.
     4. In Parallel mode:
          - Leader pops an empty buffer from FreeQ (blocking in WaitFreeQ when
            all NB buffers are in flight), packs MinimalTuple rows until a row
            overflows remaining space (boundary rollover: flush current buffer,
            hold pendingRow for next buffer; a buffer that is exactly full
            also stays with the leader until then) or exceeds BufCap (oversize row:
            flush any partial buffer, attach single-row oversize payload onto
            the pool credit buffer, push to WorkQ).
          - Workers pop full buffers from WorkQ (blocking in WaitWorkQ when
            empty), unpack rows via the shared spill-restore helper, probe
            shared read-only HT[0], emit or append to worker-private wSpill[w],
            free any oversize payload, and return the buffer to FreeQ (waking
            a blocked leader).
          - EOF: leader flushes any partial curBuf, calls work_q.push_last()
            waking all WaitWorkQ workers.
          - Early stop (LIMIT 1), worker error, or leader error/cancel:
            sets shared interrupt, calls work_q.abort() + free_q.abort()
            waking BOTH WaitWorkQ workers AND a WaitFreeQ leader even when
            the queue is completely full.
          - After joining all workers, leader frees all NB pool buffers (and
            any unconsumed oversize payloads), merges wSpill[*], and if no
            interrupt/LIMIT occurred, drains spilled rows in Phase 2.

   Mutants:
     "none"                     correct protocol
     "lost_eof"                 leader omits push_last() / EOF wake -> workers hang
     "dup_buffer_consume"       two workers claim the same WorkQ buffer -> dup consume
     "full_queue_abort_no_wake" worker error/LIMIT aborts without waking WaitFreeQ leader -> hang
     "drop_spanning_row"        row overflowing buffer boundary / BufCap is dropped -> lost row
     "worker_error_swallowed"   worker fails without propagating interrupt -> silent row loss
     "leak_on_abort"            abort teardown skips freeing pool buffers / oversize payload *)

EXTENDS Integers, FiniteSets

CONSTANTS Workers, NR, NB, BufCap, Threshold, Mutant

\* apalache-type: Workers Set(Int)
\* apalache-type: NR Int
\* apalache-type: NB Int
\* apalache-type: BufCap Int
\* apalache-type: Threshold Int
\* apalache-type: Mutant Str
\* apalache-type: phase Str
\* apalache-type: mode Str
\* apalache-type: promoTried Bool
\* apalache-type: serialBytes Int
\* apalache-type: nextRow Int
\* apalache-type: pendingRow Int
\* apalache-type: pendingSize Int
\* apalache-type: pendingSpill Bool
\* apalache-type: hasLimit1 Bool
\* apalache-type: leaderCurBuf Int
\* apalache-type: leaderWait Str
\* apalache-type: leaderDone Bool
\* apalache-type: pushCompleted Bool
\* apalache-type: qAborted Bool
\* apalache-type: bufOwner Int -> Str
\* apalache-type: bufRows Int -> Set(Int)
\* apalache-type: bufSpillRows Int -> Set(Int)
\* apalache-type: bufBytes Int -> Int
\* apalache-type: bufOversize Int -> Bool
\* apalache-type: bufWorker Int -> Int
\* apalache-type: wState Int -> Str
\* apalache-type: wCurBuf Int -> Int
\* apalache-type: wSpill Int -> Set(Int)
\* apalache-type: leaderSpill Set(Int)
\* apalache-type: emitted Set(Int)
\* apalache-type: interrupt Str
\* apalache-type: dupBufConsume Bool
\* apalache-type: dupRowEmit Bool
\* apalache-type: leakedResource Bool

VARIABLES phase, mode, promoTried, serialBytes,
          nextRow, pendingRow, pendingSize, pendingSpill,
          hasLimit1, leaderCurBuf, leaderWait, leaderDone,
          pushCompleted, qAborted,
          bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
          wState, wCurBuf, wSpill, leaderSpill, emitted, interrupt,
          dupBufConsume, dupRowEmit, leakedResource

vars == <<phase, mode, promoTried, serialBytes,
          nextRow, pendingRow, pendingSize, pendingSpill,
          hasLimit1, leaderCurBuf, leaderWait, leaderDone,
          pushCompleted, qAborted,
          bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
          wState, wCurBuf, wSpill, leaderSpill, emitted, interrupt,
          dupBufConsume, dupRowEmit, leakedResource>>

RowIds == 1..NR
BufIds == 1..NB
EmptyWSpill == [w \in Workers |-> {}]
ZeroWBuf == [w \in Workers |-> 0]
AllWorkersDone == \A w \in Workers : wState[w] = "Done"
HasFreeBuf == \E b \in BufIds : bufOwner[b] = "FreeQ"
HasWorkBuf == \E b \in BufIds : bufOwner[b] = "WorkQ"

\* @type: (Int -> Str) => (Int -> Str);
WakeAllWaitingWorkers(ws) ==
  [w \in Workers |-> IF ws[w] = "WaitWorkQ" THEN "Woken" ELSE ws[w]]

\* @type: Str => Str;
WakeLeaderIfWaiting(lw) ==
  IF lw = "WaitFreeQ" THEN "Woken" ELSE lw

\* @type: (Int, Int) => Int;
MinInt(a, b) == IF a < b THEN a ELSE b

Init ==
  /\ phase = "Init"
  /\ mode = "Serial"
  /\ promoTried = FALSE
  /\ serialBytes = 0
  /\ nextRow = 1
  /\ pendingRow = 0
  /\ pendingSize = 0
  /\ pendingSpill = FALSE
  /\ hasLimit1 = FALSE
  /\ leaderCurBuf = 0
  /\ leaderWait = "None"
  /\ leaderDone = FALSE
  /\ pushCompleted = FALSE
  /\ qAborted = FALSE
  /\ bufOwner = [b \in BufIds |-> "Freed"]
  /\ bufRows = [b \in BufIds |-> {}]
  /\ bufSpillRows = [b \in BufIds |-> {}]
  /\ bufBytes = [b \in BufIds |-> 0]
  /\ bufOversize = [b \in BufIds |-> FALSE]
  /\ bufWorker = [b \in BufIds |-> 0]
  /\ wState = [w \in Workers |-> "Idle"]
  /\ wCurBuf = ZeroWBuf
  /\ wSpill = EmptyWSpill
  /\ leaderSpill = {}
  /\ emitted = {}
  /\ interrupt = "NONE"
  /\ dupBufConsume = FALSE
  /\ dupRowEmit = FALSE
  /\ leakedResource = FALSE

StartRun ==
  /\ phase = "Init"
  /\ \E lim \in {FALSE, TRUE} :
       /\ hasLimit1' = lim
       /\ phase' = "Running"
  /\ UNCHANGED <<mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 leaderCurBuf, leaderWait, leaderDone, pushCompleted, qAborted,
                 bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wState, wCurBuf, wSpill, leaderSpill, emitted, interrupt,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* Leader processes one row serially before promotion (or after worker reservation failure).
LeaderSerialRow ==
  /\ phase = "Running"
  /\ mode = "Serial"
  /\ ~leaderDone
  /\ interrupt = "NONE"
  /\ nextRow <= NR
  /\ ~(promoTried = FALSE /\ serialBytes >= Threshold)
  /\ \E sp \in {FALSE, TRUE} :
       LET r == nextRow
       IN
         /\ nextRow' = r + 1
         /\ serialBytes' = MinInt(serialBytes + 1, Threshold)
         /\ IF sp THEN
              /\ leaderSpill' = leaderSpill \cup {r}
              /\ UNCHANGED <<emitted, dupRowEmit, interrupt>>
            ELSE
              /\ dupRowEmit' = (dupRowEmit \/ (r \in emitted))
              /\ emitted' = emitted \cup {r}
              /\ interrupt' = IF hasLimit1 THEN "LIMIT" ELSE interrupt
              /\ UNCHANGED <<leaderSpill>>
  /\ UNCHANGED <<phase, mode, promoTried, pendingRow, pendingSize, pendingSpill, hasLimit1,
                 leaderCurBuf, leaderWait, leaderDone, pushCompleted, qAborted,
                 bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wState, wCurBuf, wSpill, dupBufConsume, leakedResource>>

\* Once actual serialBytes >= Threshold, leader attempts compute_parallel_degree + try_reserve_workers once.
LeaderPromoteSuccess ==
  /\ phase = "Running"
  /\ mode = "Serial"
  /\ ~leaderDone
  /\ interrupt = "NONE"
  /\ ~promoTried
  /\ serialBytes >= Threshold
  /\ nextRow <= NR
  /\ promoTried' = TRUE
  /\ mode' = "Parallel"
  /\ bufOwner' = [b \in BufIds |-> "FreeQ"]
  /\ wState' = [w \in Workers |-> "Running"]
  /\ UNCHANGED <<phase, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill, hasLimit1,
                 leaderCurBuf, leaderWait, leaderDone, pushCompleted, qAborted,
                 bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wCurBuf, wSpill, leaderSpill, emitted, interrupt,
                 dupBufConsume, dupRowEmit, leakedResource>>

LeaderPromoteFail ==
  /\ phase = "Running"
  /\ mode = "Serial"
  /\ ~leaderDone
  /\ interrupt = "NONE"
  /\ ~promoTried
  /\ serialBytes >= Threshold
  /\ promoTried' = TRUE
  /\ UNCHANGED <<phase, mode, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill, hasLimit1,
                 leaderCurBuf, leaderWait, leaderDone, pushCompleted, qAborted,
                 bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wState, wCurBuf, wSpill, leaderSpill, emitted, interrupt,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* Parallel mode: leader acquires an empty buffer from FreeQ when it holds no current buffer.
LeaderAcquireFreeBuf ==
  /\ phase = "Running"
  /\ mode = "Parallel"
  /\ ~leaderDone
  /\ leaderCurBuf = 0
  /\ leaderWait \in {"None", "Woken"}
  /\ interrupt = "NONE"
  /\ ~qAborted
  /\ (pendingRow # 0 \/ nextRow <= NR)
  /\ \E b \in BufIds :
       /\ bufOwner[b] = "FreeQ"
       /\ bufOwner' = [bufOwner EXCEPT ![b] = "Leader"]
       /\ leaderCurBuf' = b
       /\ leaderWait' = "None"
  /\ UNCHANGED <<phase, mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderDone, pushCompleted, qAborted,
                 bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wState, wCurBuf, wSpill, leaderSpill, emitted, interrupt,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* Parallel mode: all NB buffers are in flight -> leader enters WaitFreeQ (backpressure).
LeaderBlockOnFullQ ==
  /\ phase = "Running"
  /\ mode = "Parallel"
  /\ ~leaderDone
  /\ leaderCurBuf = 0
  /\ leaderWait = "None"
  /\ interrupt = "NONE"
  /\ ~qAborted
  /\ (pendingRow # 0 \/ nextRow <= NR)
  /\ ~HasFreeBuf
  /\ leaderWait' = "WaitFreeQ"
  /\ UNCHANGED <<phase, mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderCurBuf, leaderDone, pushCompleted, qAborted,
                 bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wState, wCurBuf, wSpill, leaderSpill, emitted, interrupt,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* Parallel mode: leader packs either pendingRow (from boundary rollover) or nextRow into leaderCurBuf.
LeaderPackRow ==
  /\ phase = "Running"
  /\ mode = "Parallel"
  /\ ~leaderDone
  /\ leaderCurBuf # 0
  /\ leaderWait = "None"
  /\ interrupt = "NONE"
  /\ ~qAborted
  /\ (pendingRow # 0 \/ nextRow <= NR)
  /\ LET b == leaderCurBuf
         curB == bufBytes[b]
     IN
       IF pendingRow # 0 THEN
         LET r == pendingRow
             sz == pendingSize
             sp == pendingSpill
             isOver == (sz > BufCap)
         IN
           /\ pendingRow' = 0
           /\ pendingSize' = 0
           /\ pendingSpill' = FALSE
           /\ bufRows' = [bufRows EXCEPT ![b] = @ \cup {r}]
           /\ bufSpillRows' = [bufSpillRows EXCEPT ![b] = IF sp THEN @ \cup {r} ELSE @]
           /\ bufBytes' = [bufBytes EXCEPT ![b] = sz]
           /\ bufOversize' = [bufOversize EXCEPT ![b] = isOver]
           /\ IF isOver THEN
                /\ bufOwner' = [bufOwner EXCEPT ![b] = "WorkQ"]
                /\ leaderCurBuf' = 0
                /\ wState' = WakeAllWaitingWorkers(wState)
              ELSE
                UNCHANGED <<bufOwner, leaderCurBuf, wState>>
           /\ UNCHANGED <<nextRow>>
       ELSE
         \E sz \in {1, 2, BufCap + 1}, sp \in {FALSE, TRUE} :
           LET r == nextRow
               isOver == (sz > BufCap)
           IN
             /\ nextRow' = r + 1
             /\ IF isOver THEN
                  IF curB > 0 THEN
                    \* Partial buffer flushed first; carry oversize row in pendingRow (unless mutant drops it).
                    /\ bufOwner' = [bufOwner EXCEPT ![b] = "WorkQ"]
                    /\ leaderCurBuf' = 0
                    /\ wState' = WakeAllWaitingWorkers(wState)
                    /\ IF Mutant = "drop_spanning_row" THEN
                         \* dead-ok: mutant-only: `LeaderPackRow` `Mutant = "drop_spanning_row"` drop branches
                         UNCHANGED <<pendingRow, pendingSize, pendingSpill>>
                       ELSE
                         /\ pendingRow' = r
                         /\ pendingSize' = sz
                         /\ pendingSpill' = sp
                    /\ UNCHANGED <<bufRows, bufSpillRows, bufBytes, bufOversize>>
                  ELSE
                    \* Empty credit buffer: send self-contained oversize row immediately (unless mutant drops it).
                    /\ IF Mutant = "drop_spanning_row" THEN
                         \* dead-ok: mutant-only: `LeaderPackRow` `Mutant = "drop_spanning_row"` drop branches
                         UNCHANGED <<bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize,
                                     leaderCurBuf, wState>>
                       ELSE
                         /\ bufRows' = [bufRows EXCEPT ![b] = {r}]
                         /\ bufSpillRows' = [bufSpillRows EXCEPT ![b] = IF sp THEN {r} ELSE {}]
                         /\ bufBytes' = [bufBytes EXCEPT ![b] = sz]
                         /\ bufOversize' = [bufOversize EXCEPT ![b] = TRUE]
                         /\ bufOwner' = [bufOwner EXCEPT ![b] = "WorkQ"]
                         /\ leaderCurBuf' = 0
                         /\ wState' = WakeAllWaitingWorkers(wState)
                    /\ UNCHANGED <<pendingRow, pendingSize, pendingSpill>>
                ELSE IF curB + sz <= BufCap THEN
                  /\ bufRows' = [bufRows EXCEPT ![b] = @ \cup {r}]
                  /\ bufSpillRows' = [bufSpillRows EXCEPT ![b] = IF sp THEN @ \cup {r} ELSE @]
                  /\ bufBytes' = [bufBytes EXCEPT ![b] = curB + sz]
                  /\ UNCHANGED <<bufOwner, leaderCurBuf, wState>>
                  /\ UNCHANGED <<pendingRow, pendingSize, pendingSpill, bufOversize>>
                ELSE
                  \* Normal row overflows remaining space in non-empty buffer: flush b, carry r in pendingRow.
                  /\ bufOwner' = [bufOwner EXCEPT ![b] = "WorkQ"]
                  /\ leaderCurBuf' = 0
                  /\ wState' = WakeAllWaitingWorkers(wState)
                  /\ IF Mutant = "drop_spanning_row" THEN
                       \* dead-ok: mutant-only: `LeaderPackRow` `Mutant = "drop_spanning_row"` drop branches
                       UNCHANGED <<pendingRow, pendingSize, pendingSpill>>
                     ELSE
                       /\ pendingRow' = r
                       /\ pendingSize' = sz
                       /\ pendingSpill' = sp
                  /\ UNCHANGED <<bufRows, bufSpillRows, bufBytes, bufOversize>>
  /\ UNCHANGED <<phase, mode, promoTried, serialBytes, hasLimit1, leaderWait, leaderDone,
                 pushCompleted, qAborted, bufWorker, wCurBuf, wSpill, leaderSpill, emitted, interrupt,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* Leader finishes serial prefix (normal EOF): flush partial curBuf and call work_q.push_last().
LeaderFinishEOF ==
  /\ phase = "Running"
  /\ ~leaderDone
  /\ interrupt = "NONE"
  /\ ~qAborted
  /\ nextRow > NR
  /\ pendingRow = 0
  /\ leaderWait = "None"
  /\ leaderDone' = TRUE
  /\ IF mode = "Serial" THEN
       /\ phase' = "Draining"
       /\ UNCHANGED <<leaderCurBuf, pushCompleted, bufOwner, wState>>
     ELSE
       /\ IF leaderCurBuf # 0 THEN
            LET b == leaderCurBuf
            IN
              /\ bufOwner' = [bufOwner EXCEPT ![b] = IF bufRows[b] # {} THEN "WorkQ" ELSE "FreeQ"]
              /\ leaderCurBuf' = 0
          ELSE
            UNCHANGED <<bufOwner, leaderCurBuf>>
       /\ IF Mutant = "lost_eof" THEN
            \* dead-ok: mutant-only: `LeaderFinishEOF` `Mutant = "lost_eof"` branch
            UNCHANGED <<pushCompleted, wState>>
          ELSE
            /\ pushCompleted' = TRUE
            /\ wState' = WakeAllWaitingWorkers(wState)
       /\ phase' = "Draining"
  /\ UNCHANGED <<mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderWait, qAborted, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wCurBuf, wSpill, leaderSpill, emitted, interrupt,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* Leader observes interrupt/abort (from worker error, LIMIT, or cancel) and exits producer loop.
LeaderObserveAbort ==
  /\ phase = "Running"
  /\ ~leaderDone
  /\ (interrupt # "NONE" \/ qAborted)
  /\ leaderWait \in {"None", "Woken"}
  /\ leaderDone' = TRUE
  /\ leaderWait' = "None"
  /\ IF mode = "Parallel" THEN
       /\ qAborted' = TRUE
       /\ wState' = WakeAllWaitingWorkers(wState)
       /\ phase' = "Draining"
     ELSE
       /\ phase' = "Draining"
       /\ UNCHANGED <<qAborted, wState>>
  /\ UNCHANGED <<mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderCurBuf, pushCompleted,
                 bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wCurBuf, wSpill, leaderSpill, emitted, interrupt,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* External user cancel or leader-side serial prefix error (e.g. NL scan error / OOM).
LeaderErrorOrCancel ==
  /\ phase = "Running"
  /\ ~leaderDone
  /\ interrupt = "NONE"
  /\ \E kind \in {"ERROR", "CANCEL"} :
       /\ interrupt' = kind
       /\ IF mode = "Parallel" THEN
            /\ qAborted' = TRUE
            /\ wState' = WakeAllWaitingWorkers(wState)
            /\ leaderWait' = WakeLeaderIfWaiting(leaderWait)
          ELSE
            UNCHANGED <<qAborted, wState, leaderWait>>
  /\ UNCHANGED <<phase, mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderCurBuf, leaderDone, pushCompleted,
                 bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wCurBuf, wSpill, leaderSpill, emitted,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* Worker pops one full buffer from WorkQ (atomic sequence CAS prevents double consume).
WorkerPopBuf(w) ==
  /\ phase \in {"Running", "Draining"}
  /\ mode = "Parallel"
  /\ wState[w] \in {"Running", "Woken"}
  /\ wCurBuf[w] = 0
  /\ interrupt = "NONE"
  /\ ~qAborted
  /\ \E b \in BufIds :
       IF bufOwner[b] = "WorkQ" THEN
         /\ bufOwner' = [bufOwner EXCEPT ![b] = "Worker"]
         /\ bufWorker' = [bufWorker EXCEPT ![b] = w]
         /\ wCurBuf' = [wCurBuf EXCEPT ![w] = b]
         /\ wState' = [wState EXCEPT ![w] = "Running"]
         /\ UNCHANGED <<dupBufConsume>>
       ELSE
         \* Mutant "dup_buffer_consume": steals/duplicates a buffer another worker already popped!
         /\ Mutant = "dup_buffer_consume"
         /\ bufOwner[b] = "Worker"
         /\ bufWorker[b] # w
         \* dead-ok: mutant-only: `WorkerPopBuf` `Mutant = "dup_buffer_consume"` duplicate-claim branch
         /\ dupBufConsume' = TRUE
         /\ wCurBuf' = [wCurBuf EXCEPT ![w] = b]
         /\ wState' = [wState EXCEPT ![w] = "Running"]
         /\ UNCHANGED <<bufOwner, bufWorker>>
  /\ UNCHANGED <<phase, mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderCurBuf, leaderWait, leaderDone, pushCompleted, qAborted,
                 bufRows, bufSpillRows, bufBytes, bufOversize, wSpill, leaderSpill, emitted, interrupt,
                 dupRowEmit, leakedResource>>

\* Worker sleeps on empty WorkQ when neither EOF nor abort has been signaled.
WorkerBlockOnEmptyQ(w) ==
  /\ phase \in {"Running", "Draining"}
  /\ mode = "Parallel"
  /\ wState[w] = "Running"
  /\ wCurBuf[w] = 0
  /\ interrupt = "NONE"
  /\ ~qAborted
  /\ ~pushCompleted
  /\ ~HasWorkBuf
  /\ wState' = [wState EXCEPT ![w] = "WaitWorkQ"]
  /\ UNCHANGED <<phase, mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderCurBuf, leaderWait, leaderDone, pushCompleted, qAborted,
                 bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wCurBuf, wSpill, leaderSpill, emitted, interrupt,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* Worker unpacks all rows in its buffer, probes shared HT[0], emits/spills, frees oversize, returns buffer to FreeQ.
WorkerProcessBuf(w) ==
  /\ phase \in {"Running", "Draining"}
  /\ mode = "Parallel"
  /\ wState[w] = "Running"
  /\ wCurBuf[w] # 0
  /\ LET b == wCurBuf[w]
         rows == bufRows[b]
         spRows == bufSpillRows[b]
         resRows == rows \ spRows
     IN
       /\ wCurBuf' = [wCurBuf EXCEPT ![w] = 0]
       /\ IF interrupt # "NONE" \/ qAborted THEN
            /\ bufRows' = [bufRows EXCEPT ![b] = {}]
            /\ bufSpillRows' = [bufSpillRows EXCEPT ![b] = {}]
            /\ bufBytes' = [bufBytes EXCEPT ![b] = 0]
            /\ bufOversize' = [bufOversize EXCEPT ![b] = FALSE]
            /\ bufWorker' = [bufWorker EXCEPT ![b] = 0]
            /\ bufOwner' = [bufOwner EXCEPT ![b] = "FreeQ"]
            /\ leaderWait' = WakeLeaderIfWaiting(leaderWait)
            /\ UNCHANGED <<wSpill, emitted, dupRowEmit, interrupt, qAborted, wState>>
          ELSE
            /\ IF hasLimit1 /\ resRows # {} /\ (emitted # {} \/ Cardinality(resRows) > 1) THEN
                 \* The rows draw their output numbers from one shared counter. The row that draws the
                 \* last number of the quota is written; the first row that draws a number beyond it is
                 \* skipped and raises the interrupt. This buffer holds such a row.
                 \E pick \in resRows :
                   /\ dupRowEmit' = dupRowEmit
                   /\ emitted' = IF emitted = {} THEN {pick} ELSE emitted
                   /\ interrupt' = "LIMIT"
                   /\ qAborted' = TRUE
                   /\ wState' = WakeAllWaitingWorkers(wState)
                   /\ leaderWait' = IF Mutant = "full_queue_abort_no_wake"
                                    THEN leaderWait
                                    ELSE WakeLeaderIfWaiting(leaderWait)
                   /\ bufRows' = [bufRows EXCEPT ![b] = {}]
                   /\ bufSpillRows' = [bufSpillRows EXCEPT ![b] = {}]
                   /\ bufBytes' = [bufBytes EXCEPT ![b] = 0]
                   /\ bufOversize' = [bufOversize EXCEPT ![b] = FALSE]
                   /\ bufWorker' = [bufWorker EXCEPT ![b] = 0]
                   /\ bufOwner' = [bufOwner EXCEPT ![b] = IF Mutant = "full_queue_abort_no_wake" THEN "Freed" ELSE "FreeQ"]
                   /\ UNCHANGED <<wSpill>>
               ELSE
                 /\ dupRowEmit' = (dupRowEmit \/ ((resRows \cap emitted) # {}))
                 /\ emitted' = emitted \cup resRows
                 /\ wSpill' = [wSpill EXCEPT ![w] = @ \cup spRows]
                 /\ bufRows' = [bufRows EXCEPT ![b] = {}]
                 /\ bufSpillRows' = [bufSpillRows EXCEPT ![b] = {}]
                 /\ bufBytes' = [bufBytes EXCEPT ![b] = 0]
                 /\ bufOversize' = [bufOversize EXCEPT ![b] = FALSE]
                 /\ bufWorker' = [bufWorker EXCEPT ![b] = 0]
                 /\ bufOwner' = [bufOwner EXCEPT ![b] = "FreeQ"]
                 /\ leaderWait' = WakeLeaderIfWaiting(leaderWait)
                 /\ UNCHANGED <<interrupt, qAborted, wState>>
  /\ UNCHANGED <<phase, mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderCurBuf, leaderDone, pushCompleted, leaderSpill,
                 dupBufConsume, leakedResource>>

\* Worker hits runtime error while processing a buffer.
WorkerError(w) ==
  /\ phase \in {"Running", "Draining"}
  /\ mode = "Parallel"
  /\ wState[w] = "Running"
  /\ interrupt = "NONE"
  /\ ~qAborted
  /\ wCurBuf[w] # 0
  /\ LET b == wCurBuf[w]
         wsDone == [wState EXCEPT ![w] = "Done"]
     IN
       /\ wState' = IF Mutant = "worker_error_swallowed"
                    THEN wsDone
                    ELSE WakeAllWaitingWorkers(wsDone)
       /\ wCurBuf' = [wCurBuf EXCEPT ![w] = 0]
       /\ bufWorker' = [bufWorker EXCEPT ![b] = 0]
       /\ IF Mutant = "worker_error_swallowed" THEN
            \* dead-ok: mutant-only: `WorkerError` `Mutant = "worker_error_swallowed"` silent-exit branch
            /\ bufOwner' = [bufOwner EXCEPT ![b] = "Freed"]
            /\ UNCHANGED <<interrupt, qAborted, leaderWait>>
          ELSE
            /\ interrupt' = "ERROR"
            /\ qAborted' = TRUE
            /\ bufOwner' = [bufOwner EXCEPT ![b] = "Freed"]
            /\ leaderWait' = IF Mutant = "full_queue_abort_no_wake"
                             THEN leaderWait
                             ELSE WakeLeaderIfWaiting(leaderWait)
  /\ UNCHANGED <<phase, mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderCurBuf, leaderDone, pushCompleted,
                 bufRows, bufSpillRows, bufBytes, bufOversize, wSpill, leaderSpill, emitted,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* Worker exits cleanly when WorkQ is empty after EOF (pushCompleted) or on abort/interrupt.
WorkerExit(w) ==
  /\ phase \in {"Running", "Draining"}
  /\ mode = "Parallel"
  /\ wState[w] \in {"Running", "Woken"}
  /\ wCurBuf[w] = 0
  /\ (interrupt # "NONE" \/ qAborted \/ (pushCompleted /\ ~HasWorkBuf))
  /\ wState' = [wState EXCEPT ![w] = "Done"]
  /\ UNCHANGED <<phase, mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderCurBuf, leaderWait, leaderDone, pushCompleted, qAborted,
                 bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wCurBuf, wSpill, leaderSpill, emitted, interrupt,
                 dupBufConsume, dupRowEmit, leakedResource>>

\* Leader joins all workers (in Parallel mode), frees pool buffers, merges wSpill[*], enters Phase2 or Teardown.
LeaderJoinAndMerge ==
  /\ phase = "Draining"
  /\ leaderDone
  /\ (mode = "Serial" \/ AllWorkersDone)
  /\ IF mode = "Parallel" THEN
       LET allWSpill == UNION { wSpill[w] : w \in Workers }
       IN
         /\ wSpill' = EmptyWSpill
         /\ IF interrupt # "NONE" THEN
              /\ IF Mutant = "leak_on_abort" THEN
                   \* dead-ok: mutant-only: `LeaderJoinAndMerge` `Mutant = "leak_on_abort"` resource-leak branch
                   /\ leakedResource' = TRUE
                   /\ UNCHANGED <<bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker, leaderCurBuf>>
                 ELSE
                   /\ bufOwner' = [b \in BufIds |-> "Freed"]
                   /\ bufRows' = [b \in BufIds |-> {}]
                   /\ bufSpillRows' = [b \in BufIds |-> {}]
                   /\ bufBytes' = [b \in BufIds |-> 0]
                   /\ bufOversize' = [b \in BufIds |-> FALSE]
                   /\ bufWorker' = [b \in BufIds |-> 0]
                   /\ leaderCurBuf' = 0
                   /\ UNCHANGED <<leakedResource>>
              /\ phase' = "Teardown"
              /\ UNCHANGED <<leaderSpill>>
            ELSE
              /\ bufOwner' = [b \in BufIds |-> "Freed"]
              /\ bufRows' = [b \in BufIds |-> {}]
              /\ bufSpillRows' = [b \in BufIds |-> {}]
              /\ bufBytes' = [b \in BufIds |-> 0]
              /\ bufOversize' = [b \in BufIds |-> FALSE]
              /\ bufWorker' = [b \in BufIds |-> 0]
              /\ leaderCurBuf' = 0
              /\ leaderSpill' = leaderSpill \cup allWSpill
              /\ phase' = IF (leaderSpill \cup allWSpill) # {} THEN "Phase2" ELSE "Teardown"
              /\ UNCHANGED <<leakedResource>>
     ELSE
       /\ phase' = IF interrupt = "NONE" /\ leaderSpill # {} THEN "Phase2" ELSE "Teardown"
       /\ UNCHANGED <<bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                      leaderCurBuf, wSpill, leaderSpill, leakedResource>>
  /\ UNCHANGED <<mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderWait, leaderDone, pushCompleted, qAborted, wState, wCurBuf,
                 emitted, interrupt, dupBufConsume, dupRowEmit>>

\* Leader drains merged spill rows (pre-promotion serial + post-promotion worker spills) in Phase 2.
LeaderPhase2Drain ==
  /\ phase = "Phase2"
  /\ IF interrupt # "NONE" \/ leaderSpill = {} THEN
       \* dead-ok: defensive guard in `LeaderPhase2Drain`: `LeaderJoinAndMerge` only enters `"Phase2"` when `interrupt = "NONE" /\ leade...
       /\ phase' = "Teardown"
       /\ UNCHANGED <<leaderSpill, emitted, dupRowEmit, interrupt>>
     ELSE
       \E r \in leaderSpill :
         /\ leaderSpill' = leaderSpill \ {r}
         /\ IF hasLimit1 /\ emitted # {} THEN
              UNCHANGED <<emitted, dupRowEmit>>
            ELSE
              /\ dupRowEmit' = (dupRowEmit \/ (r \in emitted))
              /\ emitted' = emitted \cup {r}
         /\ interrupt' = IF hasLimit1 THEN "LIMIT" ELSE interrupt
         /\ phase' = IF hasLimit1 \/ (leaderSpill \ {r}) = {} THEN "Teardown" ELSE "Phase2"
  /\ UNCHANGED <<mode, promoTried, serialBytes, nextRow, pendingRow, pendingSize, pendingSpill,
                 hasLimit1, leaderCurBuf, leaderWait, leaderDone, pushCompleted, qAborted,
                 bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wState, wCurBuf, wSpill, dupBufConsume, leakedResource>>

LeaderTeardown ==
  /\ phase = "Teardown"
  /\ leaderSpill' = {}
  /\ wSpill' = EmptyWSpill
  /\ pendingRow' = 0
  /\ pendingSize' = 0
  /\ pendingSpill' = FALSE
  /\ phase' = "Done"
  /\ UNCHANGED <<mode, promoTried, serialBytes, nextRow, hasLimit1, leaderCurBuf, leaderWait, leaderDone,
                 pushCompleted, qAborted, bufOwner, bufRows, bufSpillRows, bufBytes, bufOversize, bufWorker,
                 wState, wCurBuf, emitted, interrupt, dupBufConsume, dupRowEmit, leakedResource>>

DoneStutter ==
  /\ phase = "Done"
  /\ UNCHANGED vars

Next ==
  \/ StartRun
  \/ LeaderSerialRow
  \/ LeaderPromoteSuccess
  \/ LeaderPromoteFail
  \/ LeaderAcquireFreeBuf
  \/ LeaderBlockOnFullQ
  \/ LeaderPackRow
  \/ LeaderFinishEOF
  \/ LeaderObserveAbort
  \/ LeaderErrorOrCancel
  \/ \E w \in Workers : WorkerPopBuf(w)
  \/ \E w \in Workers : WorkerBlockOnEmptyQ(w)
  \/ \E w \in Workers : WorkerProcessBuf(w)
  \/ \E w \in Workers : WorkerError(w)
  \/ \E w \in Workers : WorkerExit(w)
  \/ LeaderJoinAndMerge
  \/ LeaderPhase2Drain
  \/ LeaderTeardown
  \/ DoneStutter

\* Fairness on progress actions only (never on fault actions LeaderErrorOrCancel / WorkerError).
Fairness ==
  /\ WF_vars(StartRun)
  /\ WF_vars(LeaderSerialRow)
  /\ WF_vars(LeaderPromoteSuccess)
  /\ WF_vars(LeaderAcquireFreeBuf)
  /\ WF_vars(LeaderPackRow)
  /\ WF_vars(LeaderFinishEOF)
  /\ WF_vars(LeaderObserveAbort)
  /\ \A w \in Workers : WF_vars(WorkerPopBuf(w))
  /\ \A w \in Workers : WF_vars(WorkerProcessBuf(w))
  /\ \A w \in Workers : WF_vars(WorkerExit(w))
  /\ WF_vars(LeaderJoinAndMerge)
  /\ WF_vars(LeaderPhase2Drain)
  /\ WF_vars(LeaderTeardown)

Spec == Init /\ [][Next]_vars /\ Fairness

\* ============================================================================
\* Safety Properties (Claims C1, C5, C6, C7)
\* ============================================================================

TypeOK ==
  /\ phase \in {"Init", "Running", "Draining", "Phase2", "Teardown", "Done"}
  /\ mode \in {"Serial", "Parallel"}
  /\ promoTried \in BOOLEAN
  /\ serialBytes \in 0..Threshold
  /\ nextRow \in 1..(NR + 1)
  /\ pendingRow \in 0..NR
  /\ pendingSize \in 0..(BufCap + 1)
  /\ pendingSpill \in BOOLEAN
  /\ hasLimit1 \in BOOLEAN
  /\ leaderCurBuf \in 0..NB
  /\ leaderWait \in {"None", "WaitFreeQ", "Woken"}
  /\ leaderDone \in BOOLEAN
  /\ pushCompleted \in BOOLEAN
  /\ qAborted \in BOOLEAN
  /\ bufOwner \in [BufIds -> {"FreeQ", "Leader", "WorkQ", "Worker", "Freed"}]
  /\ bufRows \in [BufIds -> SUBSET RowIds]
  /\ bufSpillRows \in [BufIds -> SUBSET RowIds]
  /\ bufBytes \in [BufIds -> 0..(BufCap + 1)]
  /\ bufOversize \in [BufIds -> BOOLEAN]
  /\ bufWorker \in [BufIds -> (Workers \cup {0})]
  /\ wState \in [Workers -> {"Idle", "Running", "WaitWorkQ", "Woken", "Done"}]
  /\ wCurBuf \in [Workers -> 0..NB]
  /\ wSpill \in [Workers -> SUBSET RowIds]
  /\ leaderSpill \in SUBSET RowIds
  /\ emitted \in SUBSET RowIds
  /\ interrupt \in {"NONE", "LIMIT", "ERROR", "CANCEL"}
  /\ dupBufConsume \in BOOLEAN
  /\ dupRowEmit \in BOOLEAN
  /\ leakedResource \in BOOLEAN

NoDupBufferConsume ==
  /\ ~dupBufConsume
  /\ ~dupRowEmit

ExchangeResultExact ==
  /\ (phase = "Done" /\ interrupt = "NONE") => (emitted = RowIds)
  /\ (phase = "Done" /\ hasLimit1 /\ interrupt = "LIMIT") => (Cardinality(emitted) = 1)
  /\ hasLimit1 => (Cardinality(emitted) <= 1)

PoolBounded ==
  /\ \A b \in BufIds :
       /\ bufSpillRows[b] \subseteq bufRows[b]
       /\ (~bufOversize[b]) => (bufBytes[b] <= BufCap)
       /\ bufOversize[b] => (Cardinality(bufRows[b]) <= 1)

CleanPoolTeardown ==
  /\ ~leakedResource
  /\ (phase = "Done") =>
       /\ \A b \in BufIds : bufOwner[b] = "Freed" /\ ~bufOversize[b] /\ bufRows[b] = {}
       /\ leaderCurBuf = 0
       /\ leaderSpill = {}
       /\ \A w \in Workers : wSpill[w] = {} /\ wCurBuf[w] = 0 /\ (mode = "Parallel" => wState[w] = "Done")

ErrorHonored ==
  (phase = "Done" /\ qAborted) => (interrupt # "NONE")

\* Liveness (C6): every execution reaches Done without deadlock or livelock.
ExchangeFinishes == <>(phase = "Done")

\* ============================================================================
\* Inductive Invariant (Apalache)
\* ============================================================================

AllBufRows == UNION { bufRows[b] : b \in BufIds }
AllWSpillRows == UNION { wSpill[w] : w \in Workers }
PendingSet == IF pendingRow = 0 THEN {} ELSE {pendingRow}
ProducedRows == { r \in RowIds : r < nextRow }

InvPhaseMode ==
  /\ (phase = "Init") =>
       /\ mode = "Serial" /\ ~promoTried /\ serialBytes = 0 /\ nextRow = 1
       /\ pendingRow = 0 /\ pendingSize = 0 /\ ~pendingSpill
       /\ leaderCurBuf = 0 /\ leaderWait = "None" /\ ~leaderDone
       /\ ~pushCompleted /\ ~qAborted /\ interrupt = "NONE"
       /\ emitted = {} /\ leaderSpill = {}
       /\ \A b \in BufIds : bufOwner[b] = "Freed" /\ bufRows[b] = {} /\ bufSpillRows[b] = {}
                            /\ bufBytes[b] = 0 /\ ~bufOversize[b] /\ bufWorker[b] = 0
       /\ \A w \in Workers : wState[w] = "Idle" /\ wCurBuf[w] = 0 /\ wSpill[w] = {}
  /\ (mode = "Serial") =>
       /\ pendingRow = 0 /\ pendingSize = 0 /\ ~pendingSpill
       /\ leaderCurBuf = 0 /\ leaderWait = "None" /\ ~pushCompleted /\ ~qAborted
       /\ \A b \in BufIds : bufOwner[b] = "Freed" /\ bufRows[b] = {} /\ bufSpillRows[b] = {}
                            /\ bufBytes[b] = 0 /\ ~bufOversize[b] /\ bufWorker[b] = 0
       /\ \A w \in Workers : wState[w] = "Idle" /\ wCurBuf[w] = 0 /\ wSpill[w] = {}
  /\ (mode = "Parallel") => promoTried /\ serialBytes = Threshold /\ (\A w \in Workers : wState[w] # "Idle")
  /\ (mode = "Parallel" /\ interrupt = "NONE") =>
       /\ \A w \in Workers : (wState[w] = "Done") => (pushCompleted /\ ~HasWorkBuf)
       /\ (phase \in {"Running", "Draining"}) => (\A b \in BufIds : bufOwner[b] # "Freed")
  /\ (phase \in {"Draining", "Phase2", "Teardown", "Done"}) => leaderDone
  /\ (phase \in {"Phase2", "Teardown", "Done"} /\ mode = "Parallel") =>
       /\ AllWorkersDone
       /\ leaderCurBuf = 0
       /\ \A w \in Workers : wSpill[w] = {} /\ wCurBuf[w] = 0
       /\ \A b \in BufIds : bufOwner[b] = "Freed" /\ bufRows[b] = {} /\ bufSpillRows[b] = {}
                            /\ bufBytes[b] = 0 /\ ~bufOversize[b] /\ bufWorker[b] = 0
  /\ (phase = "Phase2") => (interrupt = "NONE" \/ hasLimit1)
  /\ (phase = "Teardown" /\ interrupt = "NONE") => (leaderSpill = {})
  /\ (phase = "Draining" /\ mode = "Parallel" /\ interrupt = "NONE") =>
       (pushCompleted /\ leaderCurBuf = 0 /\ pendingRow = 0 /\ nextRow > NR
        /\ (AllWorkersDone => AllBufRows = {}))
  /\ (hasLimit1 /\ interrupt = "NONE") => (Cardinality(emitted) <= 1)
  /\ (hasLimit1 /\ interrupt = "NONE" /\ mode = "Serial") => (emitted = {})
  /\ (phase = "Done") => (leaderSpill = {} /\ pendingRow = 0)
  /\ (~leaderDone /\ interrupt = "NONE") => ~pushCompleted
  /\ (qAborted => (mode = "Parallel" /\ interrupt # "NONE"))
  /\ (interrupt = "LIMIT" => hasLimit1 /\ Cardinality(emitted) = 1)
  /\ (pushCompleted /\ mode = "Parallel") => (leaderDone /\ pendingRow = 0 /\ nextRow > NR /\ leaderCurBuf = 0)

InvBufOwnership ==
  /\ (leaderCurBuf # 0) => (mode = "Parallel" /\ bufOwner[leaderCurBuf] = "Leader")
  /\ \A b \in BufIds :
       /\ (bufOwner[b] = "Leader") <=> (leaderCurBuf = b)
       /\ (bufOwner[b] = "FreeQ") => (bufRows[b] = {} /\ bufSpillRows[b] = {} /\ bufBytes[b] = 0 /\ ~bufOversize[b] /\ bufWorker[b] = 0)
       /\ (bufOwner[b] = "Freed") =>
            (interrupt # "NONE" \/ (bufRows[b] = {} /\ bufSpillRows[b] = {} /\ bufBytes[b] = 0 /\ ~bufOversize[b]))
       /\ (bufOwner[b] = "Freed") => bufWorker[b] = 0
       /\ (bufOwner[b] = "WorkQ") => (bufWorker[b] = 0 /\ bufRows[b] # {})
       /\ (bufOwner[b] = "Worker") => (bufWorker[b] \in Workers /\ wCurBuf[bufWorker[b]] = b /\ wState[bufWorker[b]] = "Running")
       /\ (bufOwner[b] = "Leader") => ((bufBytes[b] = 0) <=> (bufRows[b] = {})) /\ ~bufOversize[b] /\ bufWorker[b] = 0
  /\ \A w \in Workers :
       /\ (wCurBuf[w] # 0) => (bufOwner[wCurBuf[w]] = "Worker" /\ bufWorker[wCurBuf[w]] = w /\ wState[w] = "Running")
       /\ (wState[w] \in {"Idle", "WaitWorkQ", "Woken", "Done"}) => (wCurBuf[w] = 0)
  /\ \A b1, b2 \in BufIds : (b1 # b2) => ((bufRows[b1] \cap bufRows[b2]) = {})
  /\ \A w1, w2 \in Workers : (w1 # w2) => ((wSpill[w1] \cap wSpill[w2]) = {})
  /\ (pendingRow # 0) => (pendingSize \in 1..(BufCap + 1) /\ pendingRow < nextRow
                          /\ (leaderCurBuf # 0 => bufBytes[leaderCurBuf] = 0))

InvRowConservation ==
  /\ (interrupt = "NONE") =>
       /\ emitted \subseteq ProducedRows
       /\ leaderSpill \subseteq ProducedRows
       /\ AllWSpillRows \subseteq ProducedRows
       /\ AllBufRows \subseteq ProducedRows
       /\ PendingSet \subseteq ProducedRows
       /\ (emitted \cap leaderSpill) = {}
       /\ (emitted \cap AllWSpillRows) = {}
       /\ (emitted \cap AllBufRows) = {}
       /\ (emitted \cap PendingSet) = {}
       /\ (leaderSpill \cap AllWSpillRows) = {}
       /\ (leaderSpill \cap AllBufRows) = {}
       /\ (leaderSpill \cap PendingSet) = {}
       /\ (AllWSpillRows \cap AllBufRows) = {}
       /\ (AllWSpillRows \cap PendingSet) = {}
       /\ (AllBufRows \cap PendingSet) = {}
       /\ (emitted \cup leaderSpill \cup AllWSpillRows \cup AllBufRows \cup PendingSet) = ProducedRows
       /\ (phase \in {"Draining", "Phase2", "Teardown", "Done"}) => (nextRow > NR /\ pendingRow = 0)

ExchangeIndInv ==
  /\ TypeOK
  /\ NoDupBufferConsume
  /\ ExchangeResultExact
  /\ PoolBounded
  /\ CleanPoolTeardown
  /\ ErrorHonored
  /\ InvPhaseMode
  /\ InvBufOwnership
  /\ InvRowConservation

CInit ==
  /\ Workers = {1, 2}
  /\ NR = 4
  /\ NB = 2
  /\ BufCap = 2
  /\ Threshold = 1
  /\ Mutant = "none"

\* Witnesses (each expected violated in its witness cfg; directly observable from protocol state)
NotFullQueueWake == ~(mode = "Parallel" /\ leaderWait = "Woken")
NotOversizeSent == ~(\E b \in BufIds : bufOversize[b])
NotBoundaryRollover == ~(pendingRow # 0)
NotParallelSpill == ~(\E w \in Workers : wSpill[w] # {})
NotReserveFailed == ~(mode = "Serial" /\ promoTried /\ nextRow <= NR)

=============================================================================
