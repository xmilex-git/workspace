---------------------------- MODULE ScanKeyVals ----------------------------
(* PR 8641 (CBRD-28203), head 792ba31e2: the search keys of a non-grouped index scan (INDX_SCAN_ID.key_vals,
   curr_keyno, key_cnt) over the passes an NL join makes of it, one per outer row (scan_manager.c).
   - Open: scan_get_index_oidset () at curr_keyno == -1 overwrites every key (db_make_null) and makes them anew
     (scan_regu_key_to_index_key: a multi-column key owns a midxkey buffer), then check_key_vals () drops duplicates
     (clearing what it drops, nulling the tail) and curr_keyno = 0.
   - Advance: a key range read to its end, curr_keyno++.
   - EndKeys: curr_keyno == key_cnt at the end of a call clears every key and moves curr_keyno past key_cnt
     (also reached by exit_on_error, which sets curr_keyno = key_cnt).
   - Reset: scan_reset_scan_block () for the next outer row (the pass may have stopped at any key: a SEMI or ANTI
     join's first match, a LIMIT, a block with rows): head clears the keys when 0 <= curr_keyno < key_cnt
     (scan_clear_index_key_vals ()), then curr_keyno = -1.
   - End: scan_end_scan () clears the keys the same way.  Switch: scan_switch_index_partition () the same, then
     curr_keyno = -1 for the next partition.
   A key slot is "stale" (whatever the XASL clone's array held before the scan opened: never freed), "null" or
   "own" (a buffer to free). *)
EXTENDS Integers, FiniteSets

\* apalache-type: K Int
\* apalache-type: P Int
\* apalache-type: MinMax Bool
\* apalache-type: Covered Bool
\* apalache-type: Mutant Str
\* apalache-type: cur Int
\* apalache-type: kc Int
\* apalache-type: slot Int -> Str
\* apalache-type: leaked Int
\* apalache-type: badFree Bool
\* apalache-type: pass Int
\* apalache-type: ended Bool
\* apalache-type: stopped Bool

\* Mutant: "none" (head) | "merge-base" (3f11aeb26: Reset clears nothing) | "clear-current-only" (Reset clears the
\* key it stopped on only) | "no-lower-check" (the clear runs at curr_keyno == -1 too) | "no-dedup-clear"
\* (check_key_vals drops a key without clearing it) | "fix-clear-at-open" (candidate fix for H1: the first-open
\* path clears the keys it is about to overwrite) | "end-no-clear" (scan_end_scan without the clear)
CONSTANTS K,      \* key ranges of the scan (indx_info->key_info.key_cnt)
  P,              \* passes: the outer rows of the NL join
  MinMax,         \* the scan is a MIN/MAX-only scan (ACCESS_SPEC_FLAG_ONLY_MIN_MAX_SCAN): it may go backward
  Covered,        \* the index covers the query (a MIN/MAX-only scan then reads one key: key_limit_upper = 1)
  Mutant

VARIABLES cur,    \* curr_keyno: -1 before a pass opens, 0..kc-1 reading, kc+1 after EndKeys
  kc,             \* key_cnt after check_key_vals
  slot,           \* key_vals[i].key1/key2 of key i (one slot for the pair)
  leaked,         \* ghost: owned buffers overwritten by an Open (the CBRD-28203 leak)
  badFree,        \* ghost: a clear freed a stale slot
  pass,           \* passes opened
  ended,          \* scan_end_scan ran
  stopped         \* ghost: a pass was reset before its keys' end (witness)

vars == <<cur, kc, slot, leaked, badFree, pass, ended, stopped>>

Keys == 1..K
Owned == {i \in Keys : slot[i] = "own"}

\* the clear of the keys of a stopped pass (scan_clear_index_key_vals (); merge-base inline in scan_end_scan and
\* scan_switch_index_partition): every key below key_cnt
\* @type: (Int -> Str) => (Int -> Str);
ClearAll(s) == [i \in Keys |-> IF i <= kc THEN (IF s[i] = "own" THEN "null" ELSE s[i]) ELSE s[i]]
\* @type: (Int -> Str) => Bool;
BadClear(s) == \E i \in Keys : i <= kc /\ s[i] = "stale"
InRange == cur >= 0 /\ cur < kc
\* the guard the clear runs under
Guard == IF Mutant = "no-lower-check" THEN cur < kc ELSE InRange

Init ==
  /\ cur = -1 /\ kc = K
  /\ slot = [i \in Keys |-> "stale"]
  /\ leaked = 0 /\ badFree = FALSE /\ pass = 0 /\ ended = FALSE /\ stopped = FALSE

\* scan_get_index_oidset at curr_keyno == -1: the keys are made afresh; some own a buffer (a multi-column key), some
\* not (NA_NA, INF_INF, a one-column key); check_key_vals keeps n of them
Open ==
  /\ ~ended /\ cur = -1 /\ pass < P
  /\ \E own \in SUBSET Keys, n \in 1..K :
       /\ leaked' = leaked + (IF Mutant = "fix-clear-at-open" THEN 0 ELSE Cardinality(Owned))
       /\ kc' = n
       \* the kept keys are 1..n; a dropped key is cleared and the tail nulled (eliminate_duplicated_keys)
       /\ slot' = [i \in Keys |-> IF i \in own /\ (i <= n \/ Mutant = "no-dedup-clear") THEN "own" ELSE "null"]
  /\ cur' = 0 /\ pass' = pass + 1
  /\ UNCHANGED <<badFree, ended, stopped>>

Advance ==
  /\ ~ended /\ cur >= 0 /\ cur < kc
  /\ cur' = cur + 1
  /\ UNCHANGED <<kc, slot, leaked, badFree, pass, ended, stopped>>

\* the end of a call with curr_keyno == key_cnt (the last key read, or exit_on_error)
EndKeys ==
  /\ ~ended /\ cur = kc
  /\ slot' = ClearAll(slot) /\ badFree' = (badFree \/ BadClear(slot))
  /\ cur' = kc + 1
  /\ UNCHANGED <<kc, leaked, pass, ended, stopped>>

\* exit_on_error: curr_keyno = key_cnt, then EndKeys
Error ==
  /\ ~ended /\ cur >= 0 /\ cur < kc
  /\ cur' = kc
  /\ UNCHANGED <<kc, slot, leaked, badFree, pass, ended, stopped>>

\* scan_reset_scan_block, non-grouped S_INDX_SCAN: the next outer row
Reset ==
  /\ ~ended /\ pass < P /\ cur # kc
  /\ IF Mutant = "merge-base" THEN slot' = slot /\ badFree' = badFree
     ELSE IF Mutant = "clear-current-only"
       THEN /\ slot' = IF InRange THEN [slot EXCEPT ![cur + 1] = IF @ = "own" THEN "null" ELSE @] ELSE slot
            /\ badFree' = badFree
     ELSE IF Guard
       THEN slot' = ClearAll(slot) /\ badFree' = (badFree \/ BadClear(slot))
       ELSE slot' = slot /\ badFree' = badFree
  /\ stopped' = (stopped \/ InRange)
  /\ cur' = -1
  /\ UNCHANGED <<kc, leaked, pass, ended>>

\* scan_switch_index_partition: the keys of the partition left, then the next partition's scan opens anew
Switch ==
  /\ ~ended /\ pass < P /\ cur # kc
  /\ IF Guard
       THEN slot' = ClearAll(slot) /\ badFree' = (badFree \/ BadClear(slot))
       ELSE slot' = slot /\ badFree' = badFree
  /\ cur' = -1
  /\ UNCHANGED <<kc, leaked, pass, ended, stopped>>

\* scan_end_scan
End ==
  /\ ~ended /\ cur # kc
  /\ IF Guard /\ Mutant # "end-no-clear"
       THEN slot' = ClearAll(slot) /\ badFree' = (badFree \/ BadClear(slot))
       ELSE slot' = slot /\ badFree' = badFree
  /\ ended' = TRUE
  /\ UNCHANGED <<cur, kc, leaked, pass, stopped>>

\* qexec_intprt_fnc's MIN/MAX-only scan, after its first row: position S_GO_BACKWARD, and scan_next_index_scan sets
\* curr_keyno = -1 without clearing the keys, then reads again (Open).  A covered scan's key_limit_upper = 1 has
\* ended the keys at the first key (EndKeys); a scan that is not covered may be on any key.
GoBackward ==
  /\ MinMax /\ ~ended /\ pass < P /\ cur >= 0 /\ cur # kc
  /\ (Covered => cur = kc + 1)
  /\ stopped' = (stopped \/ InRange)
  /\ cur' = -1
  /\ UNCHANGED <<kc, slot, leaked, badFree, pass, ended>>

\* scan_start_scan after scan_end_scan: the next partition of a partitioned class (qexec_init_next_partition) or the
\* next execution of the plan opens the same INDX_SCAN_ID again: curr_keyno = -1, nothing cleared
Start ==
  /\ ended /\ pass < P
  /\ ended' = FALSE /\ cur' = -1
  /\ UNCHANGED <<kc, slot, leaked, badFree, pass, stopped>>

Next == Open \/ Advance \/ EndKeys \/ Error \/ Reset \/ Switch \/ End \/ GoBackward \/ Start \/ (ended /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
  /\ cur \in -1..(K + 1) /\ kc \in 1..K
  /\ slot \in [Keys -> {"stale", "null", "own"}]
  /\ leaked \in Nat /\ badFree \in BOOLEAN /\ pass \in 0..P /\ ended \in BOOLEAN /\ stopped \in BOOLEAN

\* C1 (JIRA Expected Result, PR Purpose): no pass leaves a key buffer for the next pass to overwrite
NoLeak == leaked = 0
\* C2 (JIRA Expected Result: "해제되지 않은 메모리가 남지 않음"): when the scan ends every key buffer is freed
NoneOwnedAtEnd == ended => Owned = {}
\* C3 (PR Implementation: no double free; the clear frees only keys the scan made): no clear frees a stale slot
NoBadFree == ~badFree
\* the slots above key_cnt own nothing (eliminate_duplicated_keys clears and nulls them)
TailClear == cur >= 0 => \A i \in Keys : i > kc => slot[i] # "own"

NotStopped == ~stopped
NotEnded == ~ended

IndInv ==
  /\ TypeOK
  /\ NoLeak
  /\ NoBadFree
  /\ NoneOwnedAtEnd
  /\ TailClear
  /\ cur <= kc + 1
  \* a pass not open holds no buffer; the clear guard reaches every buffer of an open pass
  /\ (cur = -1 \/ cur = kc + 1) => Owned = {}
  /\ (cur >= 0 => \A i \in Keys : slot[i] # "stale")

CInit == K = 3 /\ P = 4 /\ MinMax = FALSE /\ Covered = FALSE /\ Mutant = "none"
=============================================================================
