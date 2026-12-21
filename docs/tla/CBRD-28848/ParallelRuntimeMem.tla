------------------------ MODULE ParallelRuntimeMem ------------------------
EXTENDS Integers, FiniteSets

\* Models Coordinator + Parallel Workers + Serial Query sharing global runtime memory limits
\* and worker-pool return behavior (Q9 & Q10).

CONSTANTS Workers,
          HardLimit,
          WorkerIdleCap,
          MaxAlloc,
          Mutant

\* apalache-type: Workers Set(Str)
\* apalache-type: HardLimit Int
\* apalache-type: WorkerIdleCap Int
\* apalache-type: MaxAlloc Int
\* apalache-type: Mutant Str

VARIABLES coordPhase,
          coordHeapZero,
          serialPhase,
          wPhase,
          wBound,
          coordMem,
          serialMem,
          wMem,
          wFreeable,
          qParallelTotal,
          gInUse,
          gFreeable,
          coordAbortReq,
          serialAbortReq,
          wAbortSeen,
          propagatedOnce,
          cancelledOnce,
          attachedDuringHeapZero

\* apalache-type: coordPhase Str
\* apalache-type: coordHeapZero Bool
\* apalache-type: serialPhase Str
\* apalache-type: wPhase Str -> Str
\* apalache-type: wBound Str -> Bool
\* apalache-type: coordMem Int
\* apalache-type: serialMem Int
\* apalache-type: wMem Str -> Int
\* apalache-type: wFreeable Str -> Int
\* apalache-type: qParallelTotal Int
\* apalache-type: gInUse Int
\* apalache-type: gFreeable Int
\* apalache-type: coordAbortReq Bool
\* apalache-type: serialAbortReq Bool
\* apalache-type: wAbortSeen Str -> Bool
\* apalache-type: propagatedOnce Bool
\* apalache-type: cancelledOnce Bool
\* apalache-type: attachedDuringHeapZero Bool

vars == <<coordPhase, coordHeapZero, serialPhase, wPhase, wBound, coordMem, serialMem, wMem, wFreeable,
          qParallelTotal, gInUse, gFreeable,
          coordAbortReq, serialAbortReq, wAbortSeen, propagatedOnce, cancelledOnce, attachedDuringHeapZero>>

\* @type: (Str -> Int) => Int;
SumWorkers(f) ==
  (IF "w1" \in Workers THEN f["w1"] ELSE 0)
  + (IF "w2" \in Workers THEN f["w2"] ELSE 0)
  + (IF "w3" \in Workers THEN f["w3"] ELSE 0)

Min2(a, b) == IF a <= b THEN a ELSE b

TotalRuntimeMem == gInUse + gFreeable

Init ==
  /\ coordPhase = "idle"
  /\ coordHeapZero = FALSE
  /\ serialPhase = "idle"
  /\ wPhase = [w \in Workers |-> "pool"]
  /\ wBound = [w \in Workers |-> FALSE]
  /\ coordMem = 0
  /\ serialMem = 0
  /\ wMem = [w \in Workers |-> 0]
  /\ wFreeable = [w \in Workers |-> 0]
  /\ qParallelTotal = 0
  /\ gInUse = 0
  /\ gFreeable = 0
  /\ coordAbortReq = FALSE
  /\ serialAbortReq = FALSE
  /\ wAbortSeen = [w \in Workers |-> FALSE]
  /\ propagatedOnce = FALSE
  /\ cancelledOnce = FALSE
  /\ attachedDuringHeapZero = FALSE

CoordStart ==
  /\ coordPhase = "idle"
  /\ coordPhase' = "running"
  /\ coordHeapZero' = FALSE
  /\ UNCHANGED <<serialPhase, wPhase, wBound, coordMem, serialMem, wMem, wFreeable,
                 qParallelTotal, gInUse, gFreeable,
                 coordAbortReq, serialAbortReq, wAbortSeen, propagatedOnce, cancelledOnce,
                 attachedDuringHeapZero>>

CoordEnterHeapZero ==
  /\ coordPhase = "running"
  /\ ~coordHeapZero
  /\ coordHeapZero' = TRUE
  /\ UNCHANGED <<coordPhase, serialPhase, wPhase, wBound, coordMem, serialMem, wMem, wFreeable,
                 qParallelTotal, gInUse, gFreeable,
                 coordAbortReq, serialAbortReq, wAbortSeen, propagatedOnce, cancelledOnce,
                 attachedDuringHeapZero>>

