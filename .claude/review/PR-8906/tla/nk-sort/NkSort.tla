----------------------------- MODULE NkSort -----------------------------
(* CBRD-28360 (CBRD-28356, 28357, 28358, 28359) / CUBRID PR 8906 at e423ca470cb6.
   Models two coupled protocols introduced by PR 8906:
   1. Sort-buffer slot reservation & SORT_ELIM_DUP reuse in sort_inphase_sort ()
      and sort_nk_run_sort () (src/storage/external_sort.c:1666-1760, 2395-2741):
      - index_buff reserves NkSlots = SORT_NK_RESERVED_SLOTS (4) pointer slots per
        record so ents[n] and tmp[n] stay inside internal_memory without malloc.
      - sort_nk_run_sort () requires otherbase + n * (1 + NkSlots) <= base,
        chains equal-key records in descending slot order (ascending input order)
        for SORT_DUP, or keeps the last slot per key for SORT_ELIM_DUP.
   2. Normalized-key comparator decision protocol in qfile_sort_nk_init (),
      qfile_sort_nk_limit (), qfile_compare_sort_nk (),
      qfile_compare_partial_sort_record (), and qfile_compare_all_sort_record ()
      (src/query/list_file.c:3400-3462, 4942-5187; query_executor.c:34619):
      - uses normalized key only when nk_nkeys > 0 /\ nkeys = nk_key_cnt
      - limits nk_nkeys to interpIdx when qexec_plan_interpolation_sort_key () sets
        use_cmp_dom (MEDIAN / PERCENTILE_CONT)
      - falls back to first = 0 when both keys are truncated and equal in kept prefix
      - falls back to first = nk_nkeys when nk_nkeys < nkeys and NK bytes are equal.

   Mutant values:
     "none"               PR 8906 head e423ca470cb6
     "no_nk_slots"        omit index_buff -= nk_slots in SORT_SUCCESS
     "no_reuse_nk_slots"  omit nk_slots in SORT_ELIM_DUP reuse index_buff reset
     "nk_on_partial_nkeys" use normalized key when nkeys < nk_key_cnt
     "no_trunc_fallback"  return 0 when both keys are truncated and prefix-equal
     "no_nk_limit"        skip qfile_sort_nk_limit () when hasInterp is true
     "wrong_asc_tie"      omit reversed_groups = TRUE on asc fast path
     "drop_sort_numrecs"  pass limit instead of limit + sort_numrecs to sort_nk_run_sort
     "swallow_error"      ignore SORT_ERROR_OCCURRED and stay in fill *)
EXTENDS Integers

\* Types for Apalache (tools/tla/apalache-types writes them into the declarations).
\* apalache-type: BufCap Int
\* apalache-type: NkSlots Int
\* apalache-type: RecSlots Int
\* apalache-type: MaxIn Int
\* apalache-type: MaxKeys Int
\* apalache-type: Faults Bool
\* apalache-type: Mutant Str
\* apalache-type: phase Str
\* apalache-type: option Str
\* apalache-type: itemPtr Int
\* apalache-type: indexArea Int
\* apalache-type: indexBuff Int
\* apalache-type: numrecs Int
\* apalache-type: chainedRecs Int
\* apalache-type: sortNumrecs Int
\* apalache-type: totalIn Int
\* apalache-type: totalOut Int
\* apalache-type: flushedRuns Int
\* apalache-type: nkKeyCnt Int
\* apalache-type: nkNkeys Int
\* apalache-type: curNkeys Int
\* apalache-type: hasInterp Bool
\* apalache-type: interpIdx Int
\* apalache-type: bufViolation Bool
\* apalache-type: cmpMismatch Bool
\* apalache-type: tieOrderViolation Bool
\* apalache-type: errSwallowed Bool
\* apalache-type: reuseHit Bool
\* apalache-type: truncFallbackHit Bool
\* apalache-type: partialBypassHit Bool
\* apalache-type: nkLimitHit Bool

CONSTANTS BufCap, NkSlots, RecSlots, MaxIn, MaxKeys, Faults, Mutant
VARIABLES phase, option, itemPtr, indexArea, indexBuff, numrecs, chainedRecs, sortNumrecs,
          totalIn, totalOut, flushedRuns,
          nkKeyCnt, nkNkeys, curNkeys, hasInterp, interpIdx,
          bufViolation, cmpMismatch, tieOrderViolation, errSwallowed,
          reuseHit, truncFallbackHit, partialBypassHit, nkLimitHit

vars == <<phase, option, itemPtr, indexArea, indexBuff, numrecs, chainedRecs, sortNumrecs,
          totalIn, totalOut, flushedRuns,
          nkKeyCnt, nkNkeys, curNkeys, hasInterp, interpIdx,
          bufViolation, cmpMismatch, tieOrderViolation, errSwallowed,
          reuseHit, truncFallbackHit, partialBypassHit, nkLimitHit>>

Phases == {"init", "fill", "sort", "post_sort", "done", "err"}
Options == {"dup", "elim_dup"}

CInit ==
  /\ BufCap \in Nat
  /\ NkSlots \in Nat
  /\ RecSlots \in Nat
  /\ MaxIn \in Nat
  /\ MaxKeys \in Nat
  /\ RecSlots >= 1
  /\ MaxIn >= 1
  /\ MaxKeys >= 1
  /\ BufCap >= 2 + RecSlots + 4 + NkSlots
  /\ Faults = TRUE
  /\ Mutant = "none"

Init ==
  /\ phase = "init"
  /\ option \in Options
  /\ itemPtr = 0
  /\ indexArea = BufCap - 1
  /\ indexBuff = BufCap - 2
  /\ numrecs = 0
  /\ chainedRecs = 0
  /\ sortNumrecs = 0
  /\ totalIn = 0
  /\ totalOut = 0
  /\ flushedRuns = 0
  /\ nkKeyCnt = 1
  /\ nkNkeys = 0
  /\ curNkeys = 1
  /\ hasInterp = FALSE
  /\ interpIdx = 0
  /\ bufViolation = FALSE
  /\ cmpMismatch = FALSE
  /\ tieOrderViolation = FALSE
  /\ errSwallowed = FALSE
  /\ reuseHit = FALSE
  /\ truncFallbackHit = FALSE
  /\ partialBypassHit = FALSE
  /\ nkLimitHit = FALSE

\* Parameterized step: qfile_sort_nk_init ()
InitSortStep(kc, initNk, interp, iIdx) ==
  /\ phase = "init"
  /\ kc >= 1 /\ kc <= MaxKeys
  /\ initNk >= 1 /\ initNk <= kc
  /\ (~interp => iIdx = 0)
  /\ (interp => (iIdx >= 0 /\ iIdx < kc))
  /\ nkKeyCnt' = kc
  /\ nkNkeys' = initNk
  /\ curNkeys' = kc
  /\ hasInterp' = interp
  /\ interpIdx' = iIdx
  /\ phase' = "fill"
  /\ UNCHANGED <<option, itemPtr, indexArea, indexBuff, numrecs, chainedRecs, sortNumrecs,
                 totalIn, totalOut, flushedRuns,
                 bufViolation, cmpMismatch, tieOrderViolation, errSwallowed,
                 reuseHit, truncFallbackHit, partialBypassHit, nkLimitHit>>

\* Parameterized step: qexec_plan_interpolation_sort_key () -> qfile_sort_nk_limit () before any record is built
NkLimitStep(lim) ==
  /\ phase = "fill"
  /\ totalIn = 0
  /\ hasInterp
  /\ lim = interpIdx
  /\ nkNkeys > lim
  /\ nkNkeys' = IF Mutant = "no_nk_limit" THEN nkNkeys ELSE lim
  /\ nkLimitHit' = TRUE
  /\ UNCHANGED <<phase, option, itemPtr, indexArea, indexBuff, numrecs, chainedRecs, sortNumrecs,
                 totalIn, totalOut, flushedRuns,
                 nkKeyCnt, curNkeys, hasInterp, interpIdx,
                 bufViolation, cmpMismatch, tieOrderViolation, errSwallowed,
                 reuseHit, truncFallbackHit, partialBypassHit>>

\* sort_inphase_sort (): SORT_SUCCESS (external_sort.c:2444-2457, 2671-2683)
AcceptRec ==
  /\ phase = "fill"
  /\ ~(hasInterp /\ nkNkeys > interpIdx /\ Mutant /= "no_nk_limit")
  /\ totalIn < MaxIn
  /\ indexBuff - itemPtr >= RecSlots + 4 + NkSlots
  /\ LET decNk == IF Mutant = "no_nk_slots" THEN 0 ELSE NkSlots
         newItem == itemPtr + RecSlots
         newArea == indexArea - 1
         newBuff == indexBuff - 2 - decNk
     IN
       /\ itemPtr' = newItem
       /\ indexArea' = newArea
       /\ indexBuff' = newBuff
       /\ numrecs' = numrecs + 1
       /\ chainedRecs' = chainedRecs + 1
       /\ totalIn' = totalIn + 1
       /\ bufViolation' = (bufViolation \/ (newBuff < newItem))
  /\ UNCHANGED <<phase, option, sortNumrecs, totalOut, flushedRuns,
                 nkKeyCnt, nkNkeys, curNkeys, hasInterp, interpIdx,
                 cmpMismatch, tieOrderViolation, errSwallowed,
                 reuseHit, truncFallbackHit, partialBypassHit, nkLimitHit>>

