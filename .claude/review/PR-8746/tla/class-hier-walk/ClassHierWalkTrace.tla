---------------------------- MODULE ClassHierWalkTrace ----------------------------
EXTENDS ClassHierWalk, ClassHierWalkTraceData, Sequences

CONSTANTS
  TraceLog,
  InitKind,
  InitAccess,
  InitHasMemo,
  InitHasPartsFirst,
  InitHasHeap,
  InitOuterKey,
  InitMatchMat

VARIABLES
  i,
  bootStage,
  pendingAdv,
  antiAck

TraceVars == <<i, bootStage, pendingAdv, antiAck>>
AllSpecVars == <<ConfigVars, currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                 covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted,
                 classDone, replayTodo, execNo, rowIdx, reentry, phase>>
TVars == <<AllSpecVars, TraceVars>>

BitMaskToSet(mask, nc) ==
  {c \in 1..nc : ((mask \div (2 ^ (c - 1))) % 2) = 1}

SemiHasHeap == [c \in 1..2 |-> TRUE]
EmptyEnterHasHeap == [c \in 1..2 |-> c = 2]
SemiOuterKey == [r \in 1..4 |-> IF r = 1 THEN 2 ELSE IF r = 2 THEN 1 ELSE IF r = 3 THEN 3 ELSE 1]
SemiMatchMat == [c \in 1..2 |-> [k \in 1..3 |-> (c = 1 /\ k = 2) \/ (c = 2 /\ k = 1)]]
FollowOuterKey == [r \in 1..3 |-> IF r = 2 THEN 2 ELSE 1]
FollowMatchMat == [c \in 1..2 |-> [k \in 1..2 |-> (c = 1) \/ (c = 2 /\ k = 1)]]
EmptyOuterKey == [r \in 1..3 |-> IF r = 1 THEN 1 ELSE IF r = 2 THEN 3 ELSE 2]
EmptyMatchMat == [c \in 1..2 |-> [k \in 1..3 |-> (c = 1 /\ k \in {1, 2})]]
HoleOuterKey == [r \in 1..3 |-> r]
HoleMatchMat == [c \in 1..2 |-> [k \in 1..3 |-> (c = 1 /\ k = 2) \/ (c = 2 /\ k \in {1, 3})]]

TInit ==
  /\ kind = InitKind
  /\ hasHeap = InitHasHeap
  /\ access = InitAccess
  /\ hasMemo = InitHasMemo
  /\ hasPartsFirst = InitHasPartsFirst
  /\ outerKey = InitOuterKey
  /\ matchMat = InitMatchMat
  /\ firstSpec = IF Mutant = "no_empty_skip" THEN 1 ELSE FirstNonEmpty(InitHasHeap)
  /\ currSpec = 0
  /\ specStatus = [c \in Classes |-> "UNSTARTED"]
  /\ singleFetched = [c \in Classes |-> FALSE]
  /\ spec1Latch = FALSE
  /\ klRem = [c \in Classes |-> 1]
  /\ covClosed = [c \in Classes |-> FALSE]
  /\ btsStarted = [c \in Classes |-> FALSE]
  /\ covAssertFail = FALSE
  /\ btsAssertFail = FALSE
  /\ dupEmit = FALSE
  /\ memoDom = EmptyKeySet
  /\ memoVal = EmptyMemo
  /\ memoDropped = FALSE
  /\ emitted = EmptyEmitSet
  /\ classDone = [c \in Classes |-> FALSE]
  /\ replayTodo = EmptyClassSet
  /\ execNo = 1
  /\ rowIdx = 1
  /\ reentry = FALSE
  /\ phase = "open"
  /\ i = 0
  /\ bootStage = -1
  /\ pendingAdv = FALSE
  /\ antiAck = FALSE

Ev == TraceLog[i + 1]

CheckKLEvent(specIdx, klVal) ==
  IF access # "index_kl" \/ specIdx = 0 THEN TRUE ELSE ((klVal = 0) <=> (klRem'[specIdx] = 0))

CheckKLCurrent(specIdx, klVal) ==
  IF access # "index_kl" \/ specIdx = 0 THEN TRUE ELSE ((klVal = 0) <=> (klRem[specIdx] = 0))

StepOpen ==
  /\ Ev.a = "Open"
  /\ Ev.kind = kind
  /\ Ev.nc = NC
  /\ Ev.memo = (IF hasMemo THEN 1 ELSE 0)
  /\ Ev.hpf = (IF hasPartsFirst THEN 1 ELSE 0)
  /\ Ev.acc = (IF AllowIndex THEN "indx" ELSE "heap")
  /\ [c \in Classes |-> c \in BitMaskToSet(Ev.hmask, NC)] = hasHeap
  /\ \/ /\ phase = "open"
        /\ bootStage = -1
        /\ OpenScan
     \/ /\ phase = "exec_done"
        /\ execNo < NExec
        /\ ReopenExec
  /\ bootStage' = 0
  /\ pendingAdv' = FALSE
  /\ antiAck' = FALSE
  /\ i' = i + 1

StepBoot ==
  /\ ~pendingAdv
  /\ ~antiAck
  /\ \/ /\ bootStage = 0
        /\ Ev.a = "Reset"
        /\ Ev.from = 0
        /\ Ev.to = firstSpec
        /\ Ev.fast = 0
        /\ bootStage' = 1
     \/ /\ bootStage = 1
        /\ Ev.a = "NextBlock"
        /\ Ev.from = firstSpec
        /\ Ev.to = firstSpec
        /\ bootStage' = 2
     \/ /\ bootStage = 2
        /\ Ev.a = "Reset"
        /\ Ev.fast = 1
        /\ Ev.from = firstSpec
        /\ Ev.to = firstSpec
        /\ bootStage' = 3
  /\ UNCHANGED <<AllSpecVars, pendingAdv, antiAck>>
  /\ i' = i + 1

