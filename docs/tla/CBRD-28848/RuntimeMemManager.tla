------------------------ MODULE RuntimeMemManager ------------------------
EXTENDS Integers, FiniteSets, TLC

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
          policy,
          untunable,
          tunable,
          grant,
          countedInAuto,
          freeable,
          reclaimReq,
          abortReq,
          accParked,
          pendingAborts,
          gUntunable,
          gTunable,
          gFreeable,
          gGranted,
          gActiveAuto,
          gBound,
          badAbortWithFreeable,
          shrankOnce,
          abortedOnce,
          reclaimedOnce,
          policyToggledOnce,
          badAbortUnbound,
          badStallOnUnbound,
          cursorBypassedOnce

\* apalache-type: phase Str -> Str
\* apalache-type: policy Str
\* apalache-type: untunable Str -> Int
\* apalache-type: tunable Str -> Int
\* apalache-type: grant Str -> Int
\* apalache-type: countedInAuto Str -> Bool
\* apalache-type: freeable Str -> Int
\* apalache-type: reclaimReq Str -> Bool
\* apalache-type: abortReq Str -> Bool
\* apalache-type: accParked Str -> Bool
\* apalache-type: pendingAborts Int
\* apalache-type: gUntunable Int
\* apalache-type: gTunable Int
\* apalache-type: gFreeable Int
\* apalache-type: gGranted Int
\* apalache-type: gActiveAuto Int
\* apalache-type: gBound Int
\* apalache-type: badAbortWithFreeable Bool
\* apalache-type: shrankOnce Bool
\* apalache-type: abortedOnce Bool
\* apalache-type: reclaimedOnce Bool
\* apalache-type: policyToggledOnce Bool
\* apalache-type: badAbortUnbound Bool
\* apalache-type: badStallOnUnbound Bool
\* apalache-type: cursorBypassedOnce Bool

vars == <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
          accParked, pendingAborts,
          gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
          badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
          badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

\* @type: (Str -> Int) => Int;
SumThreads(f) ==
  (IF "t1" \in Threads THEN f["t1"] ELSE 0)
  + (IF "t2" \in Threads THEN f["t2"] ELSE 0)
  + (IF "t3" \in Threads THEN f["t3"] ELSE 0)

Max2(a, b) == IF a >= b THEN a ELSE b
Min2(a, b) == IF a <= b THEN a ELSE b

ActiveWorkareas == {t \in Threads : grant[t] > 0 /\ countedInAuto[t]}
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
  /\ policy = "auto"
  /\ untunable = [t \in Threads |-> 0]
  /\ tunable = [t \in Threads |-> 0]
  /\ grant = [t \in Threads |-> 0]
  /\ countedInAuto = [t \in Threads |-> FALSE]
  /\ freeable = [t \in Threads |-> 0]
  /\ reclaimReq = [t \in Threads |-> FALSE]
  /\ abortReq = [t \in Threads |-> FALSE]
  /\ accParked = [t \in Threads |-> FALSE]
  /\ pendingAborts = 0
  /\ gUntunable = 0
  /\ gTunable = 0
  /\ gFreeable = 0
  /\ gGranted = 0
  /\ gActiveAuto = 0
  /\ gBound = Min2(OpMax, SoftTarget)
  /\ badAbortWithFreeable = FALSE
  /\ shrankOnce = FALSE
  /\ abortedOnce = FALSE
  /\ reclaimedOnce = FALSE
  /\ policyToggledOnce = FALSE
  /\ badAbortUnbound = FALSE
  /\ badStallOnUnbound = FALSE
  /\ cursorBypassedOnce = FALSE

TogglePolicy ==
  /\ policy' = IF policy = "auto" THEN "manual" ELSE "auto"
  /\ policyToggledOnce' = TRUE
  /\ UNCHANGED <<phase, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

StartQuery(t) ==
  /\ phase[t] = "idle"
  /\ ~abortReq[t]
  /\ phase' = [phase EXCEPT ![t] = "running"]
  /\ accParked' = [accParked EXCEPT ![t] = FALSE]
  /\ UNCHANGED <<policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

\* Execution RPC ended while a cursor stays open: thread heap unbinds, qctx/membuf untunable bytes stay in acc.
\* Allowed even if abortReq[t] = TRUE to model the late-unbind race right after Stage 2 sets abort_req.
ParkCursor(t) ==
  /\ phase[t] = "running"
  /\ tunable[t] = 0
  /\ grant[t] = 0
  /\ ~countedInAuto[t]
  /\ untunable[t] > 0
  /\ phase' = [phase EXCEPT ![t] = "cursor_open"]
  /\ UNCHANGED <<policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

\* Client closes the open cursor: frees untunable bytes, trims freeable, clears abortReq, optionally parks acc.
CloseCursor(t) ==
  /\ phase[t] = "cursor_open"
  /\ LET freed == untunable[t]
         rawFreeable == freeable[t] + freed
         underPressure == reclaimReq[t] \/ (ReportedTotal > HardLimit)
         kept == IF Mutant = "no_trim_on_end"
                 THEN rawFreeable
                 ELSE IF underPressure THEN 0 ELSE Min2(RetainCap, rawFreeable)
         newGU == gUntunable - freed
         newGF == gFreeable - freeable[t] + kept
     IN /\ phase' = [phase EXCEPT ![t] = "idle"]
        /\ untunable' = [untunable EXCEPT ![t] = 0]
        /\ freeable' = [freeable EXCEPT ![t] = kept]
        /\ reclaimReq' = [reclaimReq EXCEPT ![t] = FALSE]
        /\ abortReq' = [abortReq EXCEPT ![t] = FALSE]
        /\ accParked' = [accParked EXCEPT ![t] = ~underPressure]
        /\ pendingAborts' = IF abortReq[t] THEN pendingAborts - 1 ELSE pendingAborts
        /\ gUntunable' = newGU
        /\ gFreeable' = newGF
        /\ gBound' = ComputeBound(newGU, NumActive)
        /\ UNCHANGED <<policy, tunable, grant, countedInAuto,
                       gTunable, gGranted, gActiveAuto,
                       badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

\* rtmem_heap_drop_spare_caches unlinks and frees a parked account while the thread is idle.
DropParked(t) ==
  /\ phase[t] = "idle"
  /\ accParked[t]
  /\ accParked' = [accParked EXCEPT ![t] = FALSE]
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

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
        /\ UNCHANGED <<phase, policy, tunable, grant, countedInAuto, reclaimReq, abortReq,
                       accParked, pendingAborts,
                       gTunable, gGranted, gActiveAuto, badAbortWithFreeable,
                       shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

AcquireWorkarea(t) ==
  /\ phase[t] = "running"
  /\ ~abortReq[t]
  /\ grant[t] = 0
  /\ IF policy = "manual"
     THEN /\ grant' = [grant EXCEPT ![t] = OpMax]
          /\ countedInAuto' = [countedInAuto EXCEPT ![t] = FALSE]
          /\ UNCHANGED <<gGranted, gActiveAuto, gBound>>
     ELSE LET nNew == NumActive + 1
              b == ComputeBound(gUntunable, nNew)
              avail == IF SoftTarget > gUntunable + gGranted
                       THEN SoftTarget - (gUntunable + gGranted)
                       ELSE 0
              gVal == IF Mutant = "no_prereserve"
                      THEN OpMax
                      ELSE IF avail >= b THEN b ELSE Max2(Floor, Min2(b, avail))
          IN /\ grant' = [grant EXCEPT ![t] = gVal]
             /\ countedInAuto' = [countedInAuto EXCEPT ![t] = TRUE]
             /\ gGranted' = gGranted + gVal
             /\ gActiveAuto' = gActiveAuto + 1
             /\ gBound' = b
  /\ UNCHANGED <<phase, policy, untunable, tunable, freeable, reclaimReq, abortReq,
                 accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable,
                 badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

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
        /\ UNCHANGED <<phase, policy, untunable, grant, countedInAuto, reclaimReq, abortReq,
                       accParked, pendingAborts,
                       gUntunable, gGranted, gActiveAuto, gBound,
                       badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