CoordLeaveHeapZero ==
  /\ coordPhase = "running"
  /\ coordHeapZero
  /\ coordHeapZero' = FALSE
  /\ UNCHANGED <<coordPhase, serialPhase, wPhase, wBound, coordMem, serialMem, wMem, wFreeable,
                 qParallelTotal, gInUse, gFreeable,
                 coordAbortReq, serialAbortReq, wAbortSeen, propagatedOnce, cancelledOnce,
                 attachedDuringHeapZero>>

CoordAlloc ==
  /\ coordPhase = "running"
  /\ ~coordAbortReq
  /\ coordMem < MaxAlloc
  /\ coordMem' = coordMem + 1
  /\ qParallelTotal' = qParallelTotal + 1
  /\ gInUse' = gInUse + 1
  /\ UNCHANGED <<coordPhase, coordHeapZero, serialPhase, wPhase, wBound, serialMem, wMem, wFreeable,
                 gFreeable, coordAbortReq, serialAbortReq, wAbortSeen, propagatedOnce, cancelledOnce,
                 attachedDuringHeapZero>>

WorkerAttach(w) ==
  /\ coordPhase = "running"
  /\ ~coordAbortReq
  /\ wPhase[w] = "pool"
  /\ LET boundNow == IF Mutant = "racy_parent_heap_read" THEN ~coordHeapZero ELSE TRUE
     IN /\ wPhase' = [wPhase EXCEPT ![w] = "busy"]
        /\ wBound' = [wBound EXCEPT ![w] = boundNow]
        /\ attachedDuringHeapZero' = (attachedDuringHeapZero \/ (coordHeapZero /\ boundNow))
  /\ UNCHANGED <<coordPhase, coordHeapZero, serialPhase, coordMem, serialMem, wMem, wFreeable,
                 qParallelTotal, gInUse, gFreeable,
                 coordAbortReq, serialAbortReq, wAbortSeen, propagatedOnce, cancelledOnce>>

WorkerAlloc(w) ==
  /\ wPhase[w] = "busy"
  /\ ~wAbortSeen[w]
  /\ wMem[w] < MaxAlloc
  /\ LET usePool == IF wFreeable[w] > 0 THEN 1 ELSE 0
         addQ == IF Mutant = "omit_worker_from_query" \/ ~wBound[w] THEN 0 ELSE 1
     IN /\ wMem' = [wMem EXCEPT ![w] = wMem[w] + 1]
        /\ wFreeable' = [wFreeable EXCEPT ![w] = wFreeable[w] - usePool]
        /\ qParallelTotal' = qParallelTotal + addQ
        /\ gInUse' = gInUse + 1
        /\ gFreeable' = gFreeable - usePool
        /\ UNCHANGED <<coordPhase, coordHeapZero, serialPhase, wPhase, wBound, coordMem, serialMem,
                       coordAbortReq, serialAbortReq, wAbortSeen, propagatedOnce, cancelledOnce,
                       attachedDuringHeapZero>>

WorkerSeeAbort(w) ==
  /\ wPhase[w] = "busy"
  /\ wBound[w]
  /\ coordAbortReq
  /\ ~wAbortSeen[w]
  /\ wAbortSeen' = [wAbortSeen EXCEPT ![w] = TRUE]
  /\ propagatedOnce' = TRUE
  /\ UNCHANGED <<coordPhase, coordHeapZero, serialPhase, wPhase, wBound, coordMem, serialMem, wMem, wFreeable,
                 qParallelTotal, gInUse, gFreeable,
                 coordAbortReq, serialAbortReq, cancelledOnce, attachedDuringHeapZero>>

