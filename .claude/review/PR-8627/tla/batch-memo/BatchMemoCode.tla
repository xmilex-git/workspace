--------------------------- MODULE BatchMemoCode ---------------------------
(***************************************************************************)
(* Code-faithful model of QEXEC_SQ_BATCH + memoize_storage in PR #8627     *)
(* (src/query/query_executor.c:13203-13386, 13510-13649, 14132-14360 and   *)
(* src/query/memoize.cpp:610-800, HEAD 772b4695b3).                        *)
(*                                                                         *)
(* Unlike docs/tla/CBRD-28032/BatchMemo.tla (which abstracted sq->b.seen   *)
(* as the set of held keys and omitted close_pending, backoff skip, and    *)
(* multimap duplicate puts), this model tracks:                            *)
(*   - sq->b.seen explicitly (code L13204 only inserts when n_rows > 0     *)
(*     and L13302 at non-flush batch end, missing row 0 of a fresh batch), *)
(*   - close_pending -> close_now across outer-row boundaries (L13529,     *)
(*     L13364),                                                            *)
(*   - b->skip backoff when hinted == 0 on a warm buffer pool (L14355,     *)
(*     L14149),                                                            *)
(*   - std::unordered_multimap entry multiplicity memoCnt[k] and L13309's  *)
(*     ignored return value of begin_key ().                               *)
(*                                                                         *)
(* Mode = "code" models exact PR #8627 772b4695b3; Mode = "fixed" adds     *)
(* row 0's key to seen when held (and checks begin_key () at L13309).      *)
(***************************************************************************)
EXTENDS Integers, FiniteSets

CONSTANTS N,       \* outer rows
          K,       \* keys
          F,       \* max inner rows per key
          Cap,     \* batch row/byte threshold triggering close_pending
          Mode,    \* "code" | "fixed"
          Mutant   \* "none" | "no_seen_init" | "no_seen_ignore_bk" | "no_has_key" | "no_end_flush"

\* apalache-type: N Int
\* apalache-type: K Int
\* apalache-type: F Int
\* apalache-type: Cap Int
\* apalache-type: Mode Str
\* apalache-type: Mutant Str
\* apalache-type: key Int -> Int
\* apalache-type: fan Int -> Int
\* apalache-type: next Int
\* apalache-type: cur Int
\* apalache-type: curPos Int
\* apalache-type: phase Str
\* apalache-type: heldCnt Int
\* apalache-type: heldOuter Int -> Int
\* apalache-type: heldFirst Int -> Bool
\* apalache-type: heldLast Int -> Bool
\* apalache-type: heldNoPut Int -> Bool
\* apalache-type: groupHeld Int
\* apalache-type: groupLive Bool
\* apalache-type: taint Bool
\* apalache-type: seen Set(Int)
\* apalache-type: closePending Bool
\* apalache-type: closeNow Bool
\* apalache-type: early Bool
\* apalache-type: flush Bool
\* apalache-type: skip Bool
\* apalache-type: replayIdx Int
\* apalache-type: replayPut Bool
\* apalache-type: memoCnt Int -> Int
\* apalache-type: hits Set(Int)
\* apalache-type: emitted Int -> Int
\* apalache-type: lastOut Int
\* apalache-type: badOrder Bool

Outer == 1..N
Keys == 1..K
MaxHeld == N * F
HeldIdx == 1..MaxHeld
MaxMemo == 3
MaxEmit == MaxMemo * F

VARIABLES key,          \* [Outer -> Keys]: join key of each outer row
          fan,          \* [Keys -> 0..F]: inner rows matching each key
          next,         \* next outer row to arrive (1..N+1)
          cur,          \* current outer row inside qexec_execute_scan_row (0 = none)
          curPos,       \* inner rows scanned so far for cur (0..F)
          phase,        \* "arrive" | "lookup" | "scan" | "replay" | "done"
          heldCnt,      \* sq->b.n_rows
          heldOuter,    \* [HeldIdx -> 0..N]: outer row id of each held row
          heldFirst,    \* [HeldIdx -> BOOLEAN]: row->key_first
          heldLast,     \* [HeldIdx -> BOOLEAN]: row->key_last
          heldNoPut,    \* [HeldIdx -> BOOLEAN]: row->no_put
          groupHeld,    \* sq->group_held
          groupLive,    \* sq->group_live
          taint,        \* sq->taint
          seen,         \* sq->b.seen
          closePending, \* sq->close_pending
          closeNow,     \* sq->close_now
          early,        \* sq->early
          flush,        \* sq->b.flush
          skip,         \* sq->b.skip > 0 (warm buffer pool backoff)
          replayIdx,    \* sq->b.next_row
          replayPut,    \* sq->replay_put
          memoCnt,      \* [Keys -> 0..MaxMemo]: copies stored in m_key_value_map
          hits,         \* outer rows answered by memoize
          emitted,      \* [Outer -> 0..MaxEmit]: rows emitted per outer row
          lastOut,      \* last outer row id emitted (0 = none)
          badOrder      \* outer-row order violation

vars == <<key, fan, next, cur, curPos, phase, heldCnt, heldOuter, heldFirst, heldLast,
          heldNoPut, groupHeld, groupLive, taint, seen, closePending, closeNow, early,
          flush, skip, replayIdx, replayPut, memoCnt, hits, emitted, lastOut, badOrder>>

CInit ==
  /\ N = 3 /\ K = 2 /\ F = 1 /\ Cap = 1
  /\ Mode = "fixed" /\ Mutant = "none"

RefHits == {o \in Outer : \E p \in Outer : p < o /\ key[p] = key[o]}

Init ==
  /\ key \in [Outer -> Keys]
  /\ fan \in [Keys -> 0..F]
  /\ next = 1 /\ cur = 0 /\ curPos = 0 /\ phase = "arrive"
  /\ heldCnt = 0
  /\ heldOuter = [i \in HeldIdx |-> 0]
  /\ heldFirst = [i \in HeldIdx |-> FALSE]
  /\ heldLast = [i \in HeldIdx |-> FALSE]
  /\ heldNoPut = [i \in HeldIdx |-> FALSE]
  /\ groupHeld = 0 /\ groupLive = FALSE /\ taint = FALSE
  /\ seen = {} /\ closePending = FALSE /\ closeNow = FALSE
  /\ early = FALSE /\ flush = FALSE /\ skip = FALSE
  /\ replayIdx = 0 /\ replayPut = FALSE
  /\ memoCnt = [k \in Keys |-> 0]
  /\ hits = {} /\ emitted = [o \in Outer |-> 0]
  /\ lastOut = 0 /\ badOrder = FALSE

\* qexec_execute_scan_row L13203-13213: new outer row arrives, checks sq->b.seen & has_key()
Arrive ==
  /\ phase = "arrive" /\ next <= N
  /\ LET o == next
         k == key[o]
         hitSeen == k \in seen
         hitMemo == (Mutant /= "no_has_key") /\ memoCnt[k] > 0
         trigger == heldCnt > 0 /\ (hitSeen \/ hitMemo)
     IN /\ cur' = o
        /\ next' = next + 1
        /\ curPos' = 0
        /\ phase' = "lookup"
        /\ IF heldCnt > 0
             THEN /\ IF trigger
                       THEN /\ closeNow' = TRUE /\ early' = TRUE
                            /\ seen' = seen
                       ELSE /\ seen' = seen \cup {k}
                            /\ UNCHANGED <<closeNow, early>>
             ELSE UNCHANGED <<seen, closeNow, early>>
  /\ UNCHANGED <<key, fan, heldCnt, heldOuter, heldFirst, heldLast, heldNoPut,
                 groupHeld, groupLive, taint, closePending, flush, skip,
                 replayIdx, replayPut, memoCnt, hits, emitted, lastOut, badOrder>>

\* qexec_execute_scan_row L13216-13230: memoize hit replays all stored copies in m_key_value_map
MemoHit ==
  /\ phase = "lookup" /\ ~early /\ memoCnt[key[cur]] > 0
  /\ LET k == key[cur]
         add == memoCnt[k] * fan[k]
     IN /\ emitted' = [emitted EXCEPT ![cur] = IF @ + add <= MaxEmit THEN @ + add ELSE MaxEmit]
        /\ lastOut' = IF add > 0 THEN cur ELSE lastOut
        /\ badOrder' = (badOrder \/ (add > 0 /\ cur < lastOut))
  /\ hits' = hits \cup {cur}
  /\ cur' = 0 /\ phase' = "arrive"
  /\ UNCHANGED <<key, fan, next, curPos, heldCnt, heldOuter, heldFirst, heldLast,
                 heldNoPut, groupHeld, groupLive, taint, seen, closePending, closeNow,
                 early, flush, skip, replayIdx, replayPut, memoCnt>>

\* qexec_execute_scan_row L13216-13231: memoize miss (or early=TRUE skips lookup to replay held first)
MemoMiss ==
  /\ phase = "lookup" /\ (early \/ memoCnt[key[cur]] = 0)
  /\ phase' = "scan"
  /\ UNCHANGED <<key, fan, next, cur, curPos, heldCnt, heldOuter, heldFirst, heldLast,
                 heldNoPut, groupHeld, groupLive, taint, seen, closePending, closeNow,
                 early, flush, skip, replayIdx, replayPut, memoCnt, hits, emitted,
                 lastOut, badOrder>>

\* qexec_execute_scan_row L13267-13273 + qexec_sq_batch_close: close batch and start replay
ReplayBegin ==
  /\ heldCnt > 0
  /\ \/ (phase = "scan" /\ closeNow)
     \/ (phase = "arrive" /\ next > N /\ Mutant /= "no_end_flush")
  /\ flush' = (phase = "arrive")
  /\ closePending' = FALSE /\ closeNow' = FALSE
  /\ replayIdx' = 0 /\ replayPut' = FALSE
  /\ phase' = "replay"
  /\ UNCHANGED <<key, fan, next, cur, curPos, heldCnt, heldOuter, heldFirst, heldLast,
                 heldNoPut, groupHeld, groupLive, taint, seen, early, skip, memoCnt,
                 hits, emitted, lastOut, badOrder>>

\* qexec_execute_scan_row L13317-13332 + L13638-13649: replay one held row
ReplayStep ==
  /\ phase = "replay" /\ replayIdx < heldCnt
  /\ LET idx == replayIdx + 1
         o == heldOuter[idx]
         k == key[o]
         rp == IF heldFirst[idx] THEN (~heldNoPut[idx] /\ memoCnt[k] = 0) ELSE replayPut
     IN /\ replayIdx' = idx
        /\ replayPut' = rp
        /\ emitted' = [emitted EXCEPT ![o] = IF @ + 1 <= MaxEmit THEN @ + 1 ELSE MaxEmit]
        /\ lastOut' = o
        /\ badOrder' = (badOrder \/ o < lastOut)
        /\ IF heldLast[idx] /\ rp
             THEN memoCnt' = [memoCnt EXCEPT ![k] = IF @ + 1 <= MaxMemo THEN @ + 1 ELSE MaxMemo]
             ELSE UNCHANGED memoCnt
  /\ UNCHANGED <<key, fan, next, cur, curPos, phase, heldCnt, heldOuter, heldFirst,
                 heldLast, heldNoPut, groupHeld, groupLive, taint, seen, closePending,
                 closeNow, early, flush, skip, hits>>

\* qexec_execute_scan_row L13284-13315 + qexec_sq_batch_end: finish replay; hinted=0 sets skip=TRUE
ReplayEnd ==
  /\ phase = "replay" /\ replayIdx = heldCnt
  /\ heldCnt' = 0
  /\ heldOuter' = [i \in HeldIdx |-> 0]
  /\ heldFirst' = [i \in HeldIdx |-> FALSE]
  /\ heldLast' = [i \in HeldIdx |-> FALSE]
  /\ heldNoPut' = [i \in HeldIdx |-> FALSE]
  /\ replayIdx' = 0 /\ replayPut' = FALSE
  /\ early' = FALSE /\ flush' = FALSE
  /\ \E warm \in BOOLEAN :
       /\ skip' = warm
       /\ IF flush
            THEN /\ seen' = {} /\ phase' = "done" /\ UNCHANGED taint
            ELSE IF early
                   THEN /\ seen' = {key[cur]} /\ phase' = "lookup" /\ UNCHANGED taint
                   ELSE /\ seen' = {key[cur]}
                        /\ phase' = "scan"
                        \* L13309: code ignores begin_key() == true; fixed marks taint (already stored)
                        /\ taint' = (taint \/ ((Mode = "fixed" /\ Mutant /= "no_seen_ignore_bk") /\ memoCnt[key[cur]] > 0))
  /\ UNCHANGED <<key, fan, next, cur, curPos, groupHeld, groupLive, closePending,
                 closeNow, memoCnt, hits, emitted, lastOut, badOrder>>

\* qexec_sq_batch_add L14132-14278 + L13523-13539: hold inner row in sq batch
ScanHold ==
  /\ phase = "scan" /\ ~(closeNow /\ heldCnt > 0)
  /\ curPos < fan[key[cur]] /\ ~groupLive /\ ~(skip /\ heldCnt = 0)
  /\ heldCnt < MaxHeld
  /\ LET idx == heldCnt + 1
         k == key[cur]
     IN /\ heldCnt' = idx
        /\ heldOuter' = [heldOuter EXCEPT ![idx] = cur]
        /\ heldFirst' = [heldFirst EXCEPT ![idx] = (groupHeld = 0 /\ ~taint)]
        /\ heldLast' = [heldLast EXCEPT ![idx] = FALSE]
        /\ heldNoPut' = [heldNoPut EXCEPT ![idx] = FALSE]
        /\ groupHeld' = groupHeld + 1
        /\ curPos' = curPos + 1
        \* Mode = "fixed" records row 0's key in sq->b.seen when starting a fresh batch
        /\ seen' = IF heldCnt = 0 /\ Mode = "fixed" /\ Mutant \notin {"no_seen_init", "no_seen_ignore_bk"}
                     THEN seen \cup {k} ELSE seen
        /\ IF idx >= Cap
             THEN closePending' = TRUE
             ELSE UNCHANGED closePending
  /\ UNCHANGED <<key, fan, next, cur, phase, groupLive, taint, closeNow, early,
                 flush, skip, replayIdx, replayPut, memoCnt, hits, emitted, lastOut, badOrder>>

\* qexec_sq_batch_add L14144-14154 + L13638-13649: backoff skip (or group_live) runs row live
ScanLive ==
  /\ phase = "scan" /\ ~(closeNow /\ heldCnt > 0)
  /\ curPos < fan[key[cur]]
  /\ (groupLive \/ (skip /\ heldCnt = 0))
  /\ \E keepSkip \in BOOLEAN :
       LET k == key[cur]
       IN /\ groupLive' = TRUE
          /\ skip' = IF ~groupLive /\ skip THEN keepSkip ELSE skip
          /\ curPos' = curPos + 1
          /\ emitted' = [emitted EXCEPT ![cur] = IF @ + 1 <= MaxEmit THEN @ + 1 ELSE MaxEmit]
          /\ lastOut' = cur
          /\ badOrder' = (badOrder \/ cur < lastOut)
          /\ IF curPos + 1 = fan[k] /\ ~taint
               THEN memoCnt' = [memoCnt EXCEPT ![k] = IF @ + 1 <= MaxMemo THEN @ + 1 ELSE MaxMemo]
               ELSE UNCHANGED memoCnt
  /\ UNCHANGED <<key, fan, next, cur, phase, heldCnt, heldOuter, heldFirst, heldLast,
                 heldNoPut, groupHeld, taint, seen, closePending, closeNow, early,
                 flush, replayIdx, replayPut, hits>>

\* qexec_execute_scan_row L13353-13386: inner scan hits S_END for current outer row
ScanEnd ==
  /\ phase = "scan" /\ ~(closeNow /\ heldCnt > 0)
  /\ curPos = fan[key[cur]]
  /\ LET k == key[cur]
     IN /\ IF groupHeld > 0
             THEN heldLast' = [heldLast EXCEPT ![heldCnt] = TRUE]
             ELSE UNCHANGED heldLast
        /\ IF groupHeld = 0 /\ ~taint /\ ~groupLive
             THEN memoCnt' = [memoCnt EXCEPT ![k] = IF @ + 1 <= MaxMemo THEN @ + 1 ELSE MaxMemo]
             ELSE UNCHANGED memoCnt
  /\ groupHeld' = 0 /\ taint' = FALSE /\ groupLive' = FALSE
  /\ closeNow' = (closeNow \/ closePending)
  /\ closePending' = FALSE
  /\ cur' = 0 /\ curPos' = 0 /\ phase' = "arrive"
  /\ UNCHANGED <<key, fan, next, heldCnt, heldOuter, heldFirst, heldNoPut, seen,
                 early, flush, skip, replayIdx, replayPut, hits, emitted, lastOut, badOrder>>

\* Outer scan exhausted and nothing left to flush (or mutant skips end flush)
Finish ==
  /\ phase = "arrive" /\ next > N /\ (heldCnt = 0 \/ Mutant = "no_end_flush")
  /\ phase' = "done"
  /\ UNCHANGED <<key, fan, next, cur, curPos, heldCnt, heldOuter, heldFirst, heldLast,
                 heldNoPut, groupHeld, groupLive, taint, seen, closePending, closeNow,
                 early, flush, skip, replayIdx, replayPut, memoCnt, hits, emitted,
                 lastOut, badOrder>>

Finished == phase = "done" /\ UNCHANGED vars

Next ==
  \/ Arrive \/ MemoHit \/ MemoMiss \/ ReplayBegin \/ ReplayStep \/ ReplayEnd
  \/ ScanHold \/ ScanLive \/ ScanEnd \/ Finish \/ Finished

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ key \in [Outer -> Keys] /\ fan \in [Keys -> 0..F]
  /\ next \in 1..(N + 1) /\ cur \in 0..N /\ curPos \in 0..F
  /\ phase \in {"arrive", "lookup", "scan", "replay", "done"}
  /\ heldCnt \in 0..MaxHeld
  /\ heldOuter \in [HeldIdx -> 0..N]
  /\ heldFirst \in [HeldIdx -> BOOLEAN]
  /\ heldLast \in [HeldIdx -> BOOLEAN]
  /\ heldNoPut \in [HeldIdx -> BOOLEAN]
  /\ groupHeld \in 0..F /\ groupLive \in BOOLEAN /\ taint \in BOOLEAN
  /\ seen \in SUBSET Keys /\ closePending \in BOOLEAN /\ closeNow \in BOOLEAN
  /\ early \in BOOLEAN /\ flush \in BOOLEAN /\ skip \in BOOLEAN
  /\ replayIdx \in 0..MaxHeld /\ replayPut \in BOOLEAN
  /\ memoCnt \in [Keys -> 0..MaxMemo]
  /\ hits \in SUBSET Outer
  /\ emitted \in [Outer -> 0..MaxEmit]
  /\ lastOut \in 0..N /\ badOrder \in BOOLEAN

\* Claims:
\* C1: no key is stored more than once in m_key_value_map (multimap duplicate)
NoDuplicateMemo == \A k \in Keys : memoCnt[k] <= 1
\* C2: every outer row emits at most its matching rows, and exactly all of them at done
NoExtra == \A o \in Outer : emitted[o] <= fan[key[o]]
ExactEmit == phase = "done" => \A o \in Outer : emitted[o] = fan[key[o]]
\* C3: emitted rows stay in outer-row order
InOrder == ~badOrder
\* C4: memoize answers exactly the repeated-key outer rows (same as row-at-a-time join)
SameHits == phase = "done" => hits = RefHits

\* Inductive invariant for Mode = "fixed" (checked by Apalache for F = 1, Cap = 1, N = 3, K = 2)
HeldKeys == {key[heldOuter[i]] : i \in {j \in HeldIdx : j <= heldCnt}}
FinishedOuter == {o \in Outer : o < next /\ o /= cur /\ \A j \in HeldIdx : j <= heldCnt => heldOuter[j] /= o}
StoredOuter ==
  FinishedOuter
  \cup {heldOuter[i] : i \in {j \in HeldIdx : phase = "replay" /\ j <= replayIdx}}
  \cup (IF phase = "scan" /\ groupLive THEN {cur} ELSE {})

IndInv ==
  /\ TypeOK
  /\ NoDuplicateMemo
  /\ NoExtra
  /\ ExactEmit
  /\ InOrder
  /\ SameHits
  \* Structural phase invariants
  /\ (heldCnt = 0) => (~closeNow /\ ~closePending)
  /\ (phase \in {"arrive", "done"}) => (cur = 0 /\ curPos = 0 /\ groupHeld = 0 /\ ~groupLive /\ ~taint /\ ~early /\ ~flush /\ ~closePending /\ replayIdx = 0 /\ ~replayPut)
  /\ (phase = "done") => (next = N + 1 /\ heldCnt = 0)
  /\ (phase \in {"lookup", "scan"}) => (cur >= 1 /\ cur = next - 1 /\ ~flush /\ replayIdx = 0 /\ ~replayPut)
  /\ (phase = "lookup") => (curPos = 0 /\ groupHeld = 0 /\ ~groupLive /\ ~taint /\ ~closePending)
  /\ (phase = "lookup" /\ ~early /\ heldCnt > 0) => (memoCnt[key[cur]] = 0 /\ key[cur] \notin HeldKeys /\ key[cur] \in seen)
  /\ (phase = "replay") => (heldCnt > 0 /\ replayIdx <= heldCnt /\ ~closeNow /\ ~closePending /\ groupHeld = 0 /\ ~groupLive /\ ~taint)
  /\ (phase = "replay" /\ flush) => (cur = 0 /\ curPos = 0 /\ next = N + 1 /\ ~early)
  /\ (phase = "replay" /\ ~flush) => (cur >= 1 /\ cur = next - 1 /\ curPos = 0)
  /\ (phase = "replay" /\ ~flush /\ ~early) => (memoCnt[key[cur]] = 0 /\ key[cur] \notin HeldKeys)
  /\ (early => (phase \in {"lookup", "scan", "replay"} /\ ~flush /\ (phase \in {"lookup", "scan"} => closeNow /\ heldCnt > 0)))
  /\ (phase = "scan" /\ early) => (curPos = 0 /\ groupHeld = 0 /\ ~groupLive /\ ~closePending)
  \* Every held row's key is tracked in seen and not yet in memoCnt (for non-replayed prefix)
  /\ \A i \in HeldIdx : i <= heldCnt =>
       /\ heldOuter[i] >= 1 /\ heldOuter[i] < next
       /\ (cur >= 1 /\ (i < heldCnt \/ groupHeld = 0) => heldOuter[i] < cur)
       /\ (phase /= "replay" \/ i > replayIdx => heldOuter[i] > lastOut)
       /\ fan[key[heldOuter[i]]] = 1
       /\ heldFirst[i] /\ (heldLast[i] <=> (i < heldCnt \/ groupHeld = 0)) /\ ~heldNoPut[i]
       /\ key[heldOuter[i]] \in seen
       /\ (phase /= "replay" => memoCnt[key[heldOuter[i]]] = 0)
       /\ (phase = "replay" /\ i > replayIdx => memoCnt[key[heldOuter[i]]] = 0)
       /\ (phase = "replay" /\ i <= replayIdx => memoCnt[key[heldOuter[i]]] = 1)
       /\ \A j \in HeldIdx : (j < i) => (heldOuter[j] < heldOuter[i] /\ key[heldOuter[j]] /= key[heldOuter[i]])
       /\ \A o \in FinishedOuter : emitted[o] > 0 => o < heldOuter[i]
       /\ \A p \in Outer : p < heldOuter[i] => key[p] /= key[heldOuter[i]]
  /\ \A i \in HeldIdx : i > heldCnt => (heldOuter[i] = 0 /\ ~heldFirst[i] /\ ~heldLast[i] /\ ~heldNoPut[i])
  /\ (phase = "replay" /\ replayIdx > 0 => replayPut)
  /\ (phase = "replay" /\ replayIdx = 0 => ~replayPut)
  \* Current scanning row invariants
  /\ (phase = "scan" /\ ~early /\ ~groupLive) => (memoCnt[key[cur]] = 0)
  /\ (phase = "scan" /\ ~early /\ groupLive) => (memoCnt[key[cur]] = 1 /\ heldCnt = 0)
  /\ (phase = "scan" /\ ~early /\ groupHeld = 0) => (key[cur] \notin HeldKeys)
  /\ (phase = "scan" /\ ~early) => (\A p \in Outer : p < cur => key[p] /= key[cur])
  /\ (phase = "scan" /\ ~early /\ heldCnt > 0) => (key[cur] \in seen)
  /\ (phase = "scan") => (groupHeld = 0 \/ (groupHeld = 1 /\ curPos = 1 /\ heldCnt > 0 /\ heldOuter[heldCnt] = cur))
  /\ (phase = "scan" /\ curPos = 0) => (groupHeld = 0 /\ ~groupLive /\ ~taint)
  /\ (phase = "scan" /\ curPos = 1) => (groupHeld = 1 \/ groupLive)
  /\ (phase = "scan" /\ (curPos > 0 \/ groupHeld > 0 \/ groupLive)) => ~closeNow
  /\ (groupHeld > 0 => ~groupLive)
  /\ (~taint)
  /\ (closePending => groupHeld > 0 /\ heldCnt >= Cap /\ phase = "scan")
  /\ (cur >= 1 /\ ~groupLive => lastOut < cur)
  /\ (cur >= 1 /\ groupLive => lastOut = cur)
  \* Memoization & emission accounting
  /\ \A k \in Keys : (memoCnt[k] = 1) <=> (\E o \in StoredOuter : key[o] = k)
  /\ \A o \in Outer : o >= next => (emitted[o] = 0 /\ o \notin hits)
  /\ \A o \in FinishedOuter : emitted[o] = fan[key[o]]
  /\ \A i \in HeldIdx : i <= heldCnt =>
       (emitted[heldOuter[i]] = IF phase = "replay" /\ i <= replayIdx THEN 1 ELSE 0)
  /\ \A i \in HeldIdx : i <= heldCnt => heldOuter[i] \notin hits
  /\ (cur >= 1) => (emitted[cur] = (IF groupLive THEN curPos ELSE 0) /\ cur \notin hits)
  /\ \A o \in FinishedOuter : (o \in hits) <=> (\E p \in Outer : p < o /\ key[p] = key[o])
  /\ \A o \in Outer : emitted[o] > 0 => o <= lastOut
  /\ (lastOut > 0 => emitted[lastOut] > 0)
  /\ (phase = "replay" /\ replayIdx > 0 => lastOut = heldOuter[replayIdx])

\* Witnesses
NotHit == ~(phase = "done" /\ hits /= {})
NotSkipLive == ~(groupLive /\ emitted[cur] > 0)
NotDuplicateBug == ~(\E k \in Keys : memoCnt[k] >= 2)
=============================================================================