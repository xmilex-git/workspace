------------------------ MODULE RuntimeMemManager ------------------------
EXTENDS Integers, FiniteSets

\* Core server-wide runtime memory (rtmem) manager:
\* - Separates tunable work memory, untunable runtime memory, and per-thread freeable pool
\* - Pre-reserves workarea grants against SoftTarget (runtime_memory_target)
\* - Dynamic atomic-pull shrink when global bound drops
\* - Two-stage HardLimit (runtime_memory_limit) enforcement: Stage 1 freeable reclaim -> Stage 2 abort largest untunable

CONSTANTS Threads,
          SoftTarget,
          HardLimit,
          RetainCap,
          Floor,
          OpMax,
          MaxUntunable,
          Mutant

\* apalache-type: Threads Set(Str)
\* apalache-type: SoftTarget Int
\* apalache-type: HardLimit Int
\* apalache-type: RetainCap Int
\* apalache-type: Floor Int
\* apalache-type: OpMax Int
\* apalache-type: MaxUntunable Int
\* apalache-type: Mutant Str

VARIABLES phase,
          untunable,
          tunable,
          grant,
          freeable,
          reclaimReq,
          abortReq,
          gUntunable,
          gTunable,
          gFreeable,
          gGranted,
          gBound,
          badAbortWithFreeable,
          shrankOnce,
          abortedOnce,
          reclaimedOnce

\* apalache-type: phase Str -> Str
\* apalache-type: untunable Str -> Int
\* apalache-type: tunable Str -> Int
\* apalache-type: grant Str -> Int
\* apalache-type: freeable Str -> Int
\* apalache-type: reclaimReq Str -> Bool
\* apalache-type: abortReq Str -> Bool
\* apalache-type: gUntunable Int
\* apalache-type: gTunable Int
\* apalache-type: gFreeable Int
\* apalache-type: gGranted Int
\* apalache-type: gBound Int
\* apalache-type: badAbortWithFreeable Bool
\* apalache-type: shrankOnce Bool
\* apalache-type: abortedOnce Bool
\* apalache-type: reclaimedOnce Bool

vars == <<phase, untunable, tunable, grant, freeable, reclaimReq, abortReq,
          gUntunable, gTunable, gFreeable, gGranted, gBound,
          badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce>>

\* @type: (Str -> Int) => Int;
SumThreads(f) ==
  (IF "t1" \in Threads THEN f["t1"] ELSE 0)
  + (IF "t2" \in Threads THEN f["t2"] ELSE 0)
  + (IF "t3" \in Threads THEN f["t3"] ELSE 0)

Max2(a, b) == IF a >= b THEN a ELSE b
Min2(a, b) == IF a <= b THEN a ELSE b

ActiveWorkareas == {t \in Threads : grant[t] > 0}
NumActive == Cardinality(ActiveWorkareas)

AutoTarget(u) == IF SoftTarget > u THEN SoftTarget - u ELSE 0

ComputeBound(u, nActive) ==
  LET avail == AutoTarget(u)
      denom == Max2(1, nActive)
      fair == avail \div denom
  IN IF avail = 0 THEN Floor ELSE Max2(Floor, Min2(OpMax, fair))

TotalRuntimeMem == gUntunable + gTunable + gFreeable

ReportedTotal ==
  IF Mutant = "omit_freeable" THEN gUntunable + gTunable
  ELSE TotalRuntimeMem

Init ==
  /\ phase = [t \in Threads |-> "idle"]
  /\ untunable = [t \in Threads |-> 0]
  /\ tunable = [t \in Threads |-> 0]
  /\ grant = [t \in Threads |-> 0]
  /\ freeable = [t \in Threads |-> 0]
  /\ reclaimReq = [t \in Threads |-> FALSE]
  /\ abortReq = [t \in Threads |-> FALSE]
  /\ gUntunable = 0
  /\ gTunable = 0
  /\ gFreeable = 0
  /\ gGranted = 0
  /\ gBound = Min2(OpMax, SoftTarget)
  /\ badAbortWithFreeable = FALSE
  /\ shrankOnce = FALSE
  /\ abortedOnce = FALSE
  /\ reclaimedOnce = FALSE

StartQuery(t) ==
  /\ phase[t] = "idle"
  /\ ~abortReq[t]
  /\ phase' = [phase EXCEPT ![t] = "running"]
  /\ UNCHANGED <<untunable, tunable, grant, freeable, reclaimReq, abortReq,
                 gUntunable, gTunable, gFreeable, gGranted, gBound,
                 badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce>>

AllocUntunable(t) ==
  /\ phase[t] = "running"
  /\ ~abortReq[t]
  /\ untunable[t] < MaxUntunable
  /\ LET usePool == IF freeable[t] > 0 THEN 1 ELSE 0
         newFree == freeable[t] - usePool
         newU == untunable[t] + 1
         newGU == gUntunable + 1
         newGF == gFreeable - usePool
     IN /\ untunable' = [untunable EXCEPT ![t] = newU]
        /\ freeable' = [freeable EXCEPT ![t] = newFree]
        /\ gUntunable' = newGU
        /\ gFreeable' = newGF
        /\ gBound' = ComputeBound(newGU, NumActive)
        /\ UNCHANGED <<phase, tunable, grant, reclaimReq, abortReq,
                       gTunable, gGranted, badAbortWithFreeable,
                       shrankOnce, abortedOnce, reclaimedOnce>>

AcquireWorkarea(t) ==
  /\ phase[t] = "running"
  /\ ~abortReq[t]
  /\ grant[t] = 0
  /\ LET nNew == NumActive + 1
         b == ComputeBound(gUntunable, nNew)
         avail == IF SoftTarget > gUntunable + gGranted
                  THEN SoftTarget - (gUntunable + gGranted)
                  ELSE 0
         gVal == IF Mutant = "no_prereserve"
                 THEN OpMax
                 ELSE IF avail >= b THEN b ELSE Max2(Floor, Min2(b, avail))
     IN /\ grant' = [grant EXCEPT ![t] = gVal]
        /\ gGranted' = gGranted + gVal
        /\ gBound' = b
        /\ UNCHANGED <<phase, untunable, tunable, freeable, reclaimReq, abortReq,
                       gUntunable, gTunable, gFreeable,
                       badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce>>

GrowTunable(t) ==
  /\ phase[t] = "running"
  /\ ~abortReq[t]
  /\ grant[t] > 0
  /\ tunable[t] < grant[t]
  /\ LET usePool == IF freeable[t] > 0 THEN 1 ELSE 0
         inc == IF Mutant = "double_count" THEN 2 ELSE 1
     IN /\ tunable' = [tunable EXCEPT ![t] = tunable[t] + 1]
        /\ freeable' = [freeable EXCEPT ![t] = freeable[t] - usePool]
        /\ gTunable' = gTunable + inc
        /\ gFreeable' = gFreeable - usePool
        /\ UNCHANGED <<phase, untunable, grant, reclaimReq, abortReq,
                       gUntunable, gGranted, gBound,
                       badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce>>

PullShrink(t) ==
  /\ phase[t] = "running"
  /\ ~abortReq[t]
  /\ grant[t] > Max2(Floor, gBound)
  /\ LET newG == Max2(Floor, gBound)
         newT == Min2(tunable[t], newG)
         spilled == tunable[t] - newT
         deltaG == grant[t] - newG
         underPressure == reclaimReq[t] \/ (ReportedTotal > HardLimit)
         rawFree == freeable[t] + spilled
         kept == IF underPressure THEN 0 ELSE Min2(RetainCap, rawFree)
     IN /\ grant' = [grant EXCEPT ![t] = newG]
        /\ tunable' = [tunable EXCEPT ![t] = newT]
        /\ freeable' = [freeable EXCEPT ![t] = kept]
        /\ gGranted' = gGranted - deltaG
        /\ gTunable' = gTunable - spilled
        /\ gFreeable' = gFreeable - freeable[t] + kept
        /\ shrankOnce' = TRUE
        /\ UNCHANGED <<phase, untunable, reclaimReq, abortReq,
                       gUntunable, gBound, badAbortWithFreeable, abortedOnce, reclaimedOnce>>

