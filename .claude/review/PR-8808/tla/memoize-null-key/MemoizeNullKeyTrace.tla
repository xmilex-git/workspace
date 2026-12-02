------------------------ MODULE MemoizeNullKeyTrace ------------------------
(***************************************************************************)
(* Trace validation of PR #8808 commits 4 & 5 (HEAD b59b870bf8) against    *)
(* live CS-mode TLATRACE logs recorded on the add-only instrumented        *)
(* optdebug build (`src/query/memoize.cpp`, `src/query/query_executor.c`). *)
(***************************************************************************)
EXTENDS Integers, Sequences, MemoizeNullKeyTraceData

CONSTANT TraceLog

VARIABLES idx, inited, nullEnds, nullEnded, firstNullSeen, firstNullPending,
          hit, miss, fastHits, joinNullSkips, issPassArmed

vars == <<idx, inited, nullEnds, nullEnded, firstNullSeen, firstNullPending,
          hit, miss, fastHits, joinNullSkips, issPassArmed>>

TInit ==
  /\ idx = 0
  /\ inited = FALSE
  /\ nullEnds = FALSE
  /\ nullEnded = FALSE
  /\ firstNullSeen = FALSE
  /\ firstNullPending = FALSE
  /\ hit = 0
  /\ miss = 0
  /\ fastHits = 0
  /\ joinNullSkips = 0
  /\ issPassArmed = 0

Ev == TraceLog[idx + 1]

\* QPROC_SINGLE_FETCH: 0=NO_SINGLE_INNER, 1=SINGLE_INNER, 2=SINGLE_OUTER, 3=NO_SINGLE_OUTER
\* RANGE_TYPE: 1=R_KEY, 2=R_RANGE, 3=R_KEYLIST, 4=R_RANGELIST
StepMemoInit ==
  /\ Ev.a = "MemoInit"
  /\ LET ne == (Ev.null_ends = 1)
     IN /\ ne => (Ev.sf \in {0, 1} /\ Ev.iss = 0 /\ Ev.kcnt = 1 /\ (Ev.midx = 1 \/ Ev.rtype = 1))
        /\ inited' = TRUE
        /\ nullEnds' = ne
        /\ nullEnded' = FALSE
        /\ firstNullSeen' = FALSE
        /\ firstNullPending' = FALSE
        /\ hit' = 0
        /\ miss' = 0
  /\ UNCHANGED <<fastHits, joinNullSkips, issPassArmed>>

StepMemoGetNullFirst ==
  /\ Ev.a = "MemoGetNullFirst"
  /\ inited /\ nullEnds /\ ~nullEnded /\ ~firstNullSeen
  /\ Ev.hit = hit /\ Ev.miss = miss
  /\ nullEnded' = TRUE
  /\ firstNullSeen' = TRUE
  /\ firstNullPending' = TRUE
  /\ UNCHANGED <<inited, nullEnds, hit, miss, fastHits, joinNullSkips, issPassArmed>>

StepMemoGetNullFast ==
  /\ Ev.a = "MemoGetNullFast"
  /\ inited /\ nullEnds /\ nullEnded /\ firstNullSeen /\ ~firstNullPending
  /\ Ev.hit = hit + 1 /\ Ev.miss = miss
  /\ hit' = Ev.hit
  /\ fastHits' = fastHits + 1
  /\ UNCHANGED <<inited, nullEnds, nullEnded, firstNullSeen, firstNullPending, miss, joinNullSkips, issPassArmed>>

StepMemoGetMap ==
  /\ Ev.a = "MemoGetMap"
  /\ inited
  \* Once m_null_ended is set (after the first NULL row completes its lookup), a NULL value must never reach map lookup
  /\ (nullEnds /\ nullEnded /\ Ev.null_val = 1) => firstNullPending
  /\ (Ev.res = 0) => (Ev.miss = miss + 1 /\ Ev.hit = hit)
  /\ (Ev.res \in {1, 2}) => (Ev.hit = hit + 1 /\ Ev.miss = miss)
  /\ firstNullPending' = FALSE
  /\ hit' = Ev.hit
  /\ miss' = Ev.miss
  /\ UNCHANGED <<inited, nullEnds, nullEnded, firstNullSeen, fastHits, joinNullSkips, issPassArmed>>

StepMemoHasKeyNullFast ==
  /\ Ev.a = "MemoHasKeyNullFast"
  /\ inited /\ nullEnds /\ nullEnded /\ firstNullSeen
  /\ UNCHANGED <<inited, nullEnds, nullEnded, firstNullSeen, firstNullPending, hit, miss, fastHits, joinNullSkips, issPassArmed>>

StepMemoHasKeyMap ==
  /\ Ev.a = "MemoHasKeyMap"
  /\ inited
  \* Once m_null_ended is set, has_key() on a NULL m_null_ends must take MemoHasKeyNullFast, never map lookup
  /\ ~(nullEnds /\ nullEnded /\ Ev.null_val = 1)
  /\ UNCHANGED <<inited, nullEnds, nullEnded, firstNullSeen, firstNullPending, hit, miss, fastHits, joinNullSkips, issPassArmed>>

StepMemoPutNull ==
  /\ Ev.a = "MemoPutNull"
  /\ inited
  /\ UNCHANGED <<inited, nullEnds, nullEnded, firstNullSeen, firstNullPending, hit, miss, fastHits, joinNullSkips, issPassArmed>>

StepBatchArm ==
  /\ Ev.a = "BatchArm"
  \* Commit 4: whenever use_iss != 0 (p3=1) on an armed batch (p1=1), batch->pass (p2=1) MUST be set
  /\ (Ev.p3 = 1 /\ Ev.p1 = 1) => (Ev.p2 = 1)
  /\ issPassArmed' = IF Ev.p3 = 1 /\ Ev.p2 = 1 THEN issPassArmed + 1 ELSE issPassArmed
  /\ UNCHANGED <<inited, nullEnds, nullEnded, firstNullSeen, firstNullPending, hit, miss, fastHits, joinNullSkips>>

StepBatchAddJoinNull ==
  /\ Ev.a = "BatchAddJoinNull"
  /\ Ev.p1 >= 0 /\ Ev.p2 >= 0
  /\ joinNullSkips' = joinNullSkips + 1
  /\ UNCHANGED <<inited, nullEnds, nullEnded, firstNullSeen, firstNullPending, hit, miss, fastHits, issPassArmed>>

TNext ==
  /\ idx < Len(TraceLog)
  /\ idx' = idx + 1
  /\ \/ StepMemoInit
     \/ StepMemoGetNullFirst
     \/ StepMemoGetNullFast
     \/ StepMemoGetMap
     \/ StepMemoHasKeyNullFast
     \/ StepMemoHasKeyMap
     \/ StepMemoPutNull
     \/ StepBatchArm
     \/ StepBatchAddJoinNull

TSpec == TInit /\ [][TNext]_vars

TraceNotDone == idx < Len(TraceLog)
=============================================================================