\* sort_inphase_sort (): enter sort_run_sort () on SORT_REC_DOESNT_FIT or SORT_NOMORE_RECS (external_sort.c:2478, 2697)
TriggerSort ==
  /\ phase = "fill"
  /\ numrecs > 0
  /\ (totalIn = MaxIn \/ indexBuff - itemPtr < RecSlots + 4 + NkSlots)
  /\ indexArea' = indexArea + 1
  /\ phase' = "sort"
  /\ UNCHANGED <<option, itemPtr, indexBuff, numrecs, chainedRecs, sortNumrecs, totalIn, totalOut, flushedRuns,
                 nkKeyCnt, nkNkeys, curNkeys, hasInterp, interpIdx,
                 bufViolation, cmpMismatch, tieOrderViolation, errSwallowed,
                 reuseHit, truncFallbackHit, partialBypassHit, nkLimitHit>>

\* Parameterized step: sort_run_sort () -> sort_nk_run_sort () (external_sort.c:1680-1760)
RunSortStep(p, m) ==
  /\ phase = "sort"
  /\ p \in {"asc", "desc", "sort"}
  /\ m >= 1 /\ m <= numrecs
  /\ (option = "elim_dup" => m >= sortNumrecs)
  /\ LET nPassed == IF Mutant = "drop_sort_numrecs" THEN numrecs - sortNumrecs ELSE numrecs
         entsOk == (indexBuff + nPassed * (1 + NkSlots) <= indexArea)
         lostSorted == (nPassed < numrecs)
         ascBadTie == (p = "asc" /\ Mutant = "wrong_asc_tie" /\ nPassed >= 2)
         newItem == IF option = "elim_dup" /\ m < numrecs
                    THEN (IF m * RecSlots <= itemPtr THEN m * RecSlots ELSE itemPtr)
                    ELSE itemPtr
         newChained == IF option = "dup" THEN chainedRecs ELSE m
     IN
       /\ itemPtr' = newItem
       /\ indexArea' = indexArea + (numrecs - m)
       /\ numrecs' = m
       /\ chainedRecs' = newChained
       /\ phase' = "post_sort"
       /\ bufViolation' = (bufViolation \/ ~entsOk)
       /\ tieOrderViolation' = (tieOrderViolation \/ ascBadTie \/ lostSorted)
  /\ UNCHANGED <<option, indexBuff, sortNumrecs, totalIn, totalOut, flushedRuns,
                 nkKeyCnt, nkNkeys, curNkeys, hasInterp, interpIdx,
                 cmpMismatch, errSwallowed,
                 reuseHit, truncFallbackHit, partialBypassHit, nkLimitHit>>

\* sort_inphase_sort (): SORT_ELIM_DUP buffer reuse without flush (external_sort.c:2505-2520)
ReuseElimDup ==
  /\ phase = "post_sort"
  /\ option = "elim_dup"
  /\ totalIn < MaxIn
  /\ LET effNk == IF Mutant = "no_reuse_nk_slots" THEN 0 ELSE NkSlots
         newBuff == indexArea - numrecs * (1 + effNk) - 2
         newArea == indexArea - 1
     IN
       /\ indexBuff' = newBuff
       /\ indexArea' = newArea
       /\ sortNumrecs' = numrecs
       /\ reuseHit' = TRUE
       /\ phase' = "fill"
       /\ bufViolation' = (bufViolation \/ (newBuff < itemPtr) \/ (newBuff /= newArea - 1 - numrecs * (1 + NkSlots)))
  /\ UNCHANGED <<option, itemPtr, numrecs, chainedRecs, totalIn, totalOut, flushedRuns,
                 nkKeyCnt, nkNkeys, curNkeys, hasInterp, interpIdx,
                 cmpMismatch, tieOrderViolation, errSwallowed,
                 truncFallbackHit, partialBypassHit, nkLimitHit>>