StepReset ==
  /\ bootStage = 3
  /\ ~pendingAdv
  /\ ~antiAck
  /\ Ev.a = "Reset"
  /\ Ev.kind = kind
  /\ Ev.from = currSpec
  /\ LET isFast == (currSpec = firstSpec /\ ~hasPartsFirst /\ specStatus[firstSpec] = "STARTED") IN
     Ev.fast = (IF isFast THEN 1 ELSE 0)
  /\ ResetRow
  /\ Ev.to = currSpec'
  /\ Ev.sf = (IF currSpec' = 0 THEN 0 ELSE IF singleFetched'[currSpec'] THEN 1 ELSE 0)
  /\ CheckKLEvent(currSpec', Ev.kl)
  /\ i' = i + 1
  /\ UNCHANGED <<bootStage, pendingAdv, antiAck>>

StepMatch ==
  /\ bootStage = 3
  /\ ~pendingAdv
  /\ ~antiAck
  /\ Ev.a = "Match"
  /\ Ev.kind = kind
  /\ Ev.spec = currSpec
  /\ LoopStep
  /\ IF kind = "follow" THEN
       currSpec # 0 /\ ~classDone[Ev.spec] /\ classDone'[Ev.spec]
     ELSE
       currSpec # 0 /\ ~singleFetched[Ev.spec] /\ singleFetched'[Ev.spec]
  /\ Ev.sf = (IF singleFetched'[Ev.spec] THEN 1 ELSE 0)
  /\ CheckKLEvent(Ev.spec, Ev.kl)
  /\ i' = i + 1
  /\ UNCHANGED <<bootStage, pendingAdv, antiAck>>

StepSpecEndReentry ==
  /\ bootStage = 3
  /\ ~pendingAdv
  /\ ~antiAck
  /\ Ev.a = "SpecEnd"
  /\ Ev.sf = 1
  /\ kind = "semi"
  /\ phase = "enter"
  /\ reentry
  /\ Ev.spec = currSpec
  /\ singleFetched[Ev.spec]
  /\ ReentryGuardOrAdvance
  /\ i' = i + 1
  /\ UNCHANGED <<bootStage, pendingAdv, antiAck>>

StepSpecEndMiss ==
  /\ bootStage = 3
  /\ ~pendingAdv
  /\ ~antiAck
  /\ Ev.a = "SpecEnd"
  /\ Ev.sf = 0
  /\ Ev.kind = kind
  /\ phase = "loop"
  /\ currSpec = Ev.spec
  /\ ~singleFetched[currSpec]
  /\ CheckKLCurrent(currSpec, Ev.kl)
  /\ pendingAdv' = TRUE
  /\ i' = i + 1
  /\ UNCHANGED <<AllSpecVars, bootStage, antiAck>>

StepNextBlock ==
  /\ bootStage = 3
  /\ pendingAdv
  /\ ~antiAck
  /\ Ev.a = "NextBlock"
  /\ Ev.kind = kind
  /\ Ev.from = currSpec
  /\ LoopStep
  /\ currSpec' = Ev.to
  /\ (Ev.to # Ev.from)
  /\ CheckKLEvent(currSpec', Ev.kl)
  /\ pendingAdv' = FALSE
  /\ i' = i + 1
  /\ UNCHANGED <<bootStage, antiAck>>

StepAntiSurvive ==
  /\ bootStage = 3
  /\ ~pendingAdv
  /\ ~antiAck
  /\ Ev.a = "AntiSurvive"
  /\ kind = "anti"
  /\ phase = "enter"
  /\ reentry
  /\ spec1Latch
  /\ Ev.spec = currSpec
  /\ Ev.spec = 0
  /\ antiAck' = TRUE
  /\ i' = i + 1
  /\ UNCHANGED <<AllSpecVars, bootStage, pendingAdv>>

StepReentryEnd ==
  /\ bootStage = 3
  /\ ~pendingAdv
  /\ antiAck
  /\ Ev.a = "ReentryEnd"
  /\ Ev.kind = kind
  /\ Ev.spec = currSpec
  /\ currSpec = 0
  /\ ReentryGuardOrAdvance
  /\ antiAck' = FALSE
  /\ i' = i + 1
  /\ UNCHANGED <<bootStage, pendingAdv>>

Logged ==
  /\ i < Len(TraceLog)
  /\ \/ StepOpen
     \/ StepBoot
     \/ StepReset
     \/ StepMatch
     \/ StepSpecEndReentry
     \/ StepSpecEndMiss
     \/ StepNextBlock
     \/ StepAntiSurvive
     \/ StepReentryEnd

Hidden ==
  /\ i < Len(TraceLog)
  /\ bootStage = 3
  /\ ~pendingAdv
  /\ ~antiAck
  /\ \/ (phase = "enter" /\ ~reentry /\ ReentryGuardOrAdvance)
     \/ (phase = "enter" /\ reentry /\ kind = "follow" /\ ReentryGuardOrAdvance)
     \/ (phase = "row_done" /\ rowIdx = NR /\ FinishExec)
  /\ UNCHANGED TraceVars

TNext == Logged \/ Hidden

TSpec == TInit /\ [][TNext]_TVars

TraceNotDone == i < Len(TraceLog)

=============================================================================
