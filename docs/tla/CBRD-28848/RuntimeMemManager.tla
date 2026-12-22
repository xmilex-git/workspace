------------------------ MODULE RuntimeMemManager ------------------------
EXTENDS Integers, FiniteSets, TLC

\* Core server-wide runtime memory (rtmem) manager:
\* - Separates tunable work memory, untunable runtime memory, and per-thread freeable pool
\* - Pre-reserves workarea grants against SoftTarget (runtime_memory_target), and under the manual policy the configured
\*   size against ManualTarget (7/8 of runtime_memory_limit); without a limit the manual policy reserves nothing
\* - Dynamic atomic-pull shrink when global bound drops
\* - Two-stage HardLimit (runtime_memory_limit) enforcement: Stage 1 freeable reclaim -> Stage 2 abort largest untunable

CONSTANTS Threads,
          Ineligible,
          SoftTarget,
          HardLimit,
          RetainCap,
          Floor,
          OpMax,
          MaxUntunable,
          Mutant

\* apalache-type: Threads Set(Str)
\* apalache-type: Ineligible Set(Str)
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
          killState,
          accParked,
          pendingAborts,
          gUntunable,
          gTunable,
          gFreeable,
          gGranted,
          gActiveAuto,
          gBound,
          badAbortWithFreeable,
          badAbortAfterRelief,
          shrankOnce,
          abortedOnce,
          reclaimedOnce,
          policyToggledOnce,
          badAbortUnbound,
          badStallOnUnbound,
          cursorBypassedOnce,
          badAbortBystander,
          badKillIneligible,
          badFallbackSmall,
          badInterruptSmaller,
          badKillAfterRelief,
          sessionKilledOnce,
          ineligibleShieldedOnce,
          multiVictimSelectedOnce,
          unmarkCancelledOnce,
          detached,
          staleTran,
          badKillWrongTran,
          badInlineKillDeadlock,
          detachedKillSafeOnce,
          limitEnabled,
          pressureMode,
          badStaleDisableState,
          badTranClobbered,
          disableLimitSafeOnce,
          reattachSafeOnce

\* apalache-type: phase Str -> Str
\* apalache-type: policy Str
\* apalache-type: untunable Str -> Int
\* apalache-type: tunable Str -> Int
\* apalache-type: grant Str -> Int
\* apalache-type: countedInAuto Str -> Bool
\* apalache-type: freeable Str -> Int
\* apalache-type: reclaimReq Str -> Bool
\* apalache-type: abortReq Str -> Bool
\* apalache-type: killState Str -> Str
\* apalache-type: accParked Str -> Bool
\* apalache-type: pendingAborts Int
\* apalache-type: gUntunable Int
\* apalache-type: gTunable Int
\* apalache-type: gFreeable Int
\* apalache-type: gGranted Int
\* apalache-type: gActiveAuto Int
\* apalache-type: gBound Int
\* apalache-type: badAbortWithFreeable Bool
\* apalache-type: badAbortAfterRelief Bool
\* apalache-type: shrankOnce Bool
\* apalache-type: abortedOnce Bool
\* apalache-type: reclaimedOnce Bool
\* apalache-type: policyToggledOnce Bool
\* apalache-type: badAbortUnbound Bool
\* apalache-type: badStallOnUnbound Bool
\* apalache-type: cursorBypassedOnce Bool
\* apalache-type: badAbortBystander Bool
\* apalache-type: badKillIneligible Bool
\* apalache-type: badFallbackSmall Bool
\* apalache-type: badInterruptSmaller Bool
\* apalache-type: badKillAfterRelief Bool
\* apalache-type: sessionKilledOnce Bool
\* apalache-type: ineligibleShieldedOnce Bool
\* apalache-type: multiVictimSelectedOnce Bool
\* apalache-type: unmarkCancelledOnce Bool
\* apalache-type: detached Str -> Bool
\* apalache-type: staleTran Str -> Bool
\* apalache-type: badKillWrongTran Bool
\* apalache-type: badInlineKillDeadlock Bool
\* apalache-type: detachedKillSafeOnce Bool
\* apalache-type: limitEnabled Bool
\* apalache-type: pressureMode Bool
\* apalache-type: badStaleDisableState Bool
\* apalache-type: badTranClobbered Bool
\* apalache-type: disableLimitSafeOnce Bool
\* apalache-type: reattachSafeOnce Bool

vars == <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
          killState, accParked, pendingAborts,
          gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
          badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
          badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
          badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
          sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
          detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce,
          limitEnabled, pressureMode, badStaleDisableState, badTranClobbered,
          disableLimitSafeOnce, reattachSafeOnce>>

StateView == <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
               killState, accParked, pendingAborts,
               gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
               badAbortWithFreeable, badAbortAfterRelief, badAbortUnbound, badStallOnUnbound,
               badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
               detached, staleTran, badKillWrongTran, badInlineKillDeadlock,
               limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, policyToggledOnce>>

MinVictim == 2

\* @type: (Str -> Int) => Int;
SumThreads(f) ==
  (IF "t1" \in Threads THEN f["t1"] ELSE 0)
  + (IF "t2" \in Threads THEN f["t2"] ELSE 0)
  + (IF "t3" \in Threads THEN f["t3"] ELSE 0)

Max2(a, b) == IF a >= b THEN a ELSE b
Min2(a, b) == IF a <= b THEN a ELSE b

\* @type: (Str) => Int;
ExpectedReclaim(o) ==
  IF phase[o] = "running" THEN untunable[o] + tunable[o] ELSE Max2(1, untunable[o] \div 2)

\* Stage 2 victim choice (rtmem_stage2_enforce), one scan under all bucket locks. A session no connection holds comes
\* first and counts in full; connected sessions follow by size, idle memory discounted, until the excess is covered.
KillQueued == {"queued", "queued_detached"}

\* @type: (Str) => Int;
SessBytes(o) == untunable[o] + tunable[o]

RemExcess ==
  (gUntunable + gTunable - HardLimit)
  - SumThreads([o \in Threads |-> IF killState[o] \in KillQueued \union {"force_destroy"} THEN SessBytes(o) ELSE 0])