PullShrink(t) ==
  /\ phase[t] = "running"
  /\ ~abortReq[t]
  /\ countedInAuto[t]
  /\ policy = "auto"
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
        /\ UNCHANGED <<phase, policy, untunable, countedInAuto, reclaimReq, abortReq,
                       accParked, pendingAborts,
                       gUntunable, gActiveAuto, gBound, badAbortWithFreeable, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

MonitorRequestReclaim ==
  /\ ReportedTotal > HardLimit
  /\ gFreeable > 0
  /\ \E t \in Threads : freeable[t] > 0 /\ ~reclaimReq[t]
  /\ reclaimReq' = [t \in Threads |-> IF freeable[t] > 0 THEN TRUE ELSE reclaimReq[t]]
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, abortReq,
                 accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

ThreadDrainFreeable(t) ==
  /\ reclaimReq[t]
  /\ LET rel == freeable[t]
     IN /\ freeable' = [freeable EXCEPT ![t] = 0]
        /\ gFreeable' = gFreeable - rel
        /\ reclaimReq' = [reclaimReq EXCEPT ![t] = FALSE]
        /\ reclaimedOnce' = TRUE
        /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, abortReq,
                       accParked, pendingAborts,
                       gUntunable, gTunable, gGranted, gActiveAuto, gBound,
                       badAbortWithFreeable, shrankOnce, abortedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

MonitorCancelAbort ==
  /\ ReportedTotal <= HardLimit
  /\ pendingAborts > 0
  /\ abortReq' = [t \in Threads |-> FALSE]
  /\ pendingAborts' = 0
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                 accParked,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

MonitorAbortLargest ==
  /\ ReportedTotal > HardLimit
  /\ IF Mutant = "skip_reclaim_before_abort" THEN TRUE ELSE (gUntunable + gTunable > HardLimit)
  /\ LET boundAborting == \E o \in Threads : phase[o] = "running" /\ abortReq[o]
         unboundAborting == \E o \in Threads : phase[o] = "cursor_open" /\ abortReq[o]
         alreadyAborting ==
           IF Mutant = "abort_unbound_cursor" \/ Mutant = "stall_on_unbound_abort"
           \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-abort-unbound.cfg and mutant-stall-on-unbound-abort.cfg
           THEN boundAborting \/ unboundAborting
           ELSE boundAborting
     IN IF Mutant = "stall_on_unbound_abort"
           /\ ~boundAborting
           /\ unboundAborting
           /\ \E r \in Threads : phase[r] = "running" /\ ~abortReq[r] /\ untunable[r] > 0
        \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-stall-on-unbound-abort.cfg
        THEN /\ badStallOnUnbound' = TRUE
             /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                            abortReq, accParked, pendingAborts,
                            gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                            badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                            badAbortUnbound, cursorBypassedOnce>>
        ELSE /\ ~alreadyAborting
             /\ \E t \in Threads :
                  /\ IF Mutant = "abort_parked_account"
                     \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-abort-parked.cfg
                     THEN (phase[t] = "running" \/ accParked[t]) /\ ~abortReq[t]
                     ELSE IF Mutant = "abort_unbound_cursor"
                          \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-abort-unbound.cfg
                          THEN /\ phase[t] \in {"running", "cursor_open"}
                               /\ ~accParked[t]
                               /\ ~abortReq[t]
                               /\ untunable[t] > 0
                               /\ \A o \in Threads : (phase[o] \in {"running", "cursor_open"} /\ ~abortReq[o]) => untunable[t] >= untunable[o]
                          ELSE /\ phase[t] = "running"
                               /\ ~accParked[t]
                               /\ ~abortReq[t]
                               /\ untunable[t] > 0
                               /\ \A o \in Threads : (phase[o] = "running" /\ ~abortReq[o]) => untunable[t] >= untunable[o]
                  /\ abortReq' = [abortReq EXCEPT ![t] = TRUE]
                  /\ pendingAborts' = pendingAborts + 1
                  /\ badAbortWithFreeable' = (badAbortWithFreeable \/ (gUntunable + gTunable <= HardLimit))
                  /\ badAbortUnbound' = (badAbortUnbound \/ (phase[t] = "cursor_open"))
                  /\ cursorBypassedOnce' = (cursorBypassedOnce \/ (phase[t] = "running" /\ \E c \in Threads : phase[c] = "cursor_open" /\ untunable[c] >= untunable[t]))
                  /\ abortedOnce' = TRUE
             /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                            accParked,
                            gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                            shrankOnce, reclaimedOnce, policyToggledOnce, badStallOnUnbound>>