\* sort_inphase_sort (): sort_run_flush () or direct put_fn emit (external_sort.c:2523-2555, 2708-2741)
FlushOrEmit ==
  /\ phase = "post_sort"
  /\ totalOut' = totalOut + chainedRecs
  /\ numrecs' = 0
  /\ chainedRecs' = 0
  /\ sortNumrecs' = 0
  /\ itemPtr' = 0
  /\ indexArea' = BufCap - 1
  /\ indexBuff' = BufCap - 2
  /\ IF totalIn < MaxIn
     THEN /\ flushedRuns' = flushedRuns + 1
          /\ phase' = "fill"
     ELSE /\ flushedRuns' = flushedRuns
          /\ phase' = "done"
  /\ UNCHANGED <<option, totalIn, nkKeyCnt, nkNkeys, curNkeys, hasInterp, interpIdx,
                 bufViolation, cmpMismatch, tieOrderViolation, errSwallowed,
                 reuseHit, truncFallbackHit, partialBypassHit, nkLimitHit>>

\* Parameterized step: qfile_compare_partial/all_sort_record () / qfile_compare_sort_nk ()
CompareNkStep(reqNkeys, mode) ==
  /\ phase \in {"fill", "sort", "post_sort", "done"}
  /\ ~(phase = "fill" /\ hasInterp /\ nkNkeys > interpIdx /\ Mutant /= "no_nk_limit")
  /\ reqNkeys >= 1 /\ reqNkeys <= nkKeyCnt
  /\ mode \in {"diff", "eq", "tail", "trunc", "partial"}
  /\ (mode = "partial" <=> reqNkeys < nkKeyCnt)
  /\ (mode = "tail" => nkNkeys < reqNkeys)
  /\ (mode = "eq" => nkNkeys = reqNkeys)
  /\ LET useNk == IF Mutant = "nk_on_partial_nkeys"
                  THEN (nkNkeys > 0)
                  ELSE (nkNkeys > 0 /\ reqNkeys = nkKeyCnt)
         badPartial == (mode = "partial" /\ useNk)
         badTrunc == (mode = "trunc" /\ useNk /\ Mutant = "no_trunc_fallback")
         badInterp == (hasInterp /\ useNk /\ nkNkeys > interpIdx)
     IN
       /\ curNkeys' = reqNkeys
       /\ cmpMismatch' = (cmpMismatch \/ badPartial \/ badTrunc \/ badInterp)
       /\ truncFallbackHit' = (truncFallbackHit \/ (mode = "trunc" /\ useNk /\ ~badTrunc))
       /\ partialBypassHit' = (partialBypassHit \/ (mode = "partial" /\ ~useNk))
  /\ UNCHANGED <<phase, option, itemPtr, indexArea, indexBuff, numrecs, chainedRecs, sortNumrecs,
                 totalIn, totalOut, flushedRuns,
                 nkKeyCnt, nkNkeys, hasInterp, interpIdx,
                 bufViolation, tieOrderViolation, errSwallowed,
                 reuseHit, nkLimitHit>>

\* sort_inphase_sort (): SORT_ERROR_OCCURRED fault (external_sort.c:2468-2471)
InputError ==
  /\ Faults
  /\ phase = "fill"
  /\ totalIn < MaxIn
  /\ IF Mutant = "swallow_error"
     THEN /\ phase' = "fill"
          /\ errSwallowed' = TRUE
     ELSE /\ phase' = "err"
          /\ errSwallowed' = errSwallowed
  /\ UNCHANGED <<option, itemPtr, indexArea, indexBuff, numrecs, chainedRecs, sortNumrecs,
                 totalIn, totalOut, flushedRuns,
                 nkKeyCnt, nkNkeys, curNkeys, hasInterp, interpIdx,
                 bufViolation, cmpMismatch, tieOrderViolation,
                 reuseHit, truncFallbackHit, partialBypassHit, nkLimitHit>>

InitSort ==
  \E kc \in 1..MaxKeys, initNk \in 1..MaxKeys, interp \in BOOLEAN, iIdx \in 0..(MaxKeys - 1) :
    InitSortStep(kc, initNk, interp, iIdx)

NkLimit == NkLimitStep(interpIdx)

RunSort ==
  \E p \in {"asc", "desc", "sort"}, m \in 1..MaxIn :
    RunSortStep(p, m)

CompareNk ==
  \E reqNkeys \in 1..MaxKeys, mode \in {"diff", "eq", "tail", "trunc", "partial"} :
    CompareNkStep(reqNkeys, mode)

DoneStutter ==
  /\ phase \in {"done", "err"}
  /\ UNCHANGED vars

Next ==
  \/ InitSort
  \/ NkLimit
  \/ AcceptRec
  \/ TriggerSort
  \/ RunSort
  \/ ReuseElimDup
  \/ FlushOrEmit
  \/ CompareNk
  \/ InputError
  \/ DoneStutter

Spec == Init /\ [][Next]_vars

\* ---- Claims (safety properties, each a named conjunct of IndInv per P64) ----

