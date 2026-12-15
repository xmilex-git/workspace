-------------------------- MODULE HashJoinPipeline --------------------------
(* CBRD-28345: Streaming hash join pipeline using HASHBUILD_PROC + scan_ptr
   next()-state-machine HashProbe (Scan0 -> HJ1 -> HJ2 -> Consumer) across
   multiple executions of a cached XASL clone.

   Design space constants:
     Mode         "scan_ptr" (HASHBUILD_PROC + scan_ptr HashProbe)
                  | "materialized" (baseline: both inputs & result to list files)
     BudgetPolicy "per_node" (each stage bounded by MemBudget)
                  | "pipeline_cap" (sum of live stages bounded by MemBudget;
                    stage 1 evicts partition 0 when stage 2 needs memory)
     MemBudget    Resident build-tuple capacity per hash table (or pipeline cap)
     Mutant       "none" | "current_materialized" | "latch_unchecked"
                  | "stop_ignores_spill" | "rtf_on_preserved" | "rtf_partial_build"
                  | "no_disarm_xcache" | "swallow_cancel" | "skip_teardown"
                  | "drop_phase2_done" | "no_spill_on_mem_exceed"
                  | "multipass_left_early_null"

   Keys: 0 represents SQL NULL; 1..NK are non-NULL composite join keys.
   Partition function when spilled: even non-null keys -> partition 0 (in-memory
   in Hybrid Hash Join), odd non-null keys -> partition 1 (spilled).
   When b1Skew = TRUE, partition 1 exceeds MemBudget even after splitting and
   runs as 2 build chunks (chunk 1, chunk 2) with a per-probe matched bitmap
   for LEFT / SEMI / ANTI. *)

EXTENDS Integers, FiniteSets

CONSTANTS NR, NK, MaxExec, Mode, BudgetPolicy, MemBudget, Mutant

\* apalache-type: NR Int
\* apalache-type: NK Int
\* apalache-type: MaxExec Int
\* apalache-type: Mode Str
\* apalache-type: BudgetPolicy Str
\* apalache-type: MemBudget Int
\* apalache-type: Mutant Str
\* apalache-type: pc Str
\* apalache-type: execNum Int
\* apalache-type: joinType Str
\* apalache-type: b1Keys Set(Int)
\* apalache-type: b2Keys Set(Int)
\* apalache-type: b1Size Int
\* apalache-type: b2Size Int
\* apalache-type: b1Skew Bool
\* apalache-type: spill1 Bool
\* apalache-type: evictPart0 Bool
\* apalache-type: hasLimit1 Bool
\* apalache-type: waitsPerRow Bool
\* apalache-type: fixedScan Bool
\* apalache-type: permLatchHeld Bool
\* apalache-type: probeStateArmed Bool
\* apalache-type: rtfArmed Bool
\* apalache-type: rtfKeys Set(Int)
\* apalache-type: tempFilesOpen Bool
\* apalache-type: ht1Mem Int
\* apalache-type: ht2Mem Int
\* apalache-type: rowIdx Int
\* apalache-type: spillRows Set(Int)
\* apalache-type: p2Chunk Int
\* apalache-type: p2Pending Set(Int)
\* apalache-type: p2Matched Set(Int)
\* apalache-type: rowKey Int -> Int
\* apalache-type: emitted Set(Int)
\* apalache-type: expected Set(Int)
\* apalache-type: stopped Bool
\* apalache-type: errored Bool
\* apalache-type: cancelled Bool
\* apalache-type: outcome Str
\* apalache-type: probeListWrites Int
\* apalache-type: outputListWrites Int
\* apalache-type: buildListWrites Int
\* apalache-type: spillListWrites Int
\* apalache-type: badRtfDrop Bool
\* apalache-type: latchViolation Bool
\* apalache-type: staleState Bool
\* apalache-type: leakedRes Bool
\* apalache-type: swallowedCancel Bool
\* apalache-type: wrongResult Bool
\* apalache-type: memExceeded Bool
\* apalache-type: wHybridStreamed Bool
\* apalache-type: wLimitStopped Bool
\* apalache-type: wErrorCleanup Bool
\* apalache-type: wSecondExecOk Bool
\* apalache-type: wSkewMultiPass Bool

VARIABLES pc, execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew,
          spill1, evictPart0, hasLimit1, waitsPerRow,
          fixedScan, permLatchHeld, probeStateArmed, rtfArmed, rtfKeys, tempFilesOpen,
          ht1Mem, ht2Mem,
          rowIdx, spillRows, p2Chunk, p2Pending, p2Matched, rowKey, emitted, expected,
          stopped, errored, cancelled, outcome,
          probeListWrites, outputListWrites, buildListWrites, spillListWrites,
          badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
          wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass

vars == <<pc, execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew,
          spill1, evictPart0, hasLimit1, waitsPerRow,
          fixedScan, permLatchHeld, probeStateArmed, rtfArmed, rtfKeys, tempFilesOpen,
          ht1Mem, ht2Mem,
          rowIdx, spillRows, p2Chunk, p2Pending, p2Matched, rowKey, emitted, expected,
          stopped, errored, cancelled, outcome,
          probeListWrites, outputListWrites, buildListWrites, spillListWrites,
          badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
          wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

RowIds == 1..NR
KeySpace == 0..NK
NonNullKeys == 1..NK
JoinTypes == {"INNER", "LEFT", "SEMI", "ANTI"}
EffectiveMode == IF Mutant = "current_materialized" THEN "materialized" ELSE Mode

\* Representative build key sets covering empty, NULL-only, spilled part-1, in-mem part-0, and both
B1KeyChoices == { {}, {0}, {1}, {2}, {1, 2} }
B2KeyChoices == { {}, {1, 2} }

\* Whether a probe row with key k matches HJ1 (and survives HJ2)
HJ1MatchesKey(jt, b1, k) ==
  IF jt = "INNER" THEN (k \in NonNullKeys /\ k \in b1)
  ELSE IF jt = "SEMI" THEN (k \in NonNullKeys /\ k \in b1)
  ELSE IF jt = "LEFT" THEN TRUE
  ELSE \* "ANTI": emitted iff no build match (NULL key never matches, so emitted)
    ~(k \in NonNullKeys /\ k \in b1)