FinishQuery(t) ==
  /\ phase[t] = "running"
  /\ LET freed == untunable[t] + tunable[t]
         rawFreeable == freeable[t] + freed
         underPressure == reclaimReq[t] \/ (ReportedTotal > HardLimit)
         kept == IF Mutant = "no_trim_on_end"
                 THEN rawFreeable
                 ELSE IF underPressure THEN 0 ELSE Min2(RetainCap, rawFreeable)
         wasCounted == IF Mutant = "policy_toggle_drift"
                       THEN (grant[t] > 0 /\ policy = "auto")
                       ELSE countedInAuto[t]
         newG == IF wasCounted THEN Max2(0, gGranted - grant[t]) ELSE gGranted
         newAct == IF wasCounted THEN Max2(0, gActiveAuto - 1) ELSE gActiveAuto
         newGU == gUntunable - untunable[t]
         newGT == gTunable - tunable[t]
         newGF == gFreeable - freeable[t] + kept
         nRem == IF countedInAuto[t] THEN NumActive - 1 ELSE NumActive
     IN /\ phase' = [phase EXCEPT ![t] = "idle"]
        /\ untunable' = [untunable EXCEPT ![t] = 0]
        /\ tunable' = [tunable EXCEPT ![t] = 0]
        /\ grant' = [grant EXCEPT ![t] = 0]
        /\ countedInAuto' = [countedInAuto EXCEPT ![t] = FALSE]
        /\ freeable' = [freeable EXCEPT ![t] = kept]
        /\ reclaimReq' = [reclaimReq EXCEPT ![t] = FALSE]
        /\ abortReq' = [abortReq EXCEPT ![t] = FALSE]
        /\ accParked' = [accParked EXCEPT ![t] = ~underPressure]
        /\ pendingAborts' = IF abortReq[t] THEN pendingAborts - 1 ELSE pendingAborts
        /\ gUntunable' = newGU
        /\ gTunable' = newGT
        /\ gFreeable' = newGF
        /\ gGranted' = newG
        /\ gActiveAuto' = newAct
        /\ gBound' = ComputeBound(newGU, nRem)
        /\ UNCHANGED <<policy, badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce>>

Next ==
  \/ \E t \in Threads :
       \/ StartQuery(t)
       \/ ParkCursor(t)
       \/ CloseCursor(t)
       \/ DropParked(t)
       \/ AllocUntunable(t)
       \/ AcquireWorkarea(t)
       \/ GrowTunable(t)
       \/ PullShrink(t)
       \/ ThreadDrainFreeable(t)
       \/ FinishQuery(t)
  \/ TogglePolicy
  \/ MonitorRequestReclaim
  \/ MonitorCancelAbort
  \/ MonitorAbortLargest

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ phase \in [Threads -> {"idle", "running", "cursor_open"}]
  /\ policy \in {"auto", "manual"}
  /\ untunable \in [Threads -> Int]
  /\ \A t \in Threads : untunable[t] >= 0 /\ untunable[t] <= MaxUntunable
  /\ tunable \in [Threads -> Int]
  /\ \A t \in Threads : tunable[t] >= 0 /\ tunable[t] <= OpMax
  /\ grant \in [Threads -> Int]
  /\ \A t \in Threads : grant[t] >= 0 /\ grant[t] <= OpMax
  /\ countedInAuto \in [Threads -> BOOLEAN]
  /\ freeable \in [Threads -> Int]
  /\ \A t \in Threads : freeable[t] >= 0 /\ freeable[t] <= RetainCap + MaxUntunable + OpMax
  /\ reclaimReq \in [Threads -> BOOLEAN]
  /\ abortReq \in [Threads -> BOOLEAN]
  /\ accParked \in [Threads -> BOOLEAN]
  /\ pendingAborts \in 0..Cardinality(Threads)
  /\ gUntunable \in 0..(Cardinality(Threads) * MaxUntunable)
  /\ gTunable \in 0..(Cardinality(Threads) * OpMax * 2)
  /\ gFreeable \in 0..(Cardinality(Threads) * (RetainCap + MaxUntunable + OpMax))
  /\ gGranted \in 0..(Cardinality(Threads) * OpMax)
  /\ gActiveAuto \in 0..Cardinality(Threads)
  /\ gBound \in Floor..OpMax
  /\ badAbortWithFreeable \in BOOLEAN
  /\ shrankOnce \in BOOLEAN
  /\ abortedOnce \in BOOLEAN
  /\ reclaimedOnce \in BOOLEAN
  /\ policyToggledOnce \in BOOLEAN
  /\ badAbortUnbound \in BOOLEAN
  /\ badStallOnUnbound \in BOOLEAN
  /\ cursorBypassedOnce \in BOOLEAN