MonitorRequestReclaim ==
  /\ ReportedTotal > HardLimit
  /\ gFreeable > 0
  /\ \E t \in Threads : freeable[t] > 0 /\ ~reclaimReq[t]
  /\ reclaimReq' = [t \in Threads |-> IF freeable[t] > 0 THEN TRUE ELSE reclaimReq[t]]
  /\ UNCHANGED <<phase, untunable, tunable, grant, freeable, abortReq,
                 gUntunable, gTunable, gFreeable, gGranted, gBound,
                 badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce>>

ThreadDrainFreeable(t) ==
  /\ reclaimReq[t]
  /\ LET rel == freeable[t]
     IN /\ freeable' = [freeable EXCEPT ![t] = 0]
        /\ gFreeable' = gFreeable - rel
        /\ reclaimReq' = [reclaimReq EXCEPT ![t] = FALSE]
        /\ reclaimedOnce' = TRUE
        /\ UNCHANGED <<phase, untunable, tunable, grant, abortReq,
                       gUntunable, gTunable, gGranted, gBound,
                       badAbortWithFreeable, shrankOnce, abortedOnce>>

MonitorAbortLargest ==
  /\ ReportedTotal > HardLimit
  /\ IF Mutant = "skip_reclaim_before_abort" THEN TRUE ELSE gFreeable = 0
  /\ \E t \in Threads :
       /\ phase[t] = "running"
       /\ ~abortReq[t]
       /\ untunable[t] > 0
       /\ \A o \in Threads : (phase[o] = "running" /\ ~abortReq[o]) => untunable[t] >= untunable[o]
       /\ abortReq' = [abortReq EXCEPT ![t] = TRUE]
       /\ badAbortWithFreeable' = (badAbortWithFreeable \/ (gFreeable > 0))
       /\ abortedOnce' = TRUE
  /\ UNCHANGED <<phase, untunable, tunable, grant, freeable, reclaimReq,
                 gUntunable, gTunable, gFreeable, gGranted, gBound,
                 shrankOnce, reclaimedOnce>>

FinishQuery(t) ==
  /\ phase[t] = "running"
  /\ LET freed == untunable[t] + tunable[t]
         rawFreeable == freeable[t] + freed
         underPressure == reclaimReq[t] \/ (ReportedTotal > HardLimit)
         kept == IF Mutant = "no_trim_on_end"
                 THEN rawFreeable
                 ELSE IF underPressure THEN 0 ELSE Min2(RetainCap, rawFreeable)
         newG == gGranted - grant[t]
         newGU == gUntunable - untunable[t]
         newGT == gTunable - tunable[t]
         newGF == gFreeable - freeable[t] + kept
         nRem == IF grant[t] > 0 THEN NumActive - 1 ELSE NumActive
     IN /\ phase' = [phase EXCEPT ![t] = "idle"]
        /\ untunable' = [untunable EXCEPT ![t] = 0]
        /\ tunable' = [tunable EXCEPT ![t] = 0]
        /\ grant' = [grant EXCEPT ![t] = 0]
        /\ freeable' = [freeable EXCEPT ![t] = kept]
        /\ reclaimReq' = [reclaimReq EXCEPT ![t] = FALSE]
        /\ abortReq' = [abortReq EXCEPT ![t] = FALSE]
        /\ gUntunable' = newGU
        /\ gTunable' = newGT
        /\ gFreeable' = newGF
        /\ gGranted' = newG
        /\ gBound' = ComputeBound(newGU, nRem)
        /\ UNCHANGED <<badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce>>