\* Direct key match (before LEFT/ANTI non-match handling)
KeyHitsBuild(b1, k) == (k \in NonNullKeys /\ k \in b1)

\* In skew multi-pass (2 chunks for spilled part 1), chunk 1 holds no match for key 1,
\* and chunk 2 holds key 1 (when 1 \in b1). This is the worst-case interleaving for
\* LEFT/ANTI early-NULL bugs because a matching key appears only in the final chunk.
KeyHitsChunk(b1, k, ch) ==
  IF ch = 1 THEN FALSE
  ELSE KeyHitsBuild(b1, k)

RowSurvivesPipeline(jt, b1, b2, k) ==
  HJ1MatchesKey(jt, b1, k) /\ (b2 # {})

\* Partition 0 = in-memory in hybrid (even non-null keys: 2); Partition 1 = spilled (odd non-null keys: 1)
IsInMemPart(k) == (k \in NonNullKeys) /\ (k % 2 = 0)
IsSpillPart(k) == (k \in NonNullKeys) /\ (k % 2 = 1)

\* Whether HJ1's probe side is non-preserved (eligible for runtime filter)
ProbeNonPreserved(jt) == jt \in {"INNER", "SEMI"}

\* Memory cap helper
LiveMemOverBudget(m1, m2) ==
  IF BudgetPolicy = "pipeline_cap" THEN (m1 > MemBudget \/ m2 > MemBudget \/ m1 + m2 > MemBudget)
  ELSE (m1 > MemBudget \/ m2 > MemBudget)

Init ==
  /\ pc = "Idle"
  /\ execNum = 0
  /\ joinType = "INNER"
  /\ b1Keys = {}
  /\ b2Keys = {}
  /\ b1Size = 0
  /\ b2Size = 0
  /\ b1Skew = FALSE
  /\ spill1 = FALSE
  /\ evictPart0 = FALSE
  /\ hasLimit1 = FALSE
  /\ waitsPerRow = FALSE
  /\ fixedScan = FALSE
  /\ permLatchHeld = FALSE
  /\ probeStateArmed = FALSE
  /\ rtfArmed = FALSE
  /\ rtfKeys = {}
  /\ tempFilesOpen = FALSE
  /\ ht1Mem = 0
  /\ ht2Mem = 0
  /\ rowIdx = 0
  /\ spillRows = {}
  /\ p2Chunk = 0
  /\ p2Pending = {}
  /\ p2Matched = {}
  /\ rowKey = [r \in RowIds |-> 0]
  /\ emitted = {}
  /\ expected = {}
  /\ stopped = FALSE
  /\ errored = FALSE
  /\ cancelled = FALSE
  /\ outcome = "none"
  /\ probeListWrites = 0
  /\ outputListWrites = 0
  /\ buildListWrites = 0
  /\ spillListWrites = 0
  /\ badRtfDrop = FALSE
  /\ latchViolation = FALSE
  /\ staleState = FALSE
  /\ leakedRes = FALSE
  /\ swallowedCancel = FALSE
  /\ wrongResult = FALSE
  /\ memExceeded = FALSE
  /\ wHybridStreamed = FALSE
  /\ wLimitStopped = FALSE
  /\ wErrorCleanup = FALSE
  /\ wSecondExecOk = FALSE
  /\ wSkewMultiPass = FALSE

\* Start a new execution on the same cached XASL clone (P70)
\* Build sizes model fits-in-budget (<= MemBudget) vs exceeds-budget (MemBudget + 1),
\* plus optional extreme skew on spilled partition 1 when b1 exceeds MemBudget.
StartExec ==
  /\ pc = "Idle"
  /\ execNum < MaxExec
  /\ \E jt \in JoinTypes, b1 \in B1KeyChoices, b2 \in B2KeyChoices,
        s1 \in {1, MemBudget + 1}, s2 \in {1}, skew \in {FALSE, TRUE},
        lim \in {FALSE, TRUE}, wpr \in {FALSE, TRUE} :
       LET effS1 == IF b1 \ {0} = {} THEN 0 ELSE s1
           effS2 == IF b2 = {} THEN 0 ELSE s2
           effSkew == skew /\ (effS1 > MemBudget) /\ (1 \in b1)
       IN
       /\ staleState' = (staleState \/ probeStateArmed \/ rtfArmed)
       /\ pc' = "Build1"
       /\ execNum' = execNum + 1
       /\ joinType' = jt
       /\ b1Keys' = b1
       /\ b2Keys' = b2
       /\ b1Size' = effS1
       /\ b2Size' = effS2
       /\ b1Skew' = effSkew
       /\ spill1' = FALSE
       /\ evictPart0' = FALSE
       /\ hasLimit1' = lim
       /\ waitsPerRow' = wpr
       /\ fixedScan' = FALSE
       /\ permLatchHeld' = FALSE
       /\ probeStateArmed' = (EffectiveMode = "scan_ptr")
       /\ rtfArmed' = FALSE
       /\ rtfKeys' = {}
       /\ tempFilesOpen' = FALSE
       /\ ht1Mem' = 0
       /\ ht2Mem' = 0
       /\ rowIdx' = 0
       /\ spillRows' = {}
       /\ p2Chunk' = 0
       /\ p2Pending' = {}
       /\ p2Matched' = {}
       /\ rowKey' = [r \in RowIds |-> 0]
       /\ emitted' = {}
       /\ expected' = {}
       /\ stopped' = FALSE
       /\ errored' = FALSE
       /\ cancelled' = FALSE
       /\ outcome' = "none"
       /\ probeListWrites' = 0
       /\ outputListWrites' = 0
       /\ buildListWrites' = 0
       /\ spillListWrites' = 0
  /\ UNCHANGED <<badRtfDrop, latchViolation, leakedRes, swallowedCancel, wrongResult, memExceeded,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* Stage 1 HASHBUILD_PROC runs as aptr before Scan0 opens.
\* Dynamically triggers Hybrid Hash spill when b1Size > MemBudget:
\* keeps partition 0 resident (ht1Mem <= MemBudget) and spills partition 1 to buildSpill.
Build1Ok ==
  /\ pc = "Build1"
  /\ IF cancelled THEN
       /\ errored' = TRUE
       /\ pc' = "Teardown"
       /\ UNCHANGED <<spill1, ht1Mem, tempFilesOpen, spillListWrites, memExceeded>>
     ELSE
       \* An empty build goes on to stage 2 like any other: every build runs before the short-circuit is decided.
       LET needsSpill == (b1Size > MemBudget)
           doSpill == needsSpill /\ (Mutant # "no_spill_on_mem_exceed")
           newHt1 == IF b1Size = 0 THEN 0
                     ELSE IF doSpill THEN (IF 2 \in b1Keys THEN 1 ELSE 0)
                     ELSE b1Size
       IN
         /\ spill1' = doSpill
         /\ ht1Mem' = newHt1
         /\ tempFilesOpen' = doSpill
         /\ spillListWrites' = IF doSpill THEN spillListWrites + 1 ELSE spillListWrites
         /\ memExceeded' = (memExceeded \/ LiveMemOverBudget(newHt1, ht2Mem))
         /\ pc' = "Build2"
         /\ UNCHANGED <<errored>>
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, evictPart0,
                 hasLimit1, waitsPerRow, fixedScan, permLatchHeld, probeStateArmed, rtfArmed, rtfKeys,
                 ht2Mem, rowIdx, spillRows, p2Chunk, p2Pending, p2Matched, rowKey, emitted, expected,
                 stopped, cancelled, outcome, probeListWrites, outputListWrites, buildListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* Build1 raises an error (e.g., OOM or key coercion error)
Build1Err ==
  /\ pc = "Build1"
  /\ IF Mutant = "rtf_partial_build" /\ ProbeNonPreserved(joinType) /\ (b1Keys \ {0} # {}) THEN
       \* Mutant: installs partial RTF despite build error and proceeds to scan
       \* dead-ok: mutant-only: `Build1Err` `Mutant = "rtf_partial_build"` branch
       /\ rtfArmed' = TRUE
       /\ rtfKeys' = (b1Keys \ {0}) \ {2}
       /\ pc' = "OpenScan0"
       /\ UNCHANGED <<errored>>
     ELSE
       /\ errored' = TRUE
       /\ pc' = "Teardown"
       /\ UNCHANGED <<rtfArmed, rtfKeys>>
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, spill1, evictPart0,
                 hasLimit1, waitsPerRow, fixedScan, permLatchHeld, probeStateArmed, tempFilesOpen,
                 ht1Mem, ht2Mem, rowIdx, spillRows, p2Chunk, p2Pending, p2Matched, rowKey, emitted, expected,
                 stopped, cancelled, outcome, probeListWrites, outputListWrites, buildListWrites, spillListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* Stage 2 HASHBUILD_PROC runs as aptr before Scan0 opens.
\* Under BudgetPolicy = "pipeline_cap", if ht1Mem + b2Size > MemBudget, stage 1 evicts its
\* partition 0 to disk (evictPart0 = TRUE, ht1Mem' = 0) so total live HT RAM <= MemBudget.
Build2Ok ==
  /\ pc = "Build2"
  /\ IF cancelled THEN
       /\ errored' = TRUE
       /\ pc' = "Teardown"
       /\ UNCHANGED <<spill1, evictPart0, ht1Mem, ht2Mem, tempFilesOpen, spillListWrites, memExceeded>>
     ELSE
       LET needEvict1 == (BudgetPolicy = "pipeline_cap") /\ (ht1Mem + b2Size > MemBudget) /\ (ht1Mem > 0)
           newHt1 == IF needEvict1 THEN 0 ELSE ht1Mem
           newSpill1 == spill1 \/ needEvict1
           newHt2 == b2Size
       IN
         /\ evictPart0' = needEvict1
         /\ spill1' = newSpill1
         /\ ht1Mem' = newHt1
         /\ ht2Mem' = newHt2
         /\ tempFilesOpen' = (tempFilesOpen \/ newSpill1)
         /\ spillListWrites' = IF needEvict1 THEN spillListWrites + 1 ELSE spillListWrites
         /\ memExceeded' = (memExceeded \/ LiveMemOverBudget(newHt1, newHt2))
         /\ pc' = "InstallRtf"
         /\ UNCHANGED <<errored>>
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, hasLimit1, waitsPerRow,
                 fixedScan, permLatchHeld, probeStateArmed, rtfArmed, rtfKeys,
                 rowIdx, spillRows, p2Chunk, p2Pending, p2Matched, rowKey, emitted, expected,
                 stopped, cancelled, outcome, probeListWrites, outputListWrites, buildListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* Build2 raises an error
Build2Err ==
  /\ pc = "Build2"
  /\ errored' = TRUE
  /\ pc' = "Teardown"
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, spill1, evictPart0,
                 hasLimit1, waitsPerRow, fixedScan, permLatchHeld, probeStateArmed, rtfArmed, rtfKeys, tempFilesOpen,
                 ht1Mem, ht2Mem, rowIdx, spillRows, p2Chunk, p2Pending, p2Matched, rowKey, emitted, expected,
                 stopped, cancelled, outcome, probeListWrites, outputListWrites, buildListWrites, spillListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* Install multi-column blocked Bloom RTF on Scan0 after all HASHBUILD_PROC aptrs succeeded.
InstallRtf ==
  /\ pc = "InstallRtf"
  /\ LET canRtf ==
           IF Mutant = "rtf_on_preserved" THEN TRUE
           ELSE ProbeNonPreserved(joinType)
     IN
       IF canRtf /\ b1Keys # {} THEN
         /\ rtfArmed' = TRUE
         /\ rtfKeys' = b1Keys \ {0}
       ELSE
         /\ rtfArmed' = FALSE
         /\ rtfKeys' = {}
  /\ pc' = "OpenScan0"
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, spill1, evictPart0,
                 hasLimit1, waitsPerRow, fixedScan, permLatchHeld, probeStateArmed, tempFilesOpen,
                 ht1Mem, ht2Mem, rowIdx, spillRows, p2Chunk, p2Pending, p2Matched, rowKey, emitted, expected,
                 stopped, errored, cancelled, outcome,
                 probeListWrites, outputListWrites, buildListWrites, spillListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* An empty build of an INNER/SEMI stage 1, or an empty stage 2 build, lets no row survive: decided after
\* every build has run, it opens Scan0 so that it ends at once without reading a row.
ShortCircuit == (b1Keys = {} /\ ProbeNonPreserved(joinType)) \/ (b2Keys = {})

\* Open Scan0: ADR 0069 disables fixed_scan whenever any downstream scan_ptr / dptr waits/fixes per row.
OpenScan0 ==
  /\ pc = "OpenScan0"
  /\ LET useFixed ==
           IF EffectiveMode = "materialized" THEN TRUE
           ELSE IF Mutant = "latch_unchecked" THEN TRUE
           ELSE ~waitsPerRow
     IN
       /\ fixedScan' = useFixed
       /\ permLatchHeld' = useFixed
  /\ rowIdx' = IF ShortCircuit THEN NR ELSE 0
  /\ pc' = "ScanLoop"
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, spill1, evictPart0,
                 hasLimit1, waitsPerRow, probeStateArmed, rtfArmed, rtfKeys, tempFilesOpen,
                 ht1Mem, ht2Mem, spillRows, p2Chunk, p2Pending, p2Matched, rowKey, emitted, expected,
                 stopped, errored, cancelled, outcome,
                 probeListWrites, outputListWrites, buildListWrites, spillListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* Scan0 reads the next driving row, checks RTF, and pulls through scan_ptr (HJ1 -> HJ2 -> Consumer).
\* NULL probe keys NEVER spill: drop immediately for INNER/SEMI, emit NULL-padded/surviving immediately for LEFT/ANTI.
ScanNextRow ==
  /\ pc = "ScanLoop"
  /\ rowIdx < NR
  /\ ~stopped
  /\ ~errored
  /\ IF cancelled THEN
       /\ errored' = TRUE
       /\ pc' = "CloseScan0"
       /\ UNCHANGED <<rowIdx, rowKey, expected, emitted, spillRows, stopped,
                      probeListWrites, outputListWrites, spillListWrites,
                      badRtfDrop, latchViolation, wHybridStreamed, wLimitStopped>>
     ELSE
       \E k \in KeySpace :
         LET r == rowIdx + 1
             survives == RowSurvivesPipeline(joinType, b1Keys, b2Keys, k)
             rtfPass == ~rtfArmed \/ (k \in rtfKeys)
             \* In Hybrid Hash Join: part 0 (unless evicted by pipeline_cap) and NULL keys run in Phase 1
             inPhase1 ==
               /\ EffectiveMode = "scan_ptr"
               /\ rtfPass
               /\ IF ~spill1 THEN TRUE
                  ELSE IF k = 0 THEN ~ProbeNonPreserved(joinType)
                  ELSE (~evictPart0 /\ IsInMemPart(k))
             emitNow == inPhase1 /\ survives
             hitsLimit == emitNow /\ hasLimit1 /\ (Cardinality(emitted) + 1 >= 1)
             goesSpill ==
               /\ EffectiveMode = "scan_ptr"
               /\ rtfPass
               /\ spill1
               /\ (k \in NonNullKeys)
               /\ (evictPart0 \/ IsSpillPart(k))
             matEmit == (EffectiveMode = "materialized") /\ rtfPass /\ survives
             matLimit == matEmit /\ hasLimit1 /\ (Cardinality(emitted) + 1 >= 1)
         IN
           /\ rowIdx' = r
           /\ rowKey' = [rowKey EXCEPT ![r] = k]
           /\ expected' = IF survives THEN expected \cup {r} ELSE expected
           /\ badRtfDrop' = (badRtfDrop \/ (~rtfPass /\ survives))
           /\ latchViolation' = (latchViolation \/ (inPhase1 /\ waitsPerRow /\ permLatchHeld))
           /\ emitted' = IF emitNow \/ matEmit THEN emitted \cup {r} ELSE emitted
           /\ stopped' = (hitsLimit \/ matLimit)
           /\ spillRows' = IF goesSpill THEN spillRows \cup {r} ELSE spillRows
           /\ probeListWrites' =
                IF EffectiveMode = "materialized" /\ rtfPass THEN probeListWrites + 1 ELSE probeListWrites
           /\ outputListWrites' =
                IF matEmit THEN outputListWrites + 1 ELSE outputListWrites
           /\ spillListWrites' =
                IF goesSpill THEN spillListWrites + 1 ELSE spillListWrites
           /\ wHybridStreamed' = (wHybridStreamed \/ (spill1 /\ ~evictPart0 /\ emitNow /\ IsInMemPart(k)))
           /\ wLimitStopped' = (wLimitStopped \/ hitsLimit)
           /\ pc' = IF hitsLimit \/ matLimit THEN "CloseScan0" ELSE "ScanLoop"
           /\ UNCHANGED <<errored>>
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, spill1, evictPart0,
                 hasLimit1, waitsPerRow, fixedScan, permLatchHeld, probeStateArmed, rtfArmed, rtfKeys,
                 tempFilesOpen, ht1Mem, ht2Mem, p2Chunk, p2Pending, p2Matched,
                 cancelled, outcome, buildListWrites, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
                 wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* Runtime error during Scan0 or scan_ptr evaluation
ScanRowErr ==
  /\ pc = "ScanLoop"
  /\ rowIdx < NR
  /\ ~stopped
  /\ ~errored
  /\ errored' = TRUE
  /\ pc' = "CloseScan0"
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, spill1, evictPart0,
                 hasLimit1, waitsPerRow, fixedScan, permLatchHeld, probeStateArmed, rtfArmed, rtfKeys,
                 tempFilesOpen, ht1Mem, ht2Mem, rowIdx, spillRows, p2Chunk, p2Pending, p2Matched,
                 rowKey, emitted, expected, stopped, cancelled, outcome,
                 probeListWrites, outputListWrites, buildListWrites, spillListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* Scan0 reached EOF
ScanEnd ==
  /\ pc = "ScanLoop"
  /\ rowIdx = NR
  /\ ~stopped
  /\ ~errored
  /\ pc' = "CloseScan0"
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, spill1, evictPart0,
                 hasLimit1, waitsPerRow, fixedScan, permLatchHeld, probeStateArmed, rtfArmed, rtfKeys,
                 tempFilesOpen, ht1Mem, ht2Mem, rowIdx, spillRows, p2Chunk, p2Pending, p2Matched,
                 rowKey, emitted, expected, stopped, errored, cancelled, outcome,
                 probeListWrites, outputListWrites, buildListWrites, spillListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* Close Scan0 and release permanent page latch before EOF-drain (Phase 2).
\* Also frees HT1[0] and prepares Phase 2 chunk 1 (skew multi-pass) or single partition reload.
CloseScan0 ==
  /\ pc = "CloseScan0"
  /\ permLatchHeld' = IF Mutant = "skip_teardown" /\ errored THEN permLatchHeld ELSE FALSE
  /\ IF errored THEN
       /\ pc' = "Teardown"
       /\ UNCHANGED <<ht1Mem, p2Chunk, p2Pending, p2Matched, memExceeded>>
     ELSE IF EffectiveMode = "scan_ptr" /\ spill1 /\ (~stopped \/ Mutant = "stop_ignores_spill") THEN
       /\ IF spillRows = {} THEN
            /\ ht1Mem' = 0
            /\ p2Chunk' = 0
            /\ p2Pending' = {}
            /\ p2Matched' = {}
            /\ pc' = IF Mutant = "drop_phase2_done" THEN "Phase2Spill" ELSE "Teardown"
            /\ UNCHANGED <<memExceeded>>
          ELSE
            \* Free HT1[0], load spilled partition (or chunk 1 of 2 if b1Skew = TRUE)
            LET loadMem == IF b1Skew THEN (IF Mutant = "no_spill_on_mem_exceed" THEN MemBudget + 1 ELSE 1)
                           ELSE IF evictPart0 THEN (IF BudgetPolicy = "pipeline_cap" THEN 0 ELSE 1)
                           ELSE 1
                \* Under pipeline_cap with HT2 still alive (ht2Mem = 1), stage 1 reloads within remaining cap
                effLoadMem == IF BudgetPolicy = "pipeline_cap" /\ ht2Mem + loadMem > MemBudget THEN 0 ELSE loadMem
            IN
              /\ ht1Mem' = effLoadMem
              /\ memExceeded' = (memExceeded \/ LiveMemOverBudget(effLoadMem, ht2Mem))
              /\ p2Chunk' = IF b1Skew THEN 1 ELSE 2
              /\ p2Pending' = spillRows
              /\ p2Matched' = {}
              /\ pc' = "Phase2Spill"
     ELSE
       /\ pc' = "Teardown"
       /\ UNCHANGED <<ht1Mem, p2Chunk, p2Pending, p2Matched, memExceeded>>
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, spill1, evictPart0,
                 hasLimit1, waitsPerRow, fixedScan, probeStateArmed, rtfArmed, rtfKeys,
                 tempFilesOpen, ht2Mem, rowIdx, spillRows, rowKey, emitted, expected,
                 stopped, errored, cancelled, outcome,
                 probeListWrites, outputListWrites, buildListWrites, spillListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

\* Phase 2: EOF-drain of spilled partitions on scan_ptr.
\* Supports both normal single-pass reload (p2Chunk = 2) and skew 2-chunk multi-pass
\* (p2Chunk = 1 then p2Chunk = 2) using p2Matched bitmap for LEFT / SEMI / ANTI.
Phase2Step ==
  /\ pc = "Phase2Spill"
  /\ IF cancelled THEN
       /\ errored' = TRUE
       /\ pc' = "Teardown"
       /\ UNCHANGED <<spillRows, p2Chunk, p2Pending, p2Matched, emitted, stopped, wLimitStopped, wSkewMultiPass>>
     ELSE IF stopped /\ Mutant # "stop_ignores_spill" THEN
       \* dead-ok: defensive guard in `Phase2Step`: `CloseScan0` already routes `stopped = TRUE` directly to `Teardown` when `Mutant # "...
       /\ pc' = "Teardown"
       /\ UNCHANGED <<spillRows, p2Chunk, p2Pending, p2Matched, emitted, stopped, errored, wLimitStopped, wSkewMultiPass>>
     ELSE IF p2Pending # {} THEN
       \E r \in p2Pending :
         LET k == rowKey[r]
             isFinalChunk == (p2Chunk = 2)
             hitThisChunk == IF b1Skew THEN KeyHitsChunk(b1Keys, k, p2Chunk) ELSE KeyHitsBuild(b1Keys, k)
             matchedNow == (r \in p2Matched) \/ hitThisChunk
             \* Determine whether this row emits in this chunk pass
             earlyNullBug == (Mutant = "multipass_left_early_null") /\ ~isFinalChunk /\ ~matchedNow
                             /\ (joinType \in {"LEFT", "ANTI"})
             emitRow ==
               /\ b2Keys # {}
               /\ IF joinType = "INNER" THEN hitThisChunk
                  ELSE IF joinType = "SEMI" THEN (hitThisChunk /\ ~(r \in p2Matched))
                  ELSE IF joinType = "LEFT" THEN
                    (hitThisChunk \/ (isFinalChunk /\ ~matchedNow) \/ earlyNullBug)
                  ELSE \* "ANTI"
                    ((isFinalChunk /\ ~matchedNow) \/ earlyNullBug)
             hitsLimit == emitRow /\ hasLimit1 /\ (Cardinality(emitted) + 1 >= 1)
         IN
           /\ p2Pending' = p2Pending \ {r}
           /\ p2Matched' = IF hitThisChunk THEN p2Matched \cup {r} ELSE p2Matched
           /\ emitted' = IF emitRow THEN emitted \cup {r} ELSE emitted
           /\ stopped' = (stopped \/ hitsLimit)
           /\ wLimitStopped' = (wLimitStopped \/ hitsLimit)
           /\ wSkewMultiPass' = (wSkewMultiPass \/ (b1Skew /\ isFinalChunk /\ emitRow))
           /\ pc' = IF hitsLimit /\ Mutant # "stop_ignores_spill" THEN "Teardown" ELSE "Phase2Spill"
           /\ UNCHANGED <<spillRows, p2Chunk, errored>>
     ELSE IF p2Chunk = 1 THEN
       \* Advance from skew chunk 1 to final chunk 2 (re-scan spillRows keeping p2Matched bitmap!)
       /\ p2Chunk' = 2
       /\ p2Pending' = spillRows
       /\ UNCHANGED <<spillRows, p2Matched, emitted, stopped, errored, pc, wLimitStopped, wSkewMultiPass>>
     ELSE IF Mutant = "drop_phase2_done" THEN
       \* Liveness mutant: stalls at end of Phase 2 without advancing to Teardown
       \* dead-ok: mutant-only: `Phase2Step` `Mutant = "drop_phase2_done"` stall branch
       UNCHANGED <<pc, spillRows, p2Chunk, p2Pending, p2Matched, emitted, stopped, errored, wLimitStopped, wSkewMultiPass>>
     ELSE
       /\ spillRows' = {}
       /\ p2Chunk' = 0
       /\ p2Matched' = {}
       /\ pc' = "Teardown"
       /\ UNCHANGED <<p2Pending, emitted, stopped, errored, wLimitStopped, wSkewMultiPass>>
  /\ UNCHANGED <<execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, spill1, evictPart0,
                 hasLimit1, waitsPerRow, fixedScan, permLatchHeld, probeStateArmed, rtfArmed, rtfKeys,
                 tempFilesOpen, ht1Mem, ht2Mem, rowIdx, rowKey, expected, cancelled, outcome,
                 probeListWrites, outputListWrites, buildListWrites, spillListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
                 wHybridStreamed, wErrorCleanup, wSecondExecOk>>

\* Teardown: disarm HashProbe state and RTF on cached clone, free HTs and spill files, check result.
Teardown ==
  /\ pc = "Teardown"
  /\ LET finalErr == IF Mutant = "swallow_cancel" THEN (errored /\ ~cancelled) ELSE (errored \/ cancelled)
         finalOut == IF finalErr THEN "err" ELSE IF stopped THEN "stopped" ELSE "ok"
         disarm == ~(Mutant = "no_disarm_xcache" /\ (finalErr \/ stopped))
         freeTemp == ~(Mutant = "skip_teardown" /\ finalErr)
         resBad ==
           IF finalOut = "ok" THEN (emitted # expected)
           ELSE IF finalOut = "stopped" THEN
             (~hasLimit1 \/ ~(emitted \subseteq expected) \/ Cardinality(emitted) # 1)
           ELSE FALSE
     IN
       /\ probeStateArmed' = IF disarm THEN FALSE ELSE probeStateArmed
       /\ rtfArmed' = IF disarm THEN FALSE ELSE rtfArmed
       /\ rtfKeys' = IF disarm THEN {} ELSE rtfKeys
       /\ tempFilesOpen' = IF freeTemp THEN FALSE ELSE tempFilesOpen
       /\ ht1Mem' = 0
       /\ ht2Mem' = 0
       /\ outcome' = finalOut
       /\ leakedRes' = (leakedRes \/ permLatchHeld \/ (IF freeTemp THEN FALSE ELSE tempFilesOpen))
       /\ swallowedCancel' = (swallowedCancel \/ (cancelled /\ finalOut # "err"))
       /\ wrongResult' = (wrongResult \/ resBad)
       /\ wErrorCleanup' = (wErrorCleanup \/ (finalErr /\ ~permLatchHeld /\ ~(IF freeTemp THEN FALSE ELSE tempFilesOpen)))
       /\ wSecondExecOk' = (wSecondExecOk \/ (execNum >= 2 /\ finalOut = "ok"))
       /\ pc' = IF execNum < MaxExec THEN "Idle" ELSE "Done"
       \* Reset per-execution locals so cached-clone re-entry depends only on persistent clone state
       /\ joinType' = "INNER"
       /\ b1Keys' = {}
       /\ b2Keys' = {}
       /\ b1Size' = 0
       /\ b2Size' = 0
       /\ b1Skew' = FALSE
       /\ spill1' = FALSE
       /\ evictPart0' = FALSE
       /\ hasLimit1' = FALSE
       /\ waitsPerRow' = FALSE
       /\ fixedScan' = FALSE
       /\ rowIdx' = 0
       /\ spillRows' = {}
       /\ p2Chunk' = 0
       /\ p2Pending' = {}
       /\ p2Matched' = {}
       /\ rowKey' = [r \in RowIds |-> 0]
       /\ emitted' = {}
       /\ expected' = {}
       /\ stopped' = FALSE
       /\ errored' = FALSE
       /\ cancelled' = FALSE
       /\ probeListWrites' = 0
       /\ outputListWrites' = 0
       /\ buildListWrites' = 0
       /\ spillListWrites' = 0
  /\ UNCHANGED <<execNum, permLatchHeld, badRtfDrop, latchViolation, staleState, memExceeded,
                 wHybridStreamed, wLimitStopped, wSkewMultiPass>>

\* Environment fault: user cancels query mid-execution
UserCancel ==
  /\ pc \in {"Build1", "Build2", "ScanLoop", "Phase2Spill"}
  /\ ~cancelled
  /\ cancelled' = TRUE
  /\ UNCHANGED <<pc, execNum, joinType, b1Keys, b2Keys, b1Size, b2Size, b1Skew, spill1, evictPart0,
                 hasLimit1, waitsPerRow, fixedScan, permLatchHeld, probeStateArmed, rtfArmed, rtfKeys,
                 tempFilesOpen, ht1Mem, ht2Mem, rowIdx, spillRows, p2Chunk, p2Pending, p2Matched,
                 rowKey, emitted, expected, stopped, errored, outcome,
                 probeListWrites, outputListWrites, buildListWrites, spillListWrites,
                 badRtfDrop, latchViolation, staleState, leakedRes, swallowedCancel, wrongResult, memExceeded,
                 wHybridStreamed, wLimitStopped, wErrorCleanup, wSecondExecOk, wSkewMultiPass>>

DoneStutter ==
  /\ pc = "Done"
  /\ UNCHANGED vars

Next ==
  \/ StartExec
  \/ Build1Ok
  \/ Build1Err
  \/ Build2Ok
  \/ Build2Err
  \/ InstallRtf
  \/ OpenScan0
  \/ ScanNextRow
  \/ ScanRowErr
  \/ ScanEnd
  \/ CloseScan0
  \/ Phase2Step
  \/ Teardown
  \/ UserCancel
  \/ DoneStutter

Fairness ==
  /\ WF_vars(StartExec)
  /\ WF_vars(Build1Ok)
  /\ WF_vars(Build2Ok)
  /\ WF_vars(InstallRtf)
  /\ WF_vars(OpenScan0)
  /\ WF_vars(ScanNextRow)
  /\ WF_vars(ScanEnd)
  /\ WF_vars(CloseScan0)
  /\ WF_vars(Phase2Step)
  /\ WF_vars(Teardown)

Spec == Init /\ [][Next]_vars /\ Fairness

\* ======================== Properties (Claims C1-C7) ========================

TypeOK ==
  /\ pc \in {"Idle", "Build1", "Build2", "InstallRtf", "OpenScan0", "ScanLoop", "CloseScan0", "Phase2Spill", "Teardown", "Done"}
  /\ execNum \in Int /\ execNum >= 0 /\ execNum <= MaxExec
  /\ joinType \in JoinTypes
  /\ b1Keys \in SUBSET KeySpace
  /\ b2Keys \in SUBSET KeySpace
  /\ b1Size \in 0..(MemBudget + 1)
  /\ b2Size \in 0..1
  /\ b1Skew \in BOOLEAN
  /\ spill1 \in BOOLEAN
  /\ evictPart0 \in BOOLEAN
  /\ hasLimit1 \in BOOLEAN
  /\ waitsPerRow \in BOOLEAN
  /\ fixedScan \in BOOLEAN
  /\ permLatchHeld \in BOOLEAN
  /\ probeStateArmed \in BOOLEAN
  /\ rtfArmed \in BOOLEAN
  /\ rtfKeys \in SUBSET NonNullKeys
  /\ tempFilesOpen \in BOOLEAN
  /\ ht1Mem \in 0..(MemBudget + 1)
  /\ ht2Mem \in 0..(MemBudget + 1)
  /\ rowIdx \in 0..NR
  /\ spillRows \in SUBSET RowIds
  /\ p2Chunk \in 0..2
  /\ p2Pending \in SUBSET RowIds
  /\ p2Matched \in SUBSET RowIds
  /\ rowKey \in [RowIds -> KeySpace]
  /\ emitted \in SUBSET RowIds
  /\ expected \in SUBSET RowIds
  /\ stopped \in BOOLEAN
  /\ errored \in BOOLEAN
  /\ cancelled \in BOOLEAN
  /\ outcome \in {"none", "ok", "stopped", "err"}
  /\ probeListWrites \in Int /\ probeListWrites >= 0
  /\ outputListWrites \in Int /\ outputListWrites >= 0
  /\ buildListWrites \in Int /\ buildListWrites >= 0
  /\ spillListWrites \in Int /\ spillListWrites >= 0
  /\ badRtfDrop \in BOOLEAN
  /\ latchViolation \in BOOLEAN
  /\ staleState \in BOOLEAN
  /\ leakedRes \in BOOLEAN
  /\ swallowedCancel \in BOOLEAN
  /\ wrongResult \in BOOLEAN
  /\ memExceeded \in BOOLEAN
  /\ wHybridStreamed \in BOOLEAN
  /\ wLimitStopped \in BOOLEAN
  /\ wErrorCleanup \in BOOLEAN
  /\ wSecondExecOk \in BOOLEAN
  /\ wSkewMultiPass \in BOOLEAN

\* C1: Result equivalence (including skew multi-pass for LEFT/SEMI/ANTI)
ResultValid == ~wrongResult

\* C2: Zero intermediate list writes on in-memory path (build, probe, output all stream)
ZeroIntermediateLists ==
  /\ buildListWrites = 0
  /\ probeListWrites = 0
  /\ outputListWrites = 0
  /\ (~spill1 => spillListWrites = 0)

\* C3: Runtime filter never causes a false negative drop
NoRtfFalseNegative == ~badRtfDrop

\* C4: ADR 0069 — never invoke a per-row waiting operator while holding a permanent page latch
NoLatchViolation == ~latchViolation

\* C5: Clean teardown, plan-cache isolation, and cancel honoring
CleanTeardown == ~leakedRes
NoStaleState == ~staleState
CancelHonored == ~swallowedCancel

\* C6: Liveness — every sequence of MaxExec executions reaches Done
AlwaysFinishes == <>(pc = "Done")

\* C7: Strict memory budget bound (even under dynamic spill and extreme skew)
MemWithinBudget == ~memExceeded

\* ======================== Witnesses ========================
NotHybridStreamed == ~wHybridStreamed
NotLimitStopped == ~wLimitStopped
NotErrorCleanup == ~wErrorCleanup
NotSecondExecOk == ~wSecondExecOk
NotSkewMultiPass == ~wSkewMultiPass

\* ======================== Inductive Invariant (for Apalache) ========================

InvIdleClean ==
  (pc \in {"Idle", "Done"}) =>
    (/\ ~permLatchHeld
     /\ ~probeStateArmed
     /\ ~rtfArmed
     /\ rtfKeys = {}
     /\ ~tempFilesOpen
     /\ ht1Mem = 0
     /\ ht2Mem = 0)

InvLatchGuard ==
  /\ (pc \in {"Build1", "Build2", "InstallRtf", "OpenScan0", "Phase2Spill", "Teardown"}) => ~permLatchHeld
  /\ (pc \in {"ScanLoop", "CloseScan0"} /\ waitsPerRow) => ~permLatchHeld

InvRtfSafe ==
  rtfArmed =>
    (/\ ProbeNonPreserved(joinType)
     /\ b1Keys \ {0} \subseteq rtfKeys)

InvMemBound ==
  /\ ~LiveMemOverBudget(ht1Mem, ht2Mem)
  /\ (pc \in {"Build1"}) => (ht1Mem = 0 /\ ht2Mem = 0)
  /\ (pc \in {"Build2"}) => (ht2Mem = 0)
  /\ (pc \in {"InstallRtf", "OpenScan0", "ScanLoop", "CloseScan0", "Phase2Spill"}) => (ht2Mem = b2Size)

InvPhaseBounds ==
  /\ (pc = "Idle") => (execNum < MaxExec)
  /\ (pc = "Done") => (execNum = MaxExec)
  /\ (pc \notin {"Idle", "Done"}) => (execNum >= 1)
  /\ (pc = "ScanLoop") => (rowIdx <= NR /\ ~stopped)
  /\ (pc \in {"Build1", "Build2", "InstallRtf", "OpenScan0"}) =>
       (emitted = {} /\ expected = {} /\ spillRows = {} /\ p2Chunk = 0 /\ p2Pending = {} /\ p2Matched = {} /\ ~stopped)
  /\ (pc \in {"ScanLoop", "CloseScan0"}) => (p2Chunk = 0 /\ p2Pending = {} /\ p2Matched = {})
  /\ (pc = "Build1") => (~spill1 /\ ~evictPart0 /\ ~tempFilesOpen)
  /\ (pc = "Build2") => (~evictPart0 /\ tempFilesOpen = spill1)
  /\ (pc \in {"InstallRtf", "OpenScan0", "ScanLoop", "CloseScan0", "Phase2Spill"}) => (tempFilesOpen = spill1)
  /\ (pc = "ScanLoop" /\ ShortCircuit) => (rowIdx = NR)
  /\ (pc \in {"ScanLoop", "CloseScan0"} /\ ShortCircuit) => (spillRows = {} /\ emitted = {} /\ expected = {})
  /\ (pc = "Phase2Spill") => ~ShortCircuit
  /\ (pc = "Phase2Spill") => (spill1 /\ p2Chunk \in {1, 2} /\ p2Pending \subseteq spillRows)
  /\ (pc \in {"Build1", "Build2", "InstallRtf", "OpenScan0", "ScanLoop", "Phase2Spill"}) => ~errored
  /\ (b1Skew => (b1Size > MemBudget /\ 1 \in b1Keys))
  /\ (b2Keys # {} => b2Size = 1)
  /\ (b2Keys = {} => b2Size = 0)

InvResultSync ==
  /\ emitted \subseteq expected
  /\ (~spill1 => spillRows = {})
  /\ (pc \in {"ScanLoop", "CloseScan0"} => (spillRows \cap emitted = {}))
  /\ (hasLimit1 => Cardinality(emitted) <= 1)
  /\ (hasLimit1 /\ emitted # {} => stopped)
  /\ (stopped => (hasLimit1 /\ Cardinality(emitted) = 1 /\ pc \in {"CloseScan0", "Phase2Spill", "Teardown"}))
  /\ (pc \in {"ScanLoop", "CloseScan0"}) /\ ~errored /\ ~stopped =>
       (\A r \in expected : r \in emitted \/ r \in spillRows)
  /\ (pc = "Phase2Spill" /\ ~errored /\ ~stopped) =>
       (/\ \A r \in spillRows :
             (r \in expected <=> RowSurvivesPipeline(joinType, b1Keys, b2Keys, rowKey[r]))
        /\ \A r \in p2Matched :
             (r \in spillRows /\ KeyHitsBuild(b1Keys, rowKey[r]))
        /\ (joinType \in {"INNER", "SEMI", "LEFT"} => p2Matched \subseteq emitted)
        /\ (p2Chunk = 1 =>
             (\A r \in spillRows \ p2Pending : (KeyHitsChunk(b1Keys, rowKey[r], 1) => r \in p2Matched))
             /\ (\A r \in expected : r \in emitted \/ r \in spillRows))
        /\ (p2Chunk = 2 =>
             (\A r \in expected :
                 r \in emitted \/ r \in p2Pending)))
  /\ (pc = "Teardown" /\ ~errored /\ ~stopped) => (emitted = expected)

InvSpillAccounting ==
  /\ \A r \in spillRows :
       /\ r <= rowIdx
       /\ (r \in expected <=> RowSurvivesPipeline(joinType, b1Keys, b2Keys, rowKey[r]))
  /\ (pc \in {"ScanLoop", "CloseScan0", "Phase2Spill", "Teardown"}) =>
       (\A r \in expected : r <= rowIdx)

InvZeroWrites ==
  /\ buildListWrites = 0
  /\ probeListWrites = 0
  /\ outputListWrites = 0
  /\ (~spill1 => spillListWrites = 0)

IndInv ==
  /\ TypeOK
  /\ ResultValid
  /\ ZeroIntermediateLists
  /\ NoRtfFalseNegative
  /\ NoLatchViolation
  /\ CleanTeardown
  /\ NoStaleState
  /\ CancelHonored
  /\ MemWithinBudget
  /\ InvIdleClean
  /\ InvLatchGuard
  /\ InvRtfSafe
  /\ InvMemBound
  /\ InvPhaseBounds
  /\ InvResultSync
  /\ InvSpillAccounting
  /\ InvZeroWrites

\* Apalache CInit: fixed small row/key/budget bounds, unbounded MaxExec >= 1
CInit ==
  /\ NR = 2
  /\ NK = 2
  /\ MaxExec \in Nat
  /\ MaxExec >= 1
  /\ Mode = "scan_ptr"
  /\ BudgetPolicy = "per_node"
  /\ MemBudget = 2
  /\ Mutant = "none"

=============================================================================