\* @type: (Str) => Bool;
Candidate(o) ==
  /\ phase[o] # "idle"
  /\ ~accParked[o]
  /\ killState[o] \in {"none", "grace"}
  /\ untunable[o] >= MinVictim

\* The code breaks ties by scan order; any fixed order will do.
\* @type: (Str) => Int;
ScanRank(o) == IF o = "t1" THEN 1 ELSE IF o = "t2" THEN 2 ELSE 3

\* @type: (Str, Str) => Bool;
BySize(a, b) ==
  \/ untunable[a] > untunable[b]
  \/ untunable[a] = untunable[b] /\ SessBytes(a) > SessBytes(b)
  \/ untunable[a] = untunable[b] /\ SessBytes(a) = SessBytes(b) /\ ScanRank(a) < ScanRank(b)

\* @type: (Str, Str) => Bool;
Beats(a, b) ==
  IF Mutant # "connected_by_size" /\ detached[a] # detached[b] THEN detached[a] ELSE BySize(a, b)

\* @type: (Str) => Int;
FullCredit(o) == IF detached[o] THEN SessBytes(o) ELSE ExpectedReclaim(o)

\* @type: (Str) => Int;
Credit(o) == IF Mutant \in {"connected_by_size", "detached_discounted"} THEN ExpectedReclaim(o) ELSE FullCredit(o)

\* @type: (Str) => Int;
CoveredBefore(t) ==
  SumThreads([o \in Threads |->
                IF Candidate(o) /\ o # t /\ Beats(o, t) /\ (Mutant = "interrupt_smaller" => o \notin Ineligible)
                THEN Credit(o) ELSE 0])

\* @type: (Str) => Bool;
Selected(t) ==
  /\ Candidate(t)
  /\ (Mutant = "kill_ineligible" \/ t \notin Ineligible)
  /\ RemExcess > 0
  /\ CoveredBefore(t) <= RemExcess
  /\ (Mutant = "detached_only" => (detached[t] \/ \A o \in Threads : Candidate(o) => ~detached[o]))

ActiveWorkareas == {t \in Threads : grant[t] > 0 /\ countedInAuto[t]}
NumActive == Cardinality(ActiveWorkareas)

ManualTarget == HardLimit - (HardLimit \div 8)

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
  /\ killState = [t \in Threads |-> "none"]
  /\ accParked = [t \in Threads |-> FALSE]
  /\ pendingAborts = 0
  /\ gUntunable = 0
  /\ gTunable = 0
  /\ gFreeable = 0
  /\ gGranted = 0
  /\ gActiveAuto = 0
  /\ gBound = Min2(OpMax, SoftTarget)
  /\ badAbortWithFreeable = FALSE
  /\ badAbortAfterRelief = FALSE
  /\ shrankOnce = FALSE
  /\ abortedOnce = FALSE
  /\ reclaimedOnce = FALSE
  /\ policyToggledOnce = FALSE
  /\ badAbortUnbound = FALSE
  /\ badStallOnUnbound = FALSE
  /\ cursorBypassedOnce = FALSE
  /\ badAbortBystander = FALSE
  /\ badKillIneligible = FALSE
  /\ badFallbackSmall = FALSE
  /\ badInterruptSmaller = FALSE
  /\ badKillAfterRelief = FALSE
  /\ sessionKilledOnce = FALSE
  /\ ineligibleShieldedOnce = FALSE
  /\ multiVictimSelectedOnce = FALSE
  /\ unmarkCancelledOnce = FALSE
  /\ detached = [t \in Threads |-> FALSE]
  /\ staleTran = [t \in Threads |-> FALSE]
  /\ badKillWrongTran = FALSE
  /\ badInlineKillDeadlock = FALSE
  /\ detachedKillSafeOnce = FALSE
  /\ limitEnabled = TRUE
  /\ pressureMode = FALSE
  /\ badStaleDisableState = FALSE
  /\ badTranClobbered = FALSE
  /\ disableLimitSafeOnce = FALSE
  /\ reattachSafeOnce = FALSE

TogglePolicy ==
  /\ policy' = IF policy = "auto" THEN "manual" ELSE "auto"
  /\ policyToggledOnce' = TRUE
  /\ UNCHANGED <<phase, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 killState, accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

StartQuery(t) ==
  /\ phase[t] = "idle"
  /\ ~abortReq[t]
  /\ killState[t] = "none"
  /\ phase' = [phase EXCEPT ![t] = "running"]
  /\ accParked' = [accParked EXCEPT ![t] = FALSE]
  /\ UNCHANGED <<policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 killState, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

\* Idle session acquires persistent session-level untunable memory (session variables / holdable temp files).
HoldSessionMem(t) ==
  /\ phase[t] = "idle"
  /\ ~abortReq[t]
  /\ killState[t] = "none"
  /\ \E n \in {MaxUntunable - 1, MaxUntunable} :
     LET newGU == gUntunable + n
     IN /\ n > 0
        /\ phase' = [phase EXCEPT ![t] = "sess_hold"]
        /\ untunable' = [untunable EXCEPT ![t] = n]
        /\ accParked' = [accParked EXCEPT ![t] = FALSE]
        /\ gUntunable' = newGU
        /\ gBound' = IF Mutant = "stale_bound_on_untunable" THEN gBound ELSE ComputeBound(newGU, NumActive)
        /\ UNCHANGED <<policy, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                       killState, pendingAborts,
                       gTunable, gFreeable, gGranted, gActiveAuto,
                       badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                       badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

\* SET makes a variable of the attached session larger: the mark is read under the account's bucket lock, and the bytes are
\* added after the lock is let go, so a scan may mark the session in between.
AdmitGrowth(t) ==
  /\ phase[t] = "sess_hold"
  /\ ~detached[t]
  /\ untunable[t] < MaxUntunable
  /\ (Mutant = "grow_unchecked" \/ killState[t] = "none")
  \* dead-ok: "sess_grow_marked" is reached by RuntimeMemManager.mutant-grow-unchecked.cfg only
  /\ phase' = [phase EXCEPT ![t] = IF killState[t] = "none" THEN "sess_grow" ELSE "sess_grow_marked"]
  /\ UNCHANGED <<untunable, gUntunable, gBound, policy, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 killState, accParked, pendingAborts,
                 gTunable, gFreeable, gGranted, gActiveAuto,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

