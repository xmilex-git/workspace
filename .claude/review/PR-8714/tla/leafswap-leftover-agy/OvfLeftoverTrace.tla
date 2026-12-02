-------------------------- MODULE OvfLeftoverTrace --------------------------
(***************************************************************************)
(* Trace validation spec for PR 8714 (CBRD-28214): consumes recorded      *)
(* TLATRACE logs from the instrumented build (preserving file line order)  *)
(* and rejects corrupted runs where crash, keep_last, or page is broken.   *)
(***************************************************************************)
EXTENDS Naturals, Sequences, TLC, OvfLeftoverTraceData

CONSTANTS TraceKind, CorruptMode

ASSUME TraceKind \in {"Direct", "Split"}
ASSUME CorruptMode \in {"none", "no_crash", "wrong_keep_last", "wrong_page"}

VARIABLES idx, pendOid, pendPage, crashed, hasLeftover, leftoverOid, leftoverPage

tvars == <<idx, pendOid, pendPage, crashed, hasLeftover, leftoverOid, leftoverPage>>

RawTrace == IF TraceKind = "Direct" THEN DirectTrace ELSE SplitTrace

FirstCrashIdx(s) == CHOOSE k \in DOMAIN s : s[k].act = "CrashAfterSwap"
FirstSplitIdx(s) == CHOOSE k \in DOMAIN s : s[k].act = "SplitKeepLast"
FirstHitIdx(s) == CHOOSE k \in DOMAIN s : s[k].act = "LeftoverCheck" /\ s[k].hit = 1

Trace ==
  IF CorruptMode = "none" THEN RawTrace
  ELSE IF CorruptMode = "no_crash" THEN
       LET k == FirstCrashIdx(RawTrace) IN
       SubSeq(RawTrace, 1, k - 1) \o SubSeq(RawTrace, k + 1, Len(RawTrace))
  ELSE IF CorruptMode = "wrong_keep_last" THEN
       LET k == FirstSplitIdx(RawTrace) IN
       [RawTrace EXCEPT ![k].keep_last = 0]
  ELSE
       LET k == FirstHitIdx(RawTrace) IN
       [RawTrace EXCEPT ![k].page = @ + 1]

RemovalPurpose(p) == p \in {5, 6, 7, 10}

Init ==
  /\ idx = 0
  /\ pendOid = 0
  /\ pendPage = 0
  /\ crashed = FALSE
  /\ hasLeftover = FALSE
  /\ leftoverOid = 0
  /\ leftoverPage = 0

StepSwap(e) ==
  /\ e.oid > 0 /\ e.moved > 0 /\ e.page > 0 /\ e.oid > e.moved
  /\ pendOid' = e.oid
  /\ pendPage' = e.page
  /\ crashed' = FALSE
  /\ hasLeftover' = FALSE
  /\ leftoverOid' = 0
  /\ leftoverPage' = 0

StepCrashAfterSwap(e) ==
  /\ pendOid # 0 /\ e.oid = pendOid /\ e.page = pendPage
  /\ pendOid' = 0
  /\ pendPage' = 0
  /\ crashed' = TRUE
  /\ hasLeftover' = TRUE
  /\ leftoverOid' = e.oid
  /\ leftoverPage' = e.page

StepSplitKeepLast(e) ==
  /\ (hasLeftover /\ e.page = leftoverPage) =>
       /\ e.keep_last = 1
       /\ e.has_next = 1
       /\ e.last_oid = leftoverOid
       /\ e.last_oid > e.next_sep
       /\ e.sep_oid < e.last_oid
       /\ e.split_at <= e.num_objects - 2
  /\ (e.keep_last = 1) =>
       /\ e.has_next = 1
       /\ e.last_oid > e.next_sep
       /\ e.split_at <= e.num_objects - 2
  /\ UNCHANGED <<pendOid, pendPage, crashed, hasLeftover, leftoverOid, leftoverPage>>

StepLeftoverCheck(e) ==
  /\ RemovalPurpose(e.purpose)
  /\ IF e.hit = 1
     THEN /\ crashed /\ hasLeftover
          /\ e.oid = leftoverOid /\ e.page = leftoverPage
          /\ hasLeftover' = FALSE
          /\ leftoverOid' = 0
          /\ leftoverPage' = 0
          /\ UNCHANGED <<pendOid, pendPage, crashed>>
     ELSE /\ ~(hasLeftover /\ e.oid = leftoverOid /\ e.page = leftoverPage)
          /\ UNCHANGED <<pendOid, pendPage, crashed, hasLeftover, leftoverOid, leftoverPage>>

StepDirLookup(e) ==
  /\ (e.found = 0 /\ RemovalPurpose(e.purpose)) => e.pages_read <= 4
  /\ ~(e.found = 0 /\ RemovalPurpose(e.purpose) /\ hasLeftover /\ e.oid = leftoverOid)
  /\ UNCHANGED <<pendOid, pendPage, crashed, hasLeftover, leftoverOid, leftoverPage>>

StepKeyDumpSummary(e) ==
  /\ e.found = 1
  /\ ~hasLeftover
  /\ UNCHANGED <<pendOid, pendPage, crashed, hasLeftover, leftoverOid, leftoverPage>>

Next ==
  /\ idx < Len(Trace)
  /\ LET e == Trace[idx + 1] IN
     /\ idx' = idx + 1
     /\ IF e.act = "Swap" THEN StepSwap(e)
        ELSE IF e.act = "CrashAfterSwap" THEN StepCrashAfterSwap(e)
        ELSE IF e.act = "SplitKeepLast" THEN StepSplitKeepLast(e)
        ELSE IF e.act = "LeftoverCheck" THEN StepLeftoverCheck(e)
        ELSE IF e.act = "DirLookup" THEN StepDirLookup(e)
        ELSE IF e.act = "KeyDumpSummary" THEN StepKeyDumpSummary(e)
        ELSE FALSE

Spec == Init /\ [][Next]_tvars

TraceNotDone == idx < Len(Trace)
=============================================================================
