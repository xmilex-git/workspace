------------------------- MODULE BatchMemoCodeTrace -------------------------
(***************************************************************************)
(* Trace validation of BatchMemoCode against TLATRACE logs recorded on the *)
(* instrumented optdebug build of PR #8627 HEAD 772b4695b3.                *)
(*                                                                         *)
(* - witness-trace-clean:    real s5cl run accepted by Mode = "fixed"      *)
(* - witness-trace-bug-code: real s5c  run (12 rows!) accepted by          *)
(*                           Mode = "code", confirming model fidelity      *)
(* - reject-bug-on-fixed:    real s5c  run rejected by Mode = "fixed"      *)
(* - reject-corrupt:         forged TraceClean (cnt=2) rejected by         *)
(*                           Mode = "code"                                 *)
(***************************************************************************)
EXTENDS Integers, Sequences, BatchMemoCodeTraceData

CONSTANTS N, K, F, Cap, Mode, Mutant, TraceId

VARIABLES key, fan, next, cur, curPos, phase, heldCnt, heldOuter, heldFirst,
          heldLast, heldNoPut, groupHeld, groupLive, taint, seen, closePending,
          closeNow, early, flush, skip, replayIdx, replayPut, memoCnt, hits,
          emitted, lastOut, badOrder,
          tIdx, pendingPut, pendingEmit, pendingKey, pendingVia

modelVars == <<key, fan, next, cur, curPos, phase, heldCnt, heldOuter, heldFirst,
               heldLast, heldNoPut, groupHeld, groupLive, taint, seen, closePending,
               closeNow, early, flush, skip, replayIdx, replayPut, memoCnt, hits,
               emitted, lastOut, badOrder>>

M == INSTANCE BatchMemoCode WITH
       N <- N, K <- K, F <- F, Cap <- Cap, Mode <- Mode, Mutant <- Mutant

InitKeys ==
  IF TraceId = "bug" THEN <<1, 1, 2, 2, 3, 3, 1, 2, 3, 1>> ELSE <<1, 2, 3, 1, 2>>

CorruptClean ==
  [TraceClean EXCEPT ![9] = [a |-> "MemoPut", p |-> "s", key |-> 1, replaying |-> 1, cnt |-> 2]]

Trace ==
  IF TraceId = "bug" THEN TraceBug
  ELSE IF TraceId = "clean" THEN TraceClean
  ELSE CorruptClean

TraceInit ==
  /\ key = InitKeys
  /\ fan = [k \in 1..K |-> 1]
  /\ next = 1 /\ cur = 0 /\ curPos = 0 /\ phase = "arrive"
  /\ heldCnt = 0
  /\ heldOuter = [i \in 1..(N * F) |-> 0]
  /\ heldFirst = [i \in 1..(N * F) |-> FALSE]
  /\ heldLast = [i \in 1..(N * F) |-> FALSE]
  /\ heldNoPut = [i \in 1..(N * F) |-> FALSE]
  /\ groupHeld = 0 /\ groupLive = FALSE /\ taint = FALSE
  /\ seen = {} /\ closePending = FALSE /\ closeNow = FALSE
  /\ early = FALSE /\ flush = FALSE /\ skip = FALSE
  /\ replayIdx = 0 /\ replayPut = FALSE
  /\ memoCnt = [k \in 1..K |-> 0]
  /\ hits = {} /\ emitted = [o \in 1..N |-> 0]
  /\ lastOut = 0 /\ badOrder = FALSE
  /\ tIdx = 1
  /\ pendingPut = 0
  /\ pendingEmit = 0
  /\ pendingKey = 0
  /\ pendingVia = "none"

ClearPending == pendingPut = 0 /\ pendingEmit = 0

StepEvent ==
  /\ tIdx <= Len(Trace)
  /\ LET e == Trace[tIdx]
     IN \/ /\ e.a = "OuterCheck"
           /\ ClearPending
           /\ M!Arrive
           /\ e.key = key[cur']
           /\ e.nrows = heldCnt'
           /\ (e.early = 1) = early'
           /\ (e.close_now = 1) = closeNow'
           /\ UNCHANGED <<pendingPut, pendingEmit, pendingKey, pendingVia>>
        \/ /\ e.a = "MemoLookup" /\ e.hit = 0
           /\ ClearPending
           /\ M!MemoMiss
           /\ e.key = key[cur]
           /\ UNCHANGED <<pendingPut, pendingEmit, pendingKey, pendingVia>>
        \/ /\ e.a = "MemoLookup" /\ e.hit = 1
           /\ ClearPending
           /\ e.key = key[cur]
           /\ LET cnt == memoCnt[key[cur]] * fan[key[cur]]
              IN /\ M!MemoHit
                 /\ pendingPut' = 0
                 /\ pendingEmit' = cnt
                 /\ pendingKey' = e.key
                 /\ pendingVia' = "memo"
        \/ /\ e.a = "SqHold"
           /\ ClearPending
           /\ M!ScanHold
           /\ e.key = key[cur]
           /\ e.nrows = heldCnt'
           /\ (e.pending = 1) = closePending'
           /\ (e.close_now = 1) = closeNow'
           /\ UNCHANGED <<pendingPut, pendingEmit, pendingKey, pendingVia>>
        \/ /\ e.a = "OuterEnd"
           /\ ClearPending
           /\ M!ScanEnd
           /\ e.key = key[cur]
           /\ e.held = groupHeld
           /\ (e.close_now = 1) = closeNow'
           /\ UNCHANGED <<pendingPut, pendingEmit, pendingKey, pendingVia>>
        \/ /\ e.a = "ReplayBegin"
           /\ ClearPending
           /\ M!ReplayBegin
           /\ e.nrows = heldCnt
           /\ (e.flush = 1) = flush'
           /\ (e.early = 1) = early
           /\ UNCHANGED <<pendingPut, pendingEmit, pendingKey, pendingVia>>
        \/ /\ e.a = "ReplayRow"
           /\ ClearPending
           /\ M!ReplayStep
           /\ e.key = key[heldOuter[replayIdx']]
           /\ e.idx = replayIdx' - 1
           /\ (e.kf = 1) = heldFirst[replayIdx']
           /\ (e.kl = 1) = heldLast[replayIdx']
           /\ (e.put = 1) = replayPut'
           /\ pendingPut' = IF replayPut' THEN 1 ELSE 0
           /\ pendingEmit' = 1
           /\ pendingKey' = e.key
           /\ pendingVia' = "replay"
        \/ /\ e.a = "ReplayEnd"
           /\ ClearPending
           /\ M!ReplayEnd
           /\ (IF flush THEN TRUE ELSE e.key = key[cur] /\ (e.bk_found = 1) = (memoCnt[key[cur]] > 0))
           /\ (e.flush = 1) = flush
           /\ (e.early = 1) = early
           /\ (e.skip > 0) = skip'
           /\ UNCHANGED <<pendingPut, pendingEmit, pendingKey, pendingVia>>
        \/ /\ e.a = "SqSkip"
           /\ ClearPending
           /\ M!ScanLive
           /\ e.key = key[cur]
           /\ (e.live = 1) = groupLive'
           /\ (e.skip > 0) = skip'
           /\ pendingPut' = IF ~taint THEN 1 ELSE 0
           /\ pendingEmit' = 1
           /\ pendingKey' = e.key
           /\ pendingVia' = "live"
        \/ /\ e.a = "MemoPut"
           /\ pendingPut = 1
           /\ e.key = pendingKey
           /\ (e.replaying = 1) = (pendingVia = "replay")
           /\ e.cnt = memoCnt[e.key]
           /\ pendingPut' = 0
           /\ UNCHANGED <<modelVars, pendingEmit, pendingKey, pendingVia>>
        \/ /\ e.a = "Emit"
           /\ pendingPut = 0
           /\ pendingEmit > 0
           /\ e.key = pendingKey
           /\ e.via = pendingVia
           /\ pendingEmit' = pendingEmit - 1
           /\ UNCHANGED <<modelVars, pendingPut, pendingKey, pendingVia>>
  /\ tIdx' = tIdx + 1

TraceDoneStutter ==
  /\ tIdx > Len(Trace) /\ ClearPending
  /\ UNCHANGED <<modelVars, tIdx, pendingPut, pendingEmit, pendingKey, pendingVia>>

TraceNext == StepEvent \/ TraceDoneStutter
TraceSpec == TraceInit /\ [][TraceNext]_<<modelVars, tIdx, pendingPut, pendingEmit, pendingKey, pendingVia>>

\* Witness property: violated iff the entire recorded trace is accepted cleanly.
TraceNotDone == ~(tIdx > Len(Trace) /\ ClearPending)
=============================================================================