AddGrowth(t) ==
  /\ phase[t] = "sess_grow"
  /\ LET newGU == gUntunable + 1
     IN /\ phase' = [phase EXCEPT ![t] = "sess_hold"]
        /\ untunable' = [untunable EXCEPT ![t] = untunable[t] + 1]
        /\ gUntunable' = newGU
        /\ gBound' = IF Mutant = "stale_bound_on_untunable" THEN gBound ELSE ComputeBound(newGU, NumActive)
  /\ UNCHANGED <<policy, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 killState, accParked, pendingAborts,
                 gTunable, gFreeable, gGranted, gActiveAuto,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

\* Client connection detaches from an idle session holding persistent session variables.
DetachSession(t) ==
  /\ phase[t] = "sess_hold"
  /\ ~detached[t]
  /\ killState[t] # "force_destroy"
  /\ detached' = [detached EXCEPT ![t] = TRUE]
  /\ staleTran' = [staleTran EXCEPT ![t] = (Mutant = "stale_tran_kill")]
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 killState, accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

\* Client re-attaches to a detached session holding persistent session variables;
\* generation-tagged CAS prevents a delayed detach clear from overwriting the new tran_index.
ReattachSession(t) ==
  /\ phase[t] = "sess_hold"
  /\ detached[t]
  /\ killState[t] # "force_destroy"
  /\ detached' = [detached EXCEPT ![t] = FALSE]
  /\ staleTran' = [staleTran EXCEPT ![t] = FALSE]
  /\ reattachSafeOnce' = TRUE
  /\ badTranClobbered' = (badTranClobbered \/ (Mutant = "detach_clobbers_reattach"))
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 killState, accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce,
                 limitEnabled, pressureMode, badStaleDisableState, disableLimitSafeOnce>>

\* Runtime disabling of runtime_memory_limit=0 clears pressure mode, marks/aborts, and queued kills.
DisableLimit ==
  /\ limitEnabled
  /\ (pressureMode \/ pendingAborts > 0 \/ \E t \in Threads : killState[t] \in {"grace"} \union KillQueued)
  /\ limitEnabled' = FALSE
  /\ IF Mutant = "no_clear_on_limit_disable"
     \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-no-clear-on-limit-disable.cfg
     THEN /\ UNCHANGED <<pressureMode, abortReq, killState, pendingAborts, disableLimitSafeOnce>>
     ELSE /\ pressureMode' = FALSE
          /\ abortReq' = [t \in Threads |-> FALSE]
          /\ killState' = [t \in Threads |-> IF killState[t] \in {"grace"} \union KillQueued THEN "none" ELSE killState[t]]
          /\ pendingAborts' = 0
          /\ disableLimitSafeOnce' = TRUE
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                 accParked,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce,
                 badStaleDisableState, badTranClobbered, reattachSafeOnce>>

ReenableLimit ==
  /\ ~limitEnabled
  /\ limitEnabled' = TRUE
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 killState, accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce,
                 pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

\* Idle session releases its session-level untunable memory before being killed.
DropSessionHold(t) ==
  /\ phase[t] = "sess_hold"
  /\ killState[t] \notin KillQueued \union {"force_destroy"}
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
        /\ killState' = [killState EXCEPT ![t] = "none"]
        /\ detached' = [detached EXCEPT ![t] = FALSE]
        /\ staleTran' = [staleTran EXCEPT ![t] = FALSE]
        /\ gUntunable' = newGU
        /\ gFreeable' = newGF
        /\ gBound' = ComputeBound(newGU, NumActive)
        /\ UNCHANGED <<policy, tunable, grant, countedInAuto, abortReq,
                       accParked, pendingAborts,
                       gTunable, gGranted, gActiveAuto,
                       badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                       badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                       sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                       badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

\* Execution RPC ended while a cursor stays open: thread heap unbinds, qctx/membuf untunable bytes stay in acc.
\* Allowed even if abortReq[t] = TRUE to model the late-unbind race right after Stage 2 sets abort_req.
ParkCursor(t) ==
  /\ phase[t] = "running"
  /\ killState[t] \notin KillQueued \union {"force_destroy"}
  /\ tunable[t] = 0
  /\ grant[t] = 0
  /\ ~countedInAuto[t]
  /\ untunable[t] > 0
  /\ phase' = [phase EXCEPT ![t] = "cursor_open"]
  /\ UNCHANGED <<policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 killState, accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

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
        /\ killState' = [killState EXCEPT ![t] = "none"]
        /\ accParked' = [accParked EXCEPT ![t] = ~underPressure]
        /\ pendingAborts' = IF abortReq[t] THEN pendingAborts - 1 ELSE pendingAborts
        /\ gUntunable' = newGU
        /\ gFreeable' = newGF
        /\ gBound' = ComputeBound(newGU, NumActive)
        /\ UNCHANGED <<policy, tunable, grant, countedInAuto,
                       gTunable, gGranted, gActiveAuto,
                       badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                       badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

\* rtmem_heap_drop_spare_caches unlinks and frees a parked account while the thread is idle.
DropParked(t) ==
  /\ phase[t] = "idle"
  /\ accParked[t]
  /\ accParked' = [accParked EXCEPT ![t] = FALSE]
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 killState, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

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
        /\ gBound' = IF Mutant = "stale_bound_on_untunable" THEN gBound ELSE ComputeBound(newGU, NumActive)
        /\ UNCHANGED <<phase, policy, tunable, grant, countedInAuto, reclaimReq, abortReq,
                       killState, accParked, pendingAborts,
                       gTunable, gGranted, gActiveAuto, badAbortWithFreeable, badAbortAfterRelief,
                       shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                       badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