WorkerReturnToPool(w) ==
  /\ wPhase[w] = "busy"
  /\ LET freed == wMem[w]
         rawFree == wFreeable[w] + freed
         underPressure == (TotalRuntimeMem > HardLimit) \/ coordAbortReq
         kept == IF Mutant = "leak_worker_pool_mem"
                 THEN rawFree
                 ELSE IF underPressure THEN 0 ELSE Min2(WorkerIdleCap, rawFree)
         subQ == IF Mutant = "omit_worker_from_query" \/ ~wBound[w] THEN 0 ELSE freed
     IN /\ wPhase' = [wPhase EXCEPT ![w] = "pool"]
        /\ wBound' = [wBound EXCEPT ![w] = FALSE]
        /\ wMem' = [wMem EXCEPT ![w] = 0]
        /\ wFreeable' = [wFreeable EXCEPT ![w] = kept]
        /\ wAbortSeen' = [wAbortSeen EXCEPT ![w] = FALSE]
        /\ qParallelTotal' = qParallelTotal - subQ
        /\ gInUse' = gInUse - freed
        /\ gFreeable' = gFreeable - wFreeable[w] + kept
        /\ UNCHANGED <<coordPhase, coordHeapZero, serialPhase, coordMem, serialMem,
                       coordAbortReq, serialAbortReq, propagatedOnce, cancelledOnce,
                       attachedDuringHeapZero>>

CoordFinish ==
  /\ coordPhase = "running"
  /\ IF Mutant = "finish_before_workers" THEN TRUE ELSE \A w \in Workers : wPhase[w] = "pool"
  /\ coordPhase' = "idle"
  /\ coordHeapZero' = FALSE
  /\ coordMem' = 0
  /\ qParallelTotal' = qParallelTotal - coordMem
  /\ gInUse' = gInUse - coordMem
  /\ coordAbortReq' = FALSE
  /\ UNCHANGED <<serialPhase, wPhase, wBound, serialMem, wMem, wFreeable, gFreeable,
                 serialAbortReq, wAbortSeen, propagatedOnce, cancelledOnce, attachedDuringHeapZero>>

SerialStart ==
  /\ serialPhase = "idle"
  /\ serialPhase' = "running"
  /\ UNCHANGED <<coordPhase, coordHeapZero, wPhase, wBound, coordMem, serialMem, wMem, wFreeable,
                 qParallelTotal, gInUse, gFreeable,
                 coordAbortReq, serialAbortReq, wAbortSeen, propagatedOnce, cancelledOnce,
                 attachedDuringHeapZero>>

SerialAlloc ==
  /\ serialPhase = "running"
  /\ ~serialAbortReq
  /\ serialMem < MaxAlloc
  /\ serialMem' = serialMem + 1
  /\ gInUse' = gInUse + 1
  /\ UNCHANGED <<coordPhase, coordHeapZero, serialPhase, wPhase, wBound, coordMem, wMem, wFreeable,
                 qParallelTotal, gFreeable,
                 coordAbortReq, serialAbortReq, wAbortSeen, propagatedOnce, cancelledOnce,
                 attachedDuringHeapZero>>

SerialFinish ==
  /\ serialPhase = "running"
  /\ serialPhase' = "idle"
  /\ serialMem' = 0
  /\ gInUse' = gInUse - serialMem
  /\ serialAbortReq' = FALSE
  /\ UNCHANGED <<coordPhase, coordHeapZero, wPhase, wBound, coordMem, wMem, wFreeable,
                 qParallelTotal, gFreeable, coordAbortReq, wAbortSeen, propagatedOnce, cancelledOnce,
                 attachedDuringHeapZero>>

MonitorDrainWorker(w) ==
  /\ TotalRuntimeMem > HardLimit
  /\ wFreeable[w] > 0
  /\ wFreeable' = [wFreeable EXCEPT ![w] = 0]
  /\ gFreeable' = gFreeable - wFreeable[w]
  /\ UNCHANGED <<coordPhase, coordHeapZero, serialPhase, wPhase, wBound, coordMem, serialMem, wMem,
                 qParallelTotal, gInUse, coordAbortReq, serialAbortReq,
                 wAbortSeen, propagatedOnce, cancelledOnce, attachedDuringHeapZero>>

MonitorSelectVictim ==
  /\ TotalRuntimeMem > HardLimit
  /\ gFreeable = 0
  /\ ~coordAbortReq /\ ~serialAbortReq
  /\ LET pRank == IF coordPhase = "running" THEN qParallelTotal ELSE 0
         sRank == IF serialPhase = "running" THEN serialMem ELSE 0
     IN /\ (pRank > 0 \/ sRank > 0)
        /\ IF pRank >= sRank
           THEN /\ coordAbortReq' = TRUE
                /\ UNCHANGED serialAbortReq
           ELSE /\ serialAbortReq' = TRUE
                /\ UNCHANGED coordAbortReq
  /\ UNCHANGED <<coordPhase, coordHeapZero, serialPhase, wPhase, wBound, coordMem, serialMem, wMem, wFreeable,
                 qParallelTotal, gInUse, gFreeable, wAbortSeen, propagatedOnce, cancelledOnce,
                 attachedDuringHeapZero>>