C1_AccountingExact ==
  /\ gUntunable = SumThreads(untunable)
  /\ gTunable = SumThreads(tunable)
  /\ gFreeable = SumThreads(freeable)
  /\ gGranted = SumThreads([t \in Threads |-> IF countedInAuto[t] THEN grant[t] ELSE 0])
  /\ gActiveAuto = NumActive
  /\ ReportedTotal = gUntunable + gTunable + gFreeable

C2_GrantBounded ==
  /\ \A t \in Threads : tunable[t] <= grant[t]
  /\ gGranted <= IF NumActive = 0
                 THEN 0
                 ELSE Max2(SoftTarget + (NumActive - 1) * Floor, NumActive * Floor)

\* Well-formedness: every active workarea holds at least Floor, and freeable stays <= RetainCap
GrantWellFormed ==
  /\ \A t \in Threads : (grant[t] = 0 \/ grant[t] >= Floor)
  /\ \A t \in Threads : (grant[t] = 0) => ~countedInAuto[t]
  /\ \A t \in Threads : freeable[t] <= RetainCap

C3_IdleClean ==
  /\ (\A t \in Threads :
        phase[t] = "idle" =>
          /\ untunable[t] = 0
          /\ tunable[t] = 0
          /\ grant[t] = 0
          /\ ~countedInAuto[t]
          /\ freeable[t] <= RetainCap
          /\ ~abortReq[t])
  /\ ((\A t \in Threads : phase[t] = "idle") => (gActiveAuto = 0 /\ gGranted = 0))

C4_ReclaimBeforeAbort == ~badAbortWithFreeable

C5_PendingAbortsAndParked ==
  /\ pendingAborts = SumThreads([t \in Threads |-> IF abortReq[t] THEN 1 ELSE 0])
  /\ \A t \in Threads : accParked[t] => (phase[t] = "idle" /\ untunable[t] = 0 /\ tunable[t] = 0 /\ ~abortReq[t])

C6_AbortOnlyBound == ~badAbortUnbound /\ ~badStallOnUnbound

CursorWellFormed ==
  \A t \in Threads :
    phase[t] = "cursor_open" =>
      /\ untunable[t] > 0
      /\ tunable[t] = 0
      /\ grant[t] = 0
      /\ ~countedInAuto[t]
      /\ ~accParked[t]

IndInv ==
  /\ TypeOK
  /\ C1_AccountingExact
  /\ C2_GrantBounded
  /\ GrantWellFormed
  /\ C3_IdleClean
  /\ C4_ReclaimBeforeAbort
  /\ C5_PendingAbortsAndParked
  /\ C6_AbortOnlyBound
  /\ CursorWellFormed

NotShrank == ~shrankOnce
NotReclaimed == ~reclaimedOnce
NotAborted == ~abortedOnce
NotPolicyToggled == ~policyToggledOnce
NotCursorBypassed == ~cursorBypassedOnce

ThreadSym == Permutations(Threads)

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
