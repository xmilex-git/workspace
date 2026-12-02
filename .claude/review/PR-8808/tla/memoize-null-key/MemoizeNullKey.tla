------------------------ MODULE MemoizeNullKey ------------------------
(***************************************************************************)
(* PR #8808 (CBRD-28032), commits 4 & 5 (HEAD b59b870bf8):                 *)
(*   - memoize::null_ends_scan() eligibility (src/query/memoize.cpp:492)   *)
(*   - m_null_ends / m_null_ended fast path in storage::get() (L654-668)   *)
(*     and storage::has_key() (L758-762) across INNER / OUTER / SEMI /     *)
(*     ANTI re-entry (has_range clearing), insert_stopped, multi-col keys, *)
(*     and sq_batch early-flush ordering                                   *)
(*   - qexec_nl_batch_arm() use_iss != 0 in batch->pass (L13598-13600)     *)
(*   - qexec_nl_batch_add() join_null before has_key() (L14022-14025)      *)
(***************************************************************************)
EXTENDS Integers, FiniteSets

CONSTANTS N,          \* outer rows per run (main: 3, scale-1: 4)
          K2Max,      \* distinct 2nd-column values (2)
          Budget,     \* memoize map key budget before insert_stopped (main: 1, scale-1: 2)
          Mutant      \* "none" | "allow_outer" | "allow_iss" | "allow_rrange"
                      \* | "keep_has_range" | "skip_first_null"
                      \* | "haskey_ignores_null" | "haskey_before_joinnull"
                      \* | "iss_not_pass"

\* apalache-type: N Int
\* apalache-type: K2Max Int
\* apalache-type: Budget Int
\* apalache-type: Mutant Str
\* apalache-type: joinMode Str
\* apalache-type: scanShape Str
\* apalache-type: useSq Bool
\* apalache-type: hasJoinDbval Bool
\* apalache-type: k1 Int -> Int
\* apalache-type: k2 Int -> Int
\* apalache-type: key2Err Bool
\* apalache-type: issMatchOnNull Bool
\* apalache-type: phase Str
\* apalache-type: r Int
\* apalache-type: step Str
\* apalache-type: nullEnds Bool
\* apalache-type: nullEnded Bool
\* apalache-type: batchPass Bool
\* apalache-type: keyChanged Bool
\* apalache-type: hasRange Bool
\* apalache-type: singleFetched Bool
\* apalache-type: insertStopped Bool
\* apalache-type: disabled Bool
\* apalache-type: map Int -> Int
\* apalache-type: mapSize Int
\* apalache-type: sqHeld Int
\* apalache-type: emitted Int -> Int
\* apalache-type: firstNullScanned Bool
\* apalache-type: firstNullK2 Int
\* apalache-type: hit Int
\* apalache-type: miss Int
\* apalache-type: nullFastHits Int
\* apalache-type: multiColFastHits Int
\* apalache-type: stoppedFastHits Int
\* apalache-type: antiReentries Int
\* apalache-type: sqEarlyFlushes Int
\* apalache-type: joinNullSkips Int
\* apalache-type: wastedHasKey Int
\* apalache-type: sqOrderViolated Bool

CInit ==
  /\ N = 3
  /\ K2Max = 2
  /\ Budget = 1
  /\ Mutant = "none"

VARIABLES joinMode, scanShape, useSq, hasJoinDbval,
          k1, k2, key2Err, issMatchOnNull,
          phase, r, step,
          nullEnds, nullEnded, batchPass,
          keyChanged, hasRange, singleFetched,
          insertStopped, disabled, map, mapSize, sqHeld,
          emitted, firstNullScanned, firstNullK2,
          hit, miss, nullFastHits, multiColFastHits, stoppedFastHits,
          antiReentries, sqEarlyFlushes, joinNullSkips,
          wastedHasKey, sqOrderViolated

cfgVars == <<joinMode, scanShape, useSq, hasJoinDbval, k1, k2, key2Err, issMatchOnNull>>
runVars == <<phase, r, step, nullEnds, nullEnded, batchPass,
             keyChanged, hasRange, singleFetched,
             insertStopped, disabled, map, mapSize, sqHeld,
             emitted, firstNullScanned, firstNullK2,
             hit, miss, nullFastHits, multiColFastHits, stoppedFastHits,
             antiReentries, sqEarlyFlushes, joinNullSkips,
             wastedHasKey, sqOrderViolated>>
vars == <<joinMode, scanShape, useSq, hasJoinDbval, k1, k2, key2Err, issMatchOnNull,
          phase, r, step, nullEnds, nullEnded, batchPass,
          keyChanged, hasRange, singleFetched,
          insertStopped, disabled, map, mapSize, sqHeld,
          emitted, firstNullScanned, firstNullK2,
          hit, miss, nullFastHits, multiColFastHits, stoppedFastHits,
          antiReentries, sqEarlyFlushes, joinNullSkips,
          wastedHasKey, sqOrderViolated>>

Rows == 1..N
K1Vals == 0..2     \* 0 = NULL, 1 = matching non-NULL, 2 = non-matching non-NULL
K2Vals == 1..K2Max
KeyId(a, b) == a * (K2Max + 1) + b
AllKeys == { KeyId(a, b) : a \in K1Vals, b \in K2Vals }
JoinModes == {"inner", "outer", "semi", "anti"}
ScanShapes == {"r_key", "r_range", "midx_key", "midx_range", "iss", "keylist"}

\* ---- Spec-level eligibility predicates (memoize.cpp:492-525, query_executor.c:13598-13600) ----
SpecNullEnds(jm, ss) ==
  /\ jm \in {"inner", "semi", "anti"}
  /\ ss \in {"r_key", "midx_key", "midx_range"}

CodeNullEnds(jm, ss) ==
  /\ jm \in (IF Mutant = "allow_outer" THEN JoinModes ELSE {"inner", "semi", "anti"})
  /\ ss \in (IF Mutant = "allow_iss" THEN {"r_key", "midx_key", "midx_range", "iss"}
             ELSE IF Mutant = "allow_rrange" THEN {"r_key", "midx_key", "midx_range", "r_range"}
             ELSE {"r_key", "midx_key", "midx_range"})

CodeBatchPass(ss) ==
  IF Mutant = "iss_not_pass"
    THEN ss = "keylist"
    ELSE ss \in {"iss", "keylist"}

\* ---- Reference unoptimized semantics for outer row idx ----
\* On 1-col R_RANGE, scan_regu_key_to_index_key evaluates key2 before checking DB_IS_NULL(key1).
\* On F_MIDXKEY (midx_key / midx_range), scan_dbvals_to_midxkey stops at 1st NULL operand before key2.
RefRowError(idx) ==
  scanShape = "r_range" /\ key2Err /\ k1[idx] = 0 /\ k2[idx] = 2

RawMatch(idx) ==
  IF k1[idx] = 0
    THEN IF scanShape = "iss" /\ issMatchOnNull THEN 1 ELSE 0
    ELSE IF k1[idx] = 1 THEN 2 ELSE 0

RefEmits(idx) ==
  LET raw == RawMatch(idx)
  IN IF joinMode = "inner" THEN raw
     ELSE IF joinMode = "outer" THEN IF raw > 0 THEN raw ELSE 1
     ELSE IF joinMode = "semi" THEN IF raw > 0 THEN 1 ELSE 0
     ELSE IF raw > 0 THEN 0 ELSE 1

StoredValFor(idx) ==
  LET raw == RawMatch(idx)
  IN IF joinMode = "anti" THEN IF raw > 0 THEN 1 ELSE 0
     ELSE RefEmits(idx)

HasErrorBefore(lim) ==
  \E j \in Rows : j < lim /\ RefRowError(j)

HasAnyError ==
  \E j \in Rows : RefRowError(j)

\* ---- storage::has_key() helper (memoize.cpp:752-780) ----
HasKeyFor(kv1, kv2) ==
  IF disabled THEN FALSE
  ELSE IF Mutant /= "haskey_ignores_null" /\ nullEnded /\ nullEnds /\ kv1 = 0 THEN TRUE
  ELSE map[KeyId(kv1, kv2)] /= -1

\* ---- Init ----
Init ==
  /\ joinMode \in JoinModes
  /\ scanShape \in ScanShapes
  /\ useSq \in BOOLEAN
  /\ hasJoinDbval \in BOOLEAN
  /\ k1 \in [Rows -> K1Vals]
  /\ k2 \in [Rows -> K2Vals]
  /\ key2Err \in BOOLEAN
  /\ issMatchOnNull \in BOOLEAN
  \* Keep state space focused: sq_batch only applies to inner joins; key2Err only meaningful on r_range
  /\ useSq => (joinMode = "inner")
  /\ key2Err => (scanShape = "r_range")
  /\ issMatchOnNull => (scanShape = "iss")
  /\ phase = "run"
  /\ r = 1
  /\ step = "batch_add"
  /\ nullEnds = CodeNullEnds(joinMode, scanShape)
  /\ nullEnded = IF Mutant = "skip_first_null" THEN TRUE ELSE FALSE
  /\ batchPass = CodeBatchPass(scanShape)
  /\ keyChanged = FALSE
  /\ hasRange = FALSE
  /\ singleFetched = FALSE
  /\ insertStopped = FALSE
  /\ disabled = FALSE
  /\ map = [k \in AllKeys |-> -1]
  /\ mapSize = 0
  /\ sqHeld = 0
  /\ emitted = [j \in Rows |-> 0]
  /\ firstNullScanned = FALSE
  /\ firstNullK2 = 0
  /\ hit = 0
  /\ miss = 0
  /\ nullFastHits = 0
  /\ multiColFastHits = 0
  /\ stoppedFastHits = 0
  /\ antiReentries = 0
  /\ sqEarlyFlushes = 0
  /\ joinNullSkips = 0
  /\ wastedHasKey = 0
  /\ sqOrderViolated = FALSE

\* ---- Step 1: qexec_nl_batch_add + sq_batch early-flush check ----
StepBatchAdd ==
  /\ phase = "run"
  /\ r <= N
  /\ step = "batch_add"
  /\ LET joinNull == hasJoinDbval /\ k1[r] = 0
         hk == HasKeyFor(k1[r], k2[r])
         doEarlyFlush == useSq /\ sqHeld > 0 /\ hk
     IN /\ wastedHasKey' = IF Mutant = "haskey_before_joinnull" /\ joinNull
                             THEN wastedHasKey + 1 ELSE wastedHasKey
        /\ joinNullSkips' = IF Mutant /= "haskey_before_joinnull" /\ joinNull
                              THEN joinNullSkips + 1 ELSE joinNullSkips
        /\ sqHeld' = IF doEarlyFlush THEN 0 ELSE sqHeld
        /\ sqEarlyFlushes' = IF doEarlyFlush THEN sqEarlyFlushes + 1 ELSE sqEarlyFlushes
        /\ keyChanged' = TRUE
        /\ singleFetched' = FALSE
        /\ step' = "memo_get"
  /\ UNCHANGED <<cfgVars, phase, r, nullEnds, nullEnded, batchPass, hasRange,
                 insertStopped, disabled, map, mapSize, emitted,
                 firstNullScanned, firstNullK2, hit, miss,
                 nullFastHits, multiColFastHits, stoppedFastHits,
                 antiReentries, sqOrderViolated>>

\* ---- Step 2a: storage::get() null-key fast path (memoize.cpp:654-665) ----
StepMemoGetNullFast ==
  /\ phase = "run"
  /\ r <= N
  /\ step = "memo_get"
  /\ keyChanged /\ nullEnds /\ ~disabled /\ k1[r] = 0 /\ nullEnded
  /\ keyChanged' = FALSE
  /\ hasRange' = IF Mutant = "keep_has_range" THEN hasRange ELSE FALSE
  /\ hit' = hit + 1
  /\ nullFastHits' = nullFastHits + 1
  /\ multiColFastHits' = IF firstNullK2 > 0 /\ k2[r] /= firstNullK2
                           THEN multiColFastHits + 1 ELSE multiColFastHits
  /\ stoppedFastHits' = IF insertStopped THEN stoppedFastHits + 1 ELSE stoppedFastHits
  /\ sqOrderViolated' = IF useSq /\ sqHeld > 0 THEN TRUE ELSE sqOrderViolated
  /\ IF joinMode = "anti"
       THEN /\ emitted' = [emitted EXCEPT ![r] = @ + 1]
            /\ singleFetched' = TRUE
            /\ step' = "reenter_anti"
            /\ r' = r
       ELSE /\ emitted' = emitted
            /\ singleFetched' = IF joinMode = "semi" THEN TRUE ELSE singleFetched
            /\ step' = "batch_add"
            /\ r' = r + 1
  /\ UNCHANGED <<cfgVars, phase, nullEnds, nullEnded, batchPass,
                 insertStopped, disabled, map, mapSize, sqHeld,
                 firstNullScanned, firstNullK2, miss,
                 antiReentries, sqEarlyFlushes, joinNullSkips, wastedHasKey>>

\* ---- Step 2b: storage::get() map lookup + real scan (incl. first NULL row) ----
StepMemoGetNormal ==
  /\ phase = "run"
  /\ r <= N
  /\ step = "memo_get"
  /\ keyChanged
  /\ ~(nullEnds /\ ~disabled /\ k1[r] = 0 /\ nullEnded)
  /\ LET isFirstNull == nullEnds /\ ~disabled /\ k1[r] = 0 /\ ~nullEnded
         key == KeyId(k1[r], k2[r])
         cached == map[key]
     IN /\ nullEnded' = IF isFirstNull THEN TRUE ELSE nullEnded
        /\ firstNullScanned' = IF isFirstNull THEN TRUE ELSE firstNullScanned
        /\ firstNullK2' = IF isFirstNull THEN k2[r] ELSE firstNullK2
        /\ keyChanged' = FALSE
        /\ IF ~disabled /\ cached /= -1
             THEN \* Map hit
                  /\ hit' = hit + 1
                  /\ miss' = miss
                  /\ phase' = phase
                  /\ map' = map
                  /\ mapSize' = mapSize
                  /\ insertStopped' = insertStopped
                  /\ sqHeld' = sqHeld
                  /\ IF cached = 0
                       THEN \* Cached nullptr (ENDED)
                            /\ hasRange' = FALSE
                            /\ IF joinMode = "anti"
                                 THEN /\ emitted' = [emitted EXCEPT ![r] = @ + 1]
                                      /\ singleFetched' = TRUE
                                      /\ step' = "reenter_anti"
                                      /\ r' = r
                                 ELSE /\ emitted' = emitted
                                      /\ singleFetched' = IF joinMode = "semi" THEN TRUE ELSE singleFetched
                                      /\ step' = "batch_add"
                                      /\ r' = r + 1
                       ELSE \* Cached non-empty match
                            /\ IF joinMode = "anti"
                                 THEN \* ANTI drops outer on cached match and leaves hasRange = TRUE (CBRD-27465)
                                      /\ hasRange' = TRUE
                                      /\ emitted' = emitted
                                      /\ singleFetched' = TRUE
                                      /\ step' = "batch_add"
                                      /\ r' = r + 1
                                 ELSE /\ hasRange' = FALSE
                                      /\ emitted' = [emitted EXCEPT ![r] = @ + cached]
                                      /\ singleFetched' = IF joinMode = "semi" THEN TRUE ELSE singleFetched
                                      /\ step' = "batch_add"
                                      /\ r' = r + 1
             ELSE \* Map miss -> execute real scan
                  /\ hit' = hit
                  /\ miss' = miss + 1
                  /\ hasRange' = FALSE
                  /\ IF RefRowError(r)
                       THEN /\ phase' = "error"
                            /\ step' = "done"
                            /\ r' = r
                            /\ emitted' = emitted
                            /\ singleFetched' = singleFetched
                            /\ map' = map
                            /\ mapSize' = mapSize
                            /\ insertStopped' = insertStopped
                            /\ sqHeld' = sqHeld
                       ELSE LET e == RefEmits(r)
                                sv == StoredValFor(r)
                                canStore == ~disabled /\ ~insertStopped /\ mapSize < Budget
                            IN /\ phase' = phase
                               /\ map' = IF canStore THEN [map EXCEPT ![key] = sv] ELSE map
                               /\ mapSize' = IF canStore THEN mapSize + 1 ELSE mapSize
                               /\ insertStopped' = IF ~disabled /\ (~canStore \/ mapSize + 1 >= Budget)
                                                     THEN TRUE ELSE insertStopped
                               /\ sqHeld' = IF useSq /\ e > 0 THEN sqHeld + 1 ELSE sqHeld
                               /\ emitted' = [emitted EXCEPT ![r] = @ + e]
                               /\ IF joinMode = "anti" /\ e = 1
                                    THEN /\ singleFetched' = TRUE
                                         /\ step' = "reenter_anti"
                                         /\ r' = r
                                    ELSE /\ singleFetched' = IF joinMode = "semi" THEN TRUE ELSE singleFetched
                                         /\ step' = "batch_add"
                                         /\ r' = r + 1
  /\ UNCHANGED <<cfgVars, nullEnds, batchPass, disabled,
                 nullFastHits, multiColFastHits, stoppedFastHits,
                 antiReentries, sqEarlyFlushes, joinNullSkips,
                 wastedHasKey, sqOrderViolated>>

\* ---- Step 3: ANTIJOIN re-entry after surviving outer row was emitted ----
StepReenterAnti ==
  /\ phase = "run"
  /\ r <= N
  /\ step = "reenter_anti"
  /\ joinMode = "anti"
  /\ ~keyChanged
  /\ IF hasRange
       THEN \* CBRD-27465 hazard: stale hasRange answers ENDED a second time -> double emit!
            /\ hasRange' = FALSE
            /\ emitted' = [emitted EXCEPT ![r] = @ + 1]
            /\ antiReentries' = antiReentries + 1
       ELSE \* Normal: get() returns NOT_FOUND -> scan_next_scan sees singleFetched -> S_END
            /\ hasRange' = FALSE
            /\ emitted' = emitted
            /\ antiReentries' = antiReentries + 1
  /\ r' = r + 1
  /\ step' = "batch_add"
  /\ UNCHANGED <<cfgVars, phase, nullEnds, nullEnded, batchPass,
                 keyChanged, singleFetched, insertStopped, disabled,
                 map, mapSize, sqHeld, firstNullScanned, firstNullK2,
                 hit, miss, nullFastHits, multiColFastHits, stoppedFastHits,
                 sqEarlyFlushes, joinNullSkips, wastedHasKey, sqOrderViolated>>

\* ---- Finish when all N outer rows processed ----
StepFinish ==
  /\ phase = "run"
  /\ r = N + 1
  /\ step = "batch_add"
  /\ phase' = "done"
  /\ step' = "done"
  /\ sqHeld' = 0
  /\ UNCHANGED <<cfgVars, r, nullEnds, nullEnded, batchPass,
                 keyChanged, hasRange, singleFetched, insertStopped, disabled,
                 map, mapSize, emitted, firstNullScanned, firstNullK2,
                 hit, miss, nullFastHits, multiColFastHits, stoppedFastHits,
                 antiReentries, sqEarlyFlushes, joinNullSkips,
                 wastedHasKey, sqOrderViolated>>

StepTerm ==
  /\ phase \in {"done", "error"}
  /\ UNCHANGED vars

Next ==
  \/ StepBatchAdd
  \/ StepMemoGetNullFast
  \/ StepMemoGetNormal
  \/ StepReenterAnti
  \/ StepFinish
  \/ StepTerm

Spec == Init /\ [][Next]_vars

\* =========================================================================
\* Safety Claims (M1..M4)
\* =========================================================================

\* M1: Exact join semantics & error equivalence with unoptimized baseline
ResultMatchesRef ==
  /\ \A j \in Rows : j < r => (~RefRowError(j) /\ emitted[j] = RefEmits(j))
  /\ (phase = "done") => (\A j \in Rows : emitted[j] = RefEmits(j))

ErrorMatchesRef ==
  /\ (phase = "done") => ~HasAnyError
  /\ (phase = "error") => (r <= N /\ RefRowError(r) /\ ~HasErrorBefore(r))

\* M2: Eligibility soundness & ANTIJOIN re-entry safety
EligibilitySafe ==
  nullEnds = SpecNullEnds(joinMode, scanShape)

AntiReentrySafe ==
  /\ (step = "reenter_anti") => (~hasRange /\ ~keyChanged /\ singleFetched)
  /\ \A j \in Rows : (joinMode = "anti") => emitted[j] <= 1

\* M3: First-null protocol, has_key consistency, and sq_batch order safety
FirstNullScanned ==
  (nullFastHits > 0) => firstNullScanned

HasKeyConsistent ==
  (nullEnds /\ nullEnded /\ ~disabled) =>
    (\A v2 \in K2Vals : HasKeyFor(0, v2) = TRUE)

SqOrderSafe ==
  ~sqOrderViolated

\* M4: Commit 4 batch->pass on ISS & join_null checked before has_key()
IssPassSafe ==
  (scanShape = "iss") => (batchPass /\ ~nullEnds)

NoWastedHasKeyOnJoinNull ==
  wastedHasKey = 0

\* =========================================================================
\* Inductive Invariant (TypeOK + Structural + M1..M4)
\* =========================================================================
TypeOK ==
  /\ joinMode \in JoinModes
  /\ scanShape \in ScanShapes
  /\ useSq \in BOOLEAN /\ hasJoinDbval \in BOOLEAN
  /\ key2Err \in BOOLEAN /\ issMatchOnNull \in BOOLEAN
  /\ useSq => (joinMode = "inner")
  /\ key2Err => (scanShape = "r_range")
  /\ issMatchOnNull => (scanShape = "iss")
  /\ k1 \in [Rows -> K1Vals]
  /\ k2 \in [Rows -> K2Vals]
  /\ phase \in {"run", "done", "error"}
  /\ r \in 1..(N + 1)
  /\ step \in {"batch_add", "memo_get", "reenter_anti", "done"}
  /\ nullEnds \in BOOLEAN /\ nullEnded \in BOOLEAN /\ batchPass \in BOOLEAN
  /\ keyChanged \in BOOLEAN /\ hasRange \in BOOLEAN /\ singleFetched \in BOOLEAN
  /\ insertStopped \in BOOLEAN /\ disabled \in BOOLEAN
  /\ map \in [AllKeys -> -1..2]
  /\ mapSize \in 0..Budget
  /\ sqHeld \in 0..N
  /\ emitted \in [Rows -> 0..2]
  /\ firstNullScanned \in BOOLEAN /\ firstNullK2 \in 0..K2Max
  /\ hit \in Int /\ hit >= 0 /\ miss \in Int /\ miss >= 0
  /\ nullFastHits \in Int /\ nullFastHits >= 0
  /\ multiColFastHits \in Int /\ multiColFastHits >= 0
  /\ stoppedFastHits \in Int /\ stoppedFastHits >= 0
  /\ antiReentries \in Int /\ antiReentries >= 0
  /\ sqEarlyFlushes \in Int /\ sqEarlyFlushes >= 0
  /\ joinNullSkips \in Int /\ joinNullSkips >= 0
  /\ wastedHasKey \in Int /\ wastedHasKey >= 0
  /\ sqOrderViolated \in BOOLEAN

MapSound ==
  /\ \A kv1 \in K1Vals : \A kv2 \in K2Vals :
       LET v == map[KeyId(kv1, kv2)]
       IN v /= -1 =>
            /\ (kv1 = 0 =>
                 /\ ~(scanShape = "r_range" /\ key2Err /\ kv2 = 2)
                 /\ v = (IF joinMode = "anti" THEN IF (scanShape = "iss" /\ issMatchOnNull) THEN 1 ELSE 0
                         ELSE IF joinMode = "inner" THEN IF (scanShape = "iss" /\ issMatchOnNull) THEN 1 ELSE 0
                         ELSE IF joinMode = "semi" THEN IF (scanShape = "iss" /\ issMatchOnNull) THEN 1 ELSE 0
                         ELSE 1))
            /\ (kv1 = 1 =>
                 v = (IF joinMode \in {"inner", "outer"} THEN 2 ELSE 1))
            /\ (kv1 = 2 =>
                 v = (IF joinMode = "outer" THEN 1 ELSE 0))

StructInv ==
  /\ batchPass = (scanShape \in {"iss", "keylist"})
  /\ ~disabled
  /\ (phase = "run") => (step /= "done")
  /\ (phase = "done") => (r = N + 1 /\ step = "done" /\ sqHeld = 0)
  /\ (phase = "error") => (r <= N /\ step = "done")
  /\ (step = "memo_get") => (r <= N /\ keyChanged /\ ~singleFetched)
  /\ (step = "reenter_anti") => (r <= N /\ joinMode = "anti" /\ ~keyChanged /\ ~hasRange /\ singleFetched /\ emitted[r] = 1 /\ ~RefRowError(r) /\ RefEmits(r) = 1)
  /\ (step = "batch_add") => (~keyChanged)
  /\ (hasRange => (joinMode = "anti" /\ step /= "reenter_anti"))
  /\ (nullEnded => (nullEnds /\ firstNullScanned))
  /\ (~useSq => sqHeld = 0)
  /\ sqHeld <= r - 1
  /\ (step = "memo_get" /\ useSq /\ sqHeld > 0 /\ HasKeyFor(k1[r], k2[r])) => FALSE
  /\ \A j \in Rows : (j > r \/ (j = r /\ step /= "reenter_anti")) => emitted[j] = 0
  /\ (step = "batch_add" /\ r <= N) => ~HasErrorBefore(r)
  /\ (step = "memo_get" /\ r <= N) => ~HasErrorBefore(r)
  /\ (step = "reenter_anti" /\ r <= N) => ~HasErrorBefore(r)
  /\ (phase = "run" /\ r = N + 1) => (~HasAnyError /\ step = "batch_add")
  /\ MapSound

IndInv ==
  /\ TypeOK
  /\ StructInv
  /\ ResultMatchesRef
  /\ ErrorMatchesRef
  /\ EligibilitySafe
  /\ AntiReentrySafe
  /\ FirstNullScanned
  /\ HasKeyConsistent
  /\ SqOrderSafe
  /\ IssPassSafe
  /\ NoWastedHasKeyOnJoinNull

\* =========================================================================
\* Witnesses (negated reachability invariants)
\* =========================================================================
NotNullFastMultiCol == ~(multiColFastHits >= 1 /\ phase = "done")
NotAntiReentry == ~(antiReentries >= 1 /\ nullFastHits >= 1 /\ phase = "done")
NotStoppedNullFast == ~(stoppedFastHits >= 1 /\ insertStopped /\ phase = "done")
NotSqEarlyFlush == ~(sqEarlyFlushes >= 1 /\ nullFastHits >= 1 /\ phase = "done")
NotIssPass == ~(scanShape = "iss" /\ batchPass /\ ~nullEnds /\ phase = "done")
NotJoinNullSkip == ~(joinNullSkips >= 1 /\ phase = "done")
NotRRangeErr == ~(scanShape = "r_range" /\ phase = "error")
=============================================================================