MonitorCancelAbort ==
  /\ TotalRuntimeMem <= HardLimit
  /\ (coordAbortReq \/ serialAbortReq)
  /\ coordAbortReq' = FALSE
  /\ serialAbortReq' = FALSE
  /\ cancelledOnce' = TRUE
  /\ UNCHANGED <<coordPhase, coordHeapZero, serialPhase, wPhase, wBound, coordMem, serialMem, wMem, wFreeable,
                 qParallelTotal, gInUse, gFreeable, wAbortSeen, propagatedOnce, attachedDuringHeapZero>>

Next ==
  \/ CoordStart
  \/ CoordEnterHeapZero
  \/ CoordLeaveHeapZero
  \/ CoordAlloc
  \/ CoordFinish
  \/ SerialStart
  \/ SerialAlloc
  \/ SerialFinish
  \/ MonitorSelectVictim
  \/ MonitorCancelAbort
  \/ \E w \in Workers :
       \/ WorkerAttach(w)
       \/ WorkerAlloc(w)
       \/ WorkerSeeAbort(w)
       \/ WorkerReturnToPool(w)
       \/ MonitorDrainWorker(w)

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ coordPhase \in {"idle", "running"}
  /\ coordHeapZero \in BOOLEAN
  /\ serialPhase \in {"idle", "running"}
  /\ wPhase \in [Workers -> {"pool", "busy"}]
  /\ wBound \in [Workers -> BOOLEAN]
  /\ coordMem \in 0..MaxAlloc
  /\ serialMem \in 0..MaxAlloc
  /\ wMem \in [Workers -> Int]
  /\ \A w \in Workers : wMem[w] >= 0 /\ wMem[w] <= MaxAlloc
  /\ wFreeable \in [Workers -> Int]
  /\ \A w \in Workers : wFreeable[w] >= 0 /\ wFreeable[w] <= WorkerIdleCap + MaxAlloc
  /\ qParallelTotal \in 0..((Cardinality(Workers) + 1) * MaxAlloc)
  /\ gInUse \in 0..((Cardinality(Workers) + 2) * MaxAlloc)
  /\ gFreeable \in 0..(Cardinality(Workers) * (WorkerIdleCap + MaxAlloc))
  /\ coordAbortReq \in BOOLEAN
  /\ serialAbortReq \in BOOLEAN
  /\ wAbortSeen \in [Workers -> BOOLEAN]
  /\ propagatedOnce \in BOOLEAN
  /\ cancelledOnce \in BOOLEAN
  /\ attachedDuringHeapZero \in BOOLEAN

C5_ParallelAccountingExact ==
  /\ qParallelTotal = coordMem + SumWorkers(wMem)
  /\ gInUse = coordMem + serialMem + SumWorkers(wMem)
  /\ gFreeable = SumWorkers(wFreeable)

C6_NoOrphanWorker ==
  coordPhase = "idle" =>
    /\ coordMem = 0
    /\ qParallelTotal = 0
    /\ \A w \in Workers : wPhase[w] = "pool" /\ wMem[w] = 0

C7_WorkerPoolClean ==
  /\ coordPhase = "idle" => ~coordHeapZero
  /\ \A w \in Workers :
       /\ (wPhase[w] = "pool" =>
             /\ wMem[w] = 0
             /\ wFreeable[w] <= WorkerIdleCap
             /\ ~wAbortSeen[w]
             /\ ~wBound[w])
       /\ (wPhase[w] = "busy" => wBound[w])

SerialIdleClean ==
  /\ serialPhase = "idle" => serialMem = 0
  /\ \A w \in Workers : wFreeable[w] <= WorkerIdleCap

IndInv ==
  /\ TypeOK
  /\ C5_ParallelAccountingExact
  /\ C6_NoOrphanWorker
  /\ C7_WorkerPoolClean
  /\ SerialIdleClean

NotPropagated == ~propagatedOnce
NotCancelled == ~cancelledOnce
NotAttachedDuringHeapZero == ~attachedDuringHeapZero

CInit ==
  /\ Workers = {"w1", "w2"}
  /\ Mutant = "none"
  /\ HardLimit \in 1..6
  /\ WorkerIdleCap \in 0..2
  /\ MaxAlloc \in 1..4

=============================================================================