TypeOK ==
  /\ phase \in Phases
  /\ option \in Options
  /\ itemPtr \in Int /\ itemPtr >= 0
  /\ indexArea \in Int
  /\ indexBuff \in Int
  /\ numrecs \in Int /\ numrecs >= 0 /\ numrecs <= MaxIn
  /\ chainedRecs \in Int /\ chainedRecs >= numrecs /\ chainedRecs <= MaxIn
  /\ sortNumrecs \in Int /\ sortNumrecs >= 0 /\ sortNumrecs <= numrecs
  /\ totalIn \in Int /\ totalIn >= 0 /\ totalIn <= MaxIn
  /\ totalOut \in Int /\ totalOut >= 0 /\ totalOut <= totalIn
  /\ flushedRuns \in Int /\ flushedRuns >= 0
  /\ nkKeyCnt \in Int /\ nkKeyCnt >= 1 /\ nkKeyCnt <= MaxKeys
  /\ nkNkeys \in Int /\ nkNkeys >= 0 /\ nkNkeys <= nkKeyCnt
  /\ curNkeys \in Int /\ curNkeys >= 1 /\ curNkeys <= nkKeyCnt
  /\ hasInterp \in BOOLEAN
  /\ interpIdx \in Int /\ interpIdx >= 0 /\ interpIdx < nkKeyCnt
  /\ bufViolation \in BOOLEAN
  /\ cmpMismatch \in BOOLEAN
  /\ tieOrderViolation \in BOOLEAN
  /\ errSwallowed \in BOOLEAN
  /\ reuseHit \in BOOLEAN
  /\ truncFallbackHit \in BOOLEAN
  /\ partialBypassHit \in BOOLEAN
  /\ nkLimitHit \in BOOLEAN

NoBufViolation == ~bufViolation
NoCmpMismatch == ~cmpMismatch
NoTieOrderViolation == ~tieOrderViolation
NoErrSwallowed == ~errSwallowed
NoLostRecords == (phase = "done" /\ option = "dup") => (totalOut = totalIn)

InitInv ==
  phase = "init" =>
    /\ numrecs = 0
    /\ chainedRecs = 0
    /\ sortNumrecs = 0
    /\ itemPtr = 0
    /\ indexArea = BufCap - 1
    /\ indexBuff = BufCap - 2
    /\ totalIn = 0
    /\ totalOut = 0
    /\ flushedRuns = 0

FillInv ==
  phase = "fill" =>
    /\ indexArea = BufCap - 1 - numrecs
    /\ indexBuff = indexArea - 1 - numrecs * (1 + NkSlots)
    /\ itemPtr <= indexBuff
    /\ chainedRecs = numrecs
    /\ totalOut + chainedRecs <= totalIn
    /\ (option = "dup" => (totalOut + chainedRecs = totalIn /\ sortNumrecs = 0))
    /\ (totalIn > 0 /\ hasInterp => nkNkeys <= interpIdx)

SortInv ==
  phase = "sort" =>
    /\ numrecs >= 1
    /\ indexArea = BufCap - numrecs
    /\ indexBuff = indexArea - 2 - numrecs * (1 + NkSlots)
    /\ itemPtr <= indexBuff
    /\ chainedRecs = numrecs
    /\ totalOut + chainedRecs <= totalIn
    /\ (option = "dup" => (totalOut + chainedRecs = totalIn /\ sortNumrecs = 0))
    /\ (hasInterp => nkNkeys <= interpIdx)

PostSortInv ==
  phase = "post_sort" =>
    /\ numrecs >= 1
    /\ indexArea = BufCap - numrecs
    /\ indexBuff <= indexArea - 2 - numrecs * (1 + NkSlots)
    /\ itemPtr <= indexBuff
    /\ totalOut + chainedRecs <= totalIn
    /\ (option = "dup" => (totalOut + chainedRecs = totalIn /\ sortNumrecs = 0))
    /\ (option = "elim_dup" => chainedRecs = numrecs)
    /\ (hasInterp => nkNkeys <= interpIdx)

DoneInv ==
  phase = "done" =>
    /\ (hasInterp => nkNkeys <= interpIdx)

IndInv ==
  /\ TypeOK
  /\ NoBufViolation
  /\ NoCmpMismatch
  /\ NoTieOrderViolation
  /\ NoErrSwallowed
  /\ NoLostRecords
  /\ InitInv
  /\ FillInv
  /\ SortInv
  /\ PostSortInv
  /\ DoneInv

\* Witness negations (expected violated in witness cfgs)
NotReuseHit == ~reuseHit
NotTruncFallback == ~truncFallbackHit
NotPartialBypass == ~partialBypassHit
NotNkLimit == ~nkLimitHit
=============================================================================