(* A running request gives an empty extent back to its own pool. *)
FreeUntunable(t) ==
  /\ phase[t] = "running"
  /\ untunable[t] > 0
  /\ LET underPressure == reclaimReq[t] \/ (ReportedTotal > HardLimit)
         newFree == IF underPressure THEN 0 ELSE Min2(RetainCap, freeable[t] + 1)
         newU == untunable[t] - 1
         newGU == gUntunable - 1
         newGF == gFreeable - freeable[t] + newFree
     IN /\ untunable' = [untunable EXCEPT ![t] = newU]
        /\ freeable' = [freeable EXCEPT ![t] = newFree]
        /\ gUntunable' = newGU
        /\ gFreeable' = newGF
        /\ gBound' = IF Mutant = "stale_bound_on_untunable" THEN gBound ELSE ComputeBound(newGU, NumActive)
        /\ UNCHANGED <<phase, policy, tunable, grant, countedInAuto, reclaimReq, abortReq,
                       killState, accParked, pendingAborts,
                       gTunable, gGranted, gActiveAuto, badAbortWithFreeable, badAbortAfterRelief,
                       shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                       badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

AcquireWorkarea(t) ==
  /\ phase[t] = "running"
  /\ ~abortReq[t]
  /\ grant[t] = 0
  /\ IF policy = "manual" /\ ~limitEnabled
     THEN /\ grant' = [grant EXCEPT ![t] = OpMax]
          /\ countedInAuto' = [countedInAuto EXCEPT ![t] = FALSE]
          /\ UNCHANGED <<gGranted, gActiveAuto, gBound>>
     ELSE LET nNew == NumActive + 1
              manual == policy = "manual"
              cap == IF manual THEN ManualTarget ELSE SoftTarget
              b == IF manual THEN OpMax ELSE ComputeBound(gUntunable, nNew)
              avail == IF cap > gUntunable + gGranted
                       THEN cap - (gUntunable + gGranted)
                       ELSE 0
              gVal == IF Mutant = "no_prereserve" \/ (Mutant = "manual_overcommit" /\ manual)
                      THEN OpMax
                      ELSE IF avail >= b THEN b ELSE Max2(Floor, Min2(b, avail))
          IN /\ grant' = [grant EXCEPT ![t] = gVal]
             /\ countedInAuto' = [countedInAuto EXCEPT ![t] = TRUE]
             /\ gGranted' = gGranted + gVal
             /\ gActiveAuto' = gActiveAuto + 1
             /\ gBound' = ComputeBound(gUntunable, nNew)
  /\ UNCHANGED <<phase, policy, untunable, tunable, freeable, reclaimReq, abortReq,
                 killState, accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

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
                       killState, accParked, pendingAborts,
                       gUntunable, gGranted, gActiveAuto, gBound,
                       badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                       badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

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
         doubleSub == IF Mutant = "concurrent_shrink_double_sub" THEN deltaG ELSE 0
         underPressure == reclaimReq[t] \/ (ReportedTotal > HardLimit)
         rawFree == freeable[t] + spilled
         kept == IF underPressure THEN 0 ELSE Min2(RetainCap, rawFree)
     IN /\ grant' = [grant EXCEPT ![t] = newG]
        /\ tunable' = [tunable EXCEPT ![t] = newT]
        /\ freeable' = [freeable EXCEPT ![t] = kept]
        /\ gGranted' = gGranted - deltaG - doubleSub
        /\ gTunable' = gTunable - spilled
        /\ gFreeable' = gFreeable - freeable[t] + kept
        /\ shrankOnce' = TRUE
        /\ UNCHANGED <<phase, policy, untunable, countedInAuto, reclaimReq, abortReq,
                       killState, accParked, pendingAborts,
                       gUntunable, gActiveAuto, gBound, badAbortWithFreeable, badAbortAfterRelief, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                       badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

MonitorRequestReclaim ==
  /\ limitEnabled
  /\ ReportedTotal > HardLimit
  /\ gFreeable > 0
  /\ \E t \in Threads : freeable[t] > 0 /\ ~reclaimReq[t]
  /\ reclaimReq' = [t \in Threads |-> IF freeable[t] > 0 THEN TRUE ELSE reclaimReq[t]]
  /\ pressureMode' = TRUE
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, abortReq,
                 killState, accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce,
                 limitEnabled, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

ThreadDrainFreeable(t) ==
  /\ reclaimReq[t]
  /\ LET rel == freeable[t]
     IN /\ freeable' = [freeable EXCEPT ![t] = 0]
        /\ gFreeable' = gFreeable - rel
        /\ reclaimReq' = [reclaimReq EXCEPT ![t] = FALSE]
        /\ reclaimedOnce' = TRUE
        /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, abortReq,
                       killState, accParked, pendingAborts,
                       gUntunable, gTunable, gGranted, gActiveAuto, gBound,
                       badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                       badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

MonitorCancelAbort ==
  /\ gUntunable + gTunable <= HardLimit
  /\ (pendingAborts > 0 \/ \E t \in Threads : killState[t] = "grace" \/ (pressureMode /\ ReportedTotal <= HardLimit))
  /\ abortReq' = [t \in Threads |-> FALSE]
  /\ killState' = [t \in Threads |-> IF killState[t] = "grace" THEN "none" ELSE killState[t]]
  /\ pendingAborts' = 0
  /\ pressureMode' = IF ReportedTotal <= HardLimit THEN FALSE ELSE pressureMode
  /\ unmarkCancelledOnce' = (unmarkCancelledOnce \/ (\E t \in Threads : killState[t] = "grace"))
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                 accParked,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce,
                 limitEnabled, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

\* Promote a marked active query to abort interrupt (models 2s delay or alloc while marked).
MonitorPromoteInterrupt(t) ==
  /\ limitEnabled
  /\ gUntunable + gTunable > HardLimit
  /\ killState[t] = "grace"
  /\ Selected(t)
  /\ phase[t] = "running"
  /\ ~abortReq[t]
  /\ abortReq' = [abortReq EXCEPT ![t] = TRUE]
  /\ pendingAborts' = pendingAborts + 1
  /\ abortedOnce' = TRUE
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                 killState, accParked,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

ConfirmAbort(t) ==
  /\ phase[t] = "running"
  /\ abortReq[t]
  /\ IF Mutant = "no_cancel_on_confirm"
     \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-no-cancel-on-confirm.cfg
     THEN TRUE
     ELSE gUntunable + gTunable > HardLimit
  /\ badAbortAfterRelief' = (badAbortAfterRelief \/ (gUntunable + gTunable <= HardLimit))
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 killState, accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