Next ==
  \/ \E t \in Threads :
       \/ StartQuery(t)
       \/ AllocUntunable(t)
       \/ AcquireWorkarea(t)
       \/ GrowTunable(t)
       \/ PullShrink(t)
       \/ ThreadDrainFreeable(t)
       \/ FinishQuery(t)
  \/ MonitorRequestReclaim
  \/ MonitorAbortLargest

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ phase \in [Threads -> {"idle", "running"}]
  /\ untunable \in [Threads -> Int]
  /\ \A t \in Threads : untunable[t] >= 0 /\ untunable[t] <= MaxUntunable
  /\ tunable \in [Threads -> Int]
  /\ \A t \in Threads : tunable[t] >= 0 /\ tunable[t] <= OpMax
  /\ grant \in [Threads -> Int]
  /\ \A t \in Threads : grant[t] >= 0 /\ grant[t] <= OpMax
  /\ freeable \in [Threads -> Int]
  /\ \A t \in Threads : freeable[t] >= 0 /\ freeable[t] <= RetainCap + MaxUntunable + OpMax
  /\ reclaimReq \in [Threads -> BOOLEAN]
  /\ abortReq \in [Threads -> BOOLEAN]
  /\ gUntunable \in 0..(Cardinality(Threads) * MaxUntunable)
  /\ gTunable \in 0..(Cardinality(Threads) * OpMax * 2)
  /\ gFreeable \in 0..(Cardinality(Threads) * (RetainCap + MaxUntunable + OpMax))
  /\ gGranted \in 0..(Cardinality(Threads) * OpMax)
  /\ gBound \in Floor..OpMax
  /\ badAbortWithFreeable \in BOOLEAN
  /\ shrankOnce \in BOOLEAN
  /\ abortedOnce \in BOOLEAN
  /\ reclaimedOnce \in BOOLEAN

C1_AccountingExact ==
  /\ gUntunable = SumThreads(untunable)
  /\ gTunable = SumThreads(tunable)
  /\ gFreeable = SumThreads(freeable)
  /\ gGranted = SumThreads(grant)
  /\ ReportedTotal = gUntunable + gTunable + gFreeable

C2_GrantBounded ==
  /\ \A t \in Threads : tunable[t] <= grant[t]
  /\ gGranted <= IF NumActive = 0
                 THEN 0
                 ELSE Max2(SoftTarget + (NumActive - 1) * Floor, NumActive * Floor)

\* Well-formedness: every active workarea holds at least Floor, and freeable stays <= RetainCap
GrantWellFormed ==
  /\ \A t \in Threads : grant[t] = 0 \/ grant[t] >= Floor
  /\ \A t \in Threads : freeable[t] <= RetainCap

C3_IdleClean ==
  \A t \in Threads :
    phase[t] = "idle" =>
      /\ untunable[t] = 0
      /\ tunable[t] = 0
      /\ grant[t] = 0
      /\ freeable[t] <= RetainCap
      /\ ~abortReq[t]

C4_ReclaimBeforeAbort == ~badAbortWithFreeable

IndInv ==
  /\ TypeOK
  /\ C1_AccountingExact
  /\ C2_GrantBounded
  /\ GrantWellFormed
  /\ C3_IdleClean
  /\ C4_ReclaimBeforeAbort

NotShrank == ~shrankOnce
NotReclaimed == ~reclaimedOnce
NotAborted == ~abortedOnce

CInit ==
  /\ Threads = {"t1", "t2"}
  /\ Mutant = "none"
  /\ Floor \in 1..2
  /\ OpMax \in 2..5
  /\ Floor <= OpMax
  /\ SoftTarget \in 2..8
  /\ HardLimit \in 2..10
  /\ SoftTarget <= HardLimit
  /\ RetainCap \in 1..3
  /\ MaxUntunable \in 1..4

=============================================================================