MonitorEscalateKill(t) ==
  /\ limitEnabled
  /\ IF Mutant = "no_unmark_cancel"
     \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-no-unmark-cancel.cfg
     THEN TRUE
     ELSE gUntunable + gTunable > HardLimit /\ Selected(t)
  /\ killState[t] = "grace"
  /\ IF Mutant = "inline_kill_deadlock"
     \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-inline-kill-deadlock.cfg
     THEN /\ killState' = [killState EXCEPT ![t] = "force_destroy"]
          /\ badInlineKillDeadlock' = (badInlineKillDeadlock \/ phase[t] = "sess_hold")
     ELSE /\ killState' = [killState EXCEPT ![t] = IF detached[t] THEN "queued_detached" ELSE "queued"]
          /\ UNCHANGED badInlineKillDeadlock
  /\ badKillAfterRelief' = (badKillAfterRelief \/ (gUntunable + gTunable <= HardLimit))
  /\ sessionKilledOnce' = TRUE
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller,
                 ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badKillWrongTran, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

\* session_control daemon drains the kill queue outside alloc/free hooks and marks force_destroy.
DaemonExecuteKill(t) ==
  /\ killState[t] \in KillQueued
  /\ (limitEnabled \/ Mutant = "no_clear_on_limit_disable")
  /\ killState' = [killState EXCEPT ![t] =
                     IF killState[t] = "queued_detached" /\ ~detached[t]
                     \* dead-ok: "cut_reattached" is reached by RuntimeMemManager.mutant-no-take-back.cfg only
                     THEN IF Mutant = "no_take_back" THEN "cut_reattached" ELSE "none"
                     ELSE "force_destroy"]
  /\ badStaleDisableState' = (badStaleDisableState \/ ~limitEnabled)
  /\ badKillWrongTran' = (badKillWrongTran
                          \/ (detached[t] /\ staleTran[t] /\ \E o \in Threads : o # t /\ phase[o] = "running")
                          \/ (Mutant = "interrupt_after_shutdown" /\ \E o \in Threads : o # t /\ phase[o] = "running"))
  /\ detachedKillSafeOnce' = (detachedKillSafeOnce \/ (detached[t] /\ ~staleTran[t] /\ limitEnabled /\ \E o \in Threads : o # t /\ phase[o] = "running"))
  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                 accParked, pendingAborts,
                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                 badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                 badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                 badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                 detached, staleTran, badInlineKillDeadlock, limitEnabled, pressureMode, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

CompleteSessionKill(t) ==
  /\ killState[t] = "force_destroy"
  /\ phase[t] # "sess_grow"
  /\ IF Mutant = "no_session_cleanup"
     \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-no-session-cleanup.cfg
     THEN /\ phase' = [phase EXCEPT ![t] = "idle"]
          /\ killState' = [killState EXCEPT ![t] = "none"]
          /\ detached' = [detached EXCEPT ![t] = FALSE]
          /\ staleTran' = [staleTran EXCEPT ![t] = FALSE]
          /\ UNCHANGED <<policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq, abortReq,
                         accParked, pendingAborts,
                         gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                         badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                         badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                         badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                         sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                         badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>
     ELSE LET newG == IF countedInAuto[t] THEN Max2(0, gGranted - grant[t]) ELSE gGranted
              newAct == IF countedInAuto[t] THEN Max2(0, gActiveAuto - 1) ELSE gActiveAuto
              newGU == gUntunable - untunable[t]
              newGT == gTunable - tunable[t]
              newGF == gFreeable - freeable[t]
              nRem == IF countedInAuto[t] THEN NumActive - 1 ELSE NumActive
          IN /\ phase' = [phase EXCEPT ![t] = "idle"]
             /\ untunable' = [untunable EXCEPT ![t] = 0]
             /\ tunable' = [tunable EXCEPT ![t] = 0]
             /\ grant' = [grant EXCEPT ![t] = 0]
             /\ countedInAuto' = [countedInAuto EXCEPT ![t] = FALSE]
             /\ freeable' = [freeable EXCEPT ![t] = 0]
             /\ reclaimReq' = [reclaimReq EXCEPT ![t] = FALSE]
             /\ abortReq' = [abortReq EXCEPT ![t] = FALSE]
             /\ killState' = [killState EXCEPT ![t] = "none"]
             /\ detached' = [detached EXCEPT ![t] = FALSE]
             /\ staleTran' = [staleTran EXCEPT ![t] = FALSE]
             /\ accParked' = [accParked EXCEPT ![t] = FALSE]
             /\ pendingAborts' = IF abortReq[t] THEN pendingAborts - 1 ELSE pendingAborts
             /\ gUntunable' = newGU
             /\ gTunable' = newGT
             /\ gFreeable' = newGF
             /\ gGranted' = newG
             /\ gActiveAuto' = newAct
             /\ gBound' = ComputeBound(newGU, nRem)
             /\ UNCHANGED <<policy, badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                            badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                            badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                            sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                            badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

MonitorAbortLargest ==
  /\ limitEnabled
  /\ ReportedTotal > HardLimit
  /\ IF Mutant = "skip_reclaim_before_abort" THEN TRUE ELSE (gUntunable + gTunable > HardLimit)
  /\ LET boundAborting == \E o \in Threads : phase[o] = "running" /\ abortReq[o]
         unboundAborting == \E o \in Threads : phase[o] = "cursor_open" /\ abortReq[o]
         inFlight == SumThreads([o \in Threads |-> IF killState[o] \in KillQueued \union {"force_destroy"} THEN untunable[o] + tunable[o] ELSE 0])
         graceCovered == SumThreads([o \in Threads |-> IF killState[o] = "grace" /\ o \notin Ineligible THEN ExpectedReclaim(o) ELSE 0])
         remExcess == (gUntunable + gTunable - HardLimit) - inFlight
         largeCand == {o \in Threads :
                         /\ (Mutant = "kill_ineligible" \/ o \notin Ineligible)
                         /\ phase[o] # "idle"
                         /\ ~accParked[o]
                         /\ killState[o] = "none"
                         /\ untunable[o] >= MinVictim}
         smallCand == {o \in Threads :
                         /\ (Mutant = "kill_ineligible" \/ o \notin Ineligible)
                         /\ phase[o] = "running"
                         /\ ~accParked[o]
                         /\ killState[o] = "none"
                         /\ (untunable[o] + tunable[o]) > 0
                         /\ untunable[o] < MinVictim}
         shielded(t) == \E h \in Threads :
                          /\ h \in Ineligible
                          /\ ~detached[t]
                          /\ phase[h] # "idle"
                          /\ ~accParked[h]
                          /\ untunable[h] >= MinVictim
                          /\ (untunable[h] > untunable[t]
                              \/ (untunable[h] = untunable[t] /\ untunable[h] + tunable[h] > untunable[t] + tunable[t]))
                          /\ ExpectedReclaim(h) > remExcess
     IN IF Mutant = "stall_on_unbound_abort"
           /\ ~boundAborting
           /\ unboundAborting
           /\ \E r \in Threads : phase[r] = "running" /\ ~abortReq[r] /\ untunable[r] > 0
        \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-stall-on-unbound-abort.cfg
        THEN /\ badStallOnUnbound' = TRUE
             /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                            abortReq, killState, accParked, pendingAborts,
                            gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                            badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                            badAbortUnbound, cursorBypassedOnce,
                            badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                            sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                            detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>
        ELSE IF Mutant \in {"abort_parked_account", "abort_unbound_cursor", "skip_reclaim_before_abort", "stall_on_unbound_abort"}
             \* dead-ok: mutant-only branch tested by the legacy single-victim mutant cfgs
             THEN /\ ~(IF Mutant = "abort_unbound_cursor" \/ Mutant = "stall_on_unbound_abort" THEN (boundAborting \/ unboundAborting) ELSE boundAborting)
                  /\ \E t \in Threads :
                       /\ IF Mutant = "abort_parked_account"
                          THEN (phase[t] = "running" \/ accParked[t]) /\ ~abortReq[t]
                          ELSE IF Mutant = "abort_unbound_cursor"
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
                       \* dead-ok: mutant-only branch tested by legacy single-victim mutant cfgs
                       /\ abortReq' = [abortReq EXCEPT ![t] = TRUE]
                       /\ pendingAborts' = pendingAborts + 1
                       /\ badAbortWithFreeable' = (badAbortWithFreeable \/ (gUntunable + gTunable <= HardLimit))
                       /\ badAbortUnbound' = (badAbortUnbound \/ (phase[t] = "cursor_open"))
                       /\ abortedOnce' = TRUE
                  /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                                 killState, accParked,
                                 gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                                 badAbortAfterRelief, shrankOnce, reclaimedOnce, policyToggledOnce, badStallOnUnbound,
                                 cursorBypassedOnce, badAbortBystander, badKillIneligible,
                                 badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                                 sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                                 detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>
             ELSE IF Mutant = "abort_bystander"
                  \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-abort-bystander.cfg
                  THEN /\ remExcess > graceCovered
                       /\ \E h \in Threads : phase[h] = "sess_hold" /\ h \notin Ineligible /\ untunable[h] >= MinVictim
                       /\ \E t \in Threads :
                            /\ phase[t] = "running"
                            /\ ~accParked[t]
                            /\ ~abortReq[t]
                            /\ untunable[t] > 0
                            /\ untunable[t] < MinVictim
                            \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-abort-bystander.cfg
                            /\ abortReq' = [abortReq EXCEPT ![t] = TRUE]
                            /\ pendingAborts' = pendingAborts + 1
                            /\ badAbortBystander' = TRUE
                            /\ abortedOnce' = TRUE
                       /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                                      killState, accParked,
                                      gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                                      badAbortWithFreeable, badAbortAfterRelief, shrankOnce, reclaimedOnce, policyToggledOnce,
                                      badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                                      badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                                      sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                                      detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>
                  ELSE IF Mutant = "fallback_small"
                       \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-fallback-small.cfg
                       THEN /\ remExcess > graceCovered
                            /\ largeCand = {}
                            /\ \E t \in smallCand :
                                 \* dead-ok: mutant-only branch tested by RuntimeMemManager.mutant-fallback-small.cfg
                                 /\ killState' = [killState EXCEPT ![t] = "grace"]
                                 /\ abortReq' = IF ~abortReq[t] THEN [abortReq EXCEPT ![t] = TRUE] ELSE abortReq
                                 /\ pendingAborts' = IF ~abortReq[t] THEN pendingAborts + 1 ELSE pendingAborts
                                 /\ badFallbackSmall' = TRUE
                                 /\ abortedOnce' = TRUE
                            /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                                           accParked,
                                           gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                                           badAbortWithFreeable, badAbortAfterRelief, shrankOnce, reclaimedOnce, policyToggledOnce,
                                           badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                                           badAbortBystander, badKillIneligible, badInterruptSmaller, badKillAfterRelief,
                                           sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                                           detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>
                       ELSE LET nextKill == [o \in Threads |->
                                               IF killState[o] \in {"none", "grace"}
                                               THEN (IF Selected(o) THEN "grace" ELSE "none")
                                               ELSE killState[o]]
                                selfOver(o) == phase[o] = "running" /\ SessBytes(o) > HardLimit
                                nextAbort == [o \in Threads |->
                                                IF killState[o] \in {"none", "grace"}
                                                THEN Selected(o) /\ (abortReq[o] \/ selfOver(o))
                                                ELSE abortReq[o]]
                                newly(o) == nextKill[o] = "grace" /\ killState[o] = "none"
                                spared == \E o \in Threads : Candidate(o) /\ o \notin Ineligible /\ shielded(o) /\ ~Selected(o)
                            IN /\ (nextKill # killState \/ nextAbort # abortReq \/ spared)
                               /\ killState' = nextKill
                               /\ abortReq' = nextAbort
                               /\ pendingAborts' = SumThreads([o \in Threads |-> IF nextAbort[o] THEN 1 ELSE 0])
                               /\ abortedOnce' = (abortedOnce \/ \E o \in Threads : nextAbort[o] /\ ~abortReq[o])
                               /\ badAbortWithFreeable' = (badAbortWithFreeable \/ (gUntunable + gTunable <= HardLimit))
                               /\ badKillIneligible' = (badKillIneligible \/ \E o \in Ineligible : newly(o))
                               /\ badInterruptSmaller' = (badInterruptSmaller
                                                          \/ \E o \in Threads : newly(o) /\ o \notin Ineligible /\ shielded(o))
                               /\ cursorBypassedOnce' = (cursorBypassedOnce
                                                         \/ \E o, c \in Threads : newly(o) /\ phase[o] = "running"
                                                              /\ phase[c] = "cursor_open" /\ untunable[c] >= untunable[o])
                               /\ multiVictimSelectedOnce' = (multiVictimSelectedOnce
                                                              \/ \E o, c \in Threads : o # c /\ nextKill[o] = "grace" /\ nextKill[c] = "grace")
                               /\ ineligibleShieldedOnce' = (ineligibleShieldedOnce \/ spared)
                               /\ UNCHANGED <<phase, policy, untunable, tunable, grant, countedInAuto, freeable, reclaimReq,
                                              accParked,
                                              gUntunable, gTunable, gFreeable, gGranted, gActiveAuto, gBound,
                                              badAbortAfterRelief, shrankOnce, reclaimedOnce, policyToggledOnce,
                                              badAbortUnbound, badStallOnUnbound, badAbortBystander,
                                              badFallbackSmall, badKillAfterRelief, sessionKilledOnce, unmarkCancelledOnce,
                                              detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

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
        /\ killState' = [killState EXCEPT ![t] = "none"]
        /\ accParked' = [accParked EXCEPT ![t] = ~underPressure]
        /\ pendingAborts' = IF abortReq[t] THEN pendingAborts - 1 ELSE pendingAborts
        /\ gUntunable' = newGU
        /\ gTunable' = newGT
        /\ gFreeable' = newGF
        /\ gGranted' = newG
        /\ gActiveAuto' = newAct
        /\ gBound' = ComputeBound(newGU, nRem)
        /\ UNCHANGED <<policy, badAbortWithFreeable, badAbortAfterRelief, shrankOnce, abortedOnce, reclaimedOnce, policyToggledOnce,
                       badAbortUnbound, badStallOnUnbound, cursorBypassedOnce,
                       badAbortBystander, badKillIneligible, badFallbackSmall, badInterruptSmaller, badKillAfterRelief,
                       sessionKilledOnce, ineligibleShieldedOnce, multiVictimSelectedOnce, unmarkCancelledOnce,
                       detached, staleTran, badKillWrongTran, badInlineKillDeadlock, detachedKillSafeOnce, limitEnabled, pressureMode, badStaleDisableState, badTranClobbered, disableLimitSafeOnce, reattachSafeOnce>>

Next ==
  \/ \E t \in Threads :
       \/ StartQuery(t)
       \/ HoldSessionMem(t)
       \/ AdmitGrowth(t)
       \/ AddGrowth(t)
       \/ DetachSession(t)
       \/ ReattachSession(t)
       \/ DropSessionHold(t)
       \/ ParkCursor(t)
       \/ CloseCursor(t)
       \/ DropParked(t)
       \/ AllocUntunable(t)
       \/ FreeUntunable(t)
       \/ AcquireWorkarea(t)
       \/ GrowTunable(t)
       \/ PullShrink(t)
       \/ ThreadDrainFreeable(t)
       \/ ConfirmAbort(t)
       \/ MonitorPromoteInterrupt(t)
       \/ MonitorEscalateKill(t)
       \/ DaemonExecuteKill(t)
       \/ CompleteSessionKill(t)
       \/ FinishQuery(t)
  \/ TogglePolicy
  \/ DisableLimit
  \/ ReenableLimit
  \/ MonitorRequestReclaim
  \/ MonitorCancelAbort
  \/ MonitorAbortLargest

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ phase \in [Threads -> {"idle", "running", "cursor_open", "sess_hold", "sess_grow"}]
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
  /\ killState \in [Threads -> {"none", "grace", "queued", "queued_detached", "force_destroy"}]
  /\ accParked \in [Threads -> BOOLEAN]
  /\ pendingAborts \in 0..Cardinality(Threads)
  /\ gUntunable \in 0..(Cardinality(Threads) * MaxUntunable)
  /\ gTunable \in 0..(Cardinality(Threads) * OpMax * 2)
  /\ gFreeable \in 0..(Cardinality(Threads) * (RetainCap + MaxUntunable + OpMax))
  /\ gGranted \in 0..(Cardinality(Threads) * OpMax)
  /\ gActiveAuto \in 0..Cardinality(Threads)
  /\ gBound \in Floor..OpMax
  /\ badAbortWithFreeable \in BOOLEAN
  /\ badAbortAfterRelief \in BOOLEAN
  /\ shrankOnce \in BOOLEAN
  /\ abortedOnce \in BOOLEAN
  /\ reclaimedOnce \in BOOLEAN
  /\ policyToggledOnce \in BOOLEAN
  /\ badAbortUnbound \in BOOLEAN
  /\ badStallOnUnbound \in BOOLEAN
  /\ cursorBypassedOnce \in BOOLEAN
  /\ badAbortBystander \in BOOLEAN
  /\ badKillIneligible \in BOOLEAN
  /\ badFallbackSmall \in BOOLEAN
  /\ badInterruptSmaller \in BOOLEAN
  /\ badKillAfterRelief \in BOOLEAN
  /\ sessionKilledOnce \in BOOLEAN
  /\ ineligibleShieldedOnce \in BOOLEAN
  /\ multiVictimSelectedOnce \in BOOLEAN
  /\ unmarkCancelledOnce \in BOOLEAN
  /\ detached \in [Threads -> BOOLEAN]
  /\ staleTran \in [Threads -> BOOLEAN]
  /\ badKillWrongTran \in BOOLEAN
  /\ badInlineKillDeadlock \in BOOLEAN
  /\ detachedKillSafeOnce \in BOOLEAN
  /\ limitEnabled \in BOOLEAN
  /\ pressureMode \in BOOLEAN
  /\ badStaleDisableState \in BOOLEAN
  /\ badTranClobbered \in BOOLEAN
  /\ disableLimitSafeOnce \in BOOLEAN
  /\ reattachSafeOnce \in BOOLEAN

C1_AccountingExact ==
  /\ gUntunable = SumThreads(untunable)
  /\ gTunable = SumThreads(tunable)
  /\ gFreeable = SumThreads(freeable)
  /\ gGranted = SumThreads([t \in Threads |-> IF countedInAuto[t] THEN grant[t] ELSE 0])
  /\ gActiveAuto = NumActive
  /\ ReportedTotal = gUntunable + gTunable + gFreeable

\* A grant of the manual policy may outlive a switch back to auto, so its larger cap holds from the first switch on.
C2_GrantBounded ==
  /\ policy = "manual" => policyToggledOnce
  /\ \A t \in Threads : tunable[t] <= grant[t]
  /\ LET cap == IF policyToggledOnce THEN Max2(SoftTarget, ManualTarget) ELSE SoftTarget
     IN gGranted <= IF NumActive = 0
                    THEN 0
                    ELSE Max2(cap + (NumActive - 1) * Floor, NumActive * Floor)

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

C4_ReclaimBeforeAbort == ~badAbortWithFreeable /\ ~badAbortAfterRelief /\ ~badKillAfterRelief

C5_PendingAbortsAndParked ==
  /\ pendingAborts = SumThreads([t \in Threads |-> IF abortReq[t] THEN 1 ELSE 0])
  /\ \A t \in Threads : accParked[t] => (phase[t] = "idle" /\ untunable[t] = 0 /\ tunable[t] = 0 /\ ~abortReq[t])

C6_AbortOnlyBound == ~badAbortUnbound /\ ~badStallOnUnbound

C7_BoundFresh == gBound = ComputeBound(gUntunable, NumActive)

C8_OptionCSessionLimit ==
  /\ ~badAbortBystander
  /\ ~badKillIneligible
  /\ ~badFallbackSmall
  /\ ~badInterruptSmaller
  /\ \A t \in Threads : (phase[t] = "idle" => killState[t] = "none")
  /\ \A t \in Threads : (phase[t] \in {"sess_hold", "sess_grow"} => untunable[t] > 0 /\ tunable[t] = 0 /\ grant[t] = 0 /\ ~countedInAuto[t] /\ ~accParked[t] /\ ~abortReq[t])
  /\ \A t \in Threads : (t \in Ineligible => killState[t] = "none" /\ ~abortReq[t])

C9_DeferredKillSafe ==
  /\ ~badKillWrongTran
  /\ ~badInlineKillDeadlock
  /\ ~badStaleDisableState
  /\ ~badTranClobbered
  /\ (~limitEnabled => (~pressureMode /\ \A t \in Threads : killState[t] \notin {"grace"} \union KillQueued /\ ~abortReq[t]))
  /\ \A t \in Threads : (phase[t] = "idle" => ~detached[t] /\ ~staleTran[t])
  /\ \A t \in Threads : (detached[t] => phase[t] = "sess_hold")
  /\ \A t \in Threads : (staleTran[t] => (detached[t] /\ Mutant = "stale_tran_kill"))

\* A session no connection holds is reclaimed before any connected one, and nobody waits for it.
C10_DetachedFirst ==
  LET detachedBytes == SumThreads([o \in Threads |-> IF Candidate(o) /\ o \notin Ineligible /\ detached[o] THEN SessBytes(o) ELSE 0])
      reclaiming == SumThreads([o \in Threads |-> IF Candidate(o) /\ (Selected(o) \/ o \in Ineligible) THEN FullCredit(o) ELSE 0])
      \* @type: (Str) => Bool;
      selectedBySize(t) ==
        SumThreads([o \in Threads |-> IF Candidate(o) /\ o # t /\ BySize(o, t) THEN ExpectedReclaim(o) ELSE 0]) <= RemExcess
  IN /\ \A t \in Threads : killState[t] # "cut_reattached"
     /\ \A t \in Threads : (Selected(t) /\ ~detached[t]) => (detachedBytes <= RemExcess /\ selectedBySize(t))
     /\ RemExcess > 0 => \A t \in Threads : (Candidate(t) /\ t \notin Ineligible /\ ~Selected(t)) => reclaiming > RemExcess

\* A session marked for reclaim is not let to grow, and one that is growing has room for the value it was let in with.
C11_MarkedDoesNotGrow ==
  \A t \in Threads :
    /\ phase[t] # "sess_grow_marked"
    /\ phase[t] = "sess_grow" => untunable[t] < MaxUntunable /\ ~detached[t]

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
  /\ C7_BoundFresh
  /\ C8_OptionCSessionLimit
  /\ C9_DeferredKillSafe
  /\ C10_DetachedFirst
  /\ C11_MarkedDoesNotGrow
  /\ CursorWellFormed

NotShrank == ~shrankOnce
NotReclaimed == ~reclaimedOnce
NotAborted == ~abortedOnce
NotPolicyToggled == ~policyToggledOnce
\* Violated = a manual acquire got less than its configured size. With the constants of its cfg only two manual grants, one
\* of them cut, add up to ManualTarget.
NotManualShrunk == ~(gGranted = ManualTarget /\ \E t \in Threads : countedInAuto[t] /\ grant[t] < OpMax)
NotCursorBypassed == ~cursorBypassedOnce
NotSessionKilled == ~sessionKilledOnce
NotIneligibleShielded == ~ineligibleShieldedOnce
NotMultiVictim == ~multiVictimSelectedOnce
NotUnmarkCancelled == ~unmarkCancelledOnce
NotDetachedKillSafe == ~detachedKillSafeOnce
NotDisableLimitClean == ~disableLimitSafeOnce
NotReattachSafe == ~reattachSafeOnce
NotConnectedSpared ==
  ~(\E d, c \in Threads : killState[d] = "grace" /\ detached[d] /\ Candidate(c) /\ killState[c] = "none" /\ ~detached[c] /\ phase[c] = "sess_hold")
NotBothMarked == ~(\E d, c \in Threads : killState[d] = "grace" /\ detached[d] /\ killState[c] = "grace" /\ ~detached[c])
NotMarkedAfterAdmission == ~(\E t \in Threads : phase[t] = "sess_grow" /\ killState[t] = "grace")
NotReattachedWhileQueued == ~(\E t \in Threads : killState[t] = "queued_detached" /\ ~detached[t])

ThreadSym == Permutations(Threads)

CInit ==
  /\ Threads = {"t1", "t2"}
  /\ Ineligible \in SUBSET Threads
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
