-------------------------- MODULE ParallelHashProbe --------------------------
(* CBRD-28345: Parallel px_scan execution of a 2-stage scan_ptr HashProbe chain
   (Scan0 -> HJ1 -> HJ2 -> ResultHandler) with Hybrid Hash Join spill and
   synchronized stage-by-stage Phase 2 drain.

   Protocol:
     Phase 1 (Scan0):
       All W workers concurrently claim driving rows/pages (WorkerPhase1Claim)
       and then probe shared read-only HT1[0] and HT2[0] (WorkerPhase1Probe),
       emitting p1=0 & p2=0 rows into worker-local result_handler and appending
       spilled rows into worker-private wSpill1[w] / wSpill2[w] (zero lock
       contention). A worker that sees Scan0 exhausted finishes Phase 1
       (WorkerPhase1Finish) WITHOUT freeing HT1[0] while peers still probe.
     Merge1 (barrier after Phase 1 workers join):
       Leader merges wSpill1[*], frees HT1[0], loads ONE shared read-only HT1[1]
       (NEVER W copies!), and spawns workers over mergedSpill1.
     Stage1P2:
       Workers probe shared HT1[1] -> shared HT2[0], emitting p2=0 rows and
       appending p2=1 rows into worker-private wSpill2[w].
     Merge2 (barrier after Stage1P2 workers join):
       Leader frees HT1 completely (ht1Part = -1, ht1Copies = 0), merges ALL
       wSpill2[*] (accumulated from BOTH Phase 1 AND Stage1P2!), frees HT2[0],
       loads ONE shared read-only HT2[1], and spawns workers over mergedSpill2.
     Stage2P2:
       Workers probe shared HT2[1] and emit into result_handler.
     Teardown:
       Leader frees remaining HTs and spill lists cleanly on normal exit,
       LIMIT 1 (INST_NUM_SATISFIED), or worker error/cancel interrupt.

   Mutants:
     "none"                        correct protocol
     "worker_frees_ht0"            fast worker frees HT1[0] on its own Phase 1 EOF while peer probes -> UAF
     "drop_stage1_to_stage2_spill" Stage1P2 drops p2=1 rows instead of spilling -> lost rows
     "per_worker_ht_copy"          each worker loads its own HT1[1] copy -> memory explosion
     "forget_upstream_val"         wSpill2 omits upstream V0 state -> corrupted projection
     "skip_worker_error"           worker fails without setting shared interrupt -> silent loss *)

EXTENDS Integers, FiniteSets

CONSTANTS Workers, NR, Mutant

\* apalache-type: Workers Set(Int)
\* apalache-type: NR Int
\* apalache-type: Mutant Str
\* apalache-type: phase Str
\* apalache-type: wState Int -> Str
\* apalache-type: wCurRow Int -> Int
\* apalache-type: rowP1 Int -> Int
\* apalache-type: rowP2 Int -> Int
\* apalache-type: hasLimit1 Bool
\* apalache-type: ht1Part Int
\* apalache-type: ht2Part Int
\* apalache-type: ht1Copies Int
\* apalache-type: ht2Copies Int
\* apalache-type: nextScan0 Int
\* apalache-type: wSpill1 Int -> Set(Int)
\* apalache-type: wSpill2 Int -> Set(Int)
\* apalache-type: mergedSpill1 Set(Int)
\* apalache-type: mergedSpill2 Set(Int)
\* apalache-type: emitted Set(Int)
\* apalache-type: interrupt Str
\* apalache-type: uafViolation Bool
\* apalache-type: dupEmit Bool
\* apalache-type: spill2Corrupted Bool
\* apalache-type: wTwoStageSpill Bool

VARIABLES phase, wState, wCurRow, rowP1, rowP2, hasLimit1,
          ht1Part, ht2Part, ht1Copies, ht2Copies,
          nextScan0, wSpill1, wSpill2, mergedSpill1, mergedSpill2,
          emitted, interrupt, uafViolation, dupEmit, spill2Corrupted,
          wTwoStageSpill

vars == <<phase, wState, wCurRow, rowP1, rowP2, hasLimit1,
          ht1Part, ht2Part, ht1Copies, ht2Copies,
          nextScan0, wSpill1, wSpill2, mergedSpill1, mergedSpill2,
          emitted, interrupt, uafViolation, dupEmit, spill2Corrupted,
          wTwoStageSpill>>

RowIds == 1..NR
EmptySpill == [w \in Workers |-> {}]
ZeroCurRow == [w \in Workers |-> 0]
AllWorkersDone == \A w \in Workers : wState[w] = "Done"
AllSpill1 == UNION { wSpill1[w] : w \in Workers }
AllSpill2 == UNION { wSpill2[w] : w \in Workers }
InFlightRows == { wCurRow[w] : w \in Workers } \ {0}

Init ==
  /\ phase = "InitPhase"
  /\ wState = [w \in Workers |-> "Idle"]
  /\ wCurRow = ZeroCurRow
  /\ rowP1 = [r \in RowIds |-> 0]
  /\ rowP2 = [r \in RowIds |-> 0]
  /\ hasLimit1 = FALSE
  /\ ht1Part = -1
  /\ ht2Part = -1
  /\ ht1Copies = 0
  /\ ht2Copies = 0
  /\ nextScan0 = 1
  /\ wSpill1 = EmptySpill
  /\ wSpill2 = EmptySpill
  /\ mergedSpill1 = {}
  /\ mergedSpill2 = {}
  /\ emitted = {}
  /\ interrupt = "NONE"
  /\ uafViolation = FALSE
  /\ dupEmit = FALSE
  /\ spill2Corrupted = FALSE
  /\ wTwoStageSpill = FALSE

StartRun ==
  /\ phase = "InitPhase"
  /\ \E p1 \in [RowIds -> {0, 1}], p2 \in [RowIds -> {0, 1}], lim \in {FALSE, TRUE} :
       /\ rowP1' = p1
       /\ rowP2' = p2
       /\ hasLimit1' = lim
       /\ ht1Part' = 0
       /\ ht2Part' = 0
       /\ ht1Copies' = 1
       /\ ht2Copies' = 1
       /\ wState' = [w \in Workers |-> "Running"]
       /\ wCurRow' = ZeroCurRow
       /\ nextScan0' = 1
       /\ phase' = "Phase1"
  /\ UNCHANGED <<wSpill1, wSpill2, mergedSpill1, mergedSpill2, emitted, interrupt,
                 uafViolation, dupEmit, spill2Corrupted, wTwoStageSpill>>

\* Step 1a: Worker claims one driving row/page from Scan0 before probing shared HT1[0].
WorkerPhase1Claim(w) ==
  /\ phase = "Phase1"
  /\ wState[w] = "Running"
  /\ wCurRow[w] = 0
  /\ interrupt = "NONE"
  /\ nextScan0 <= NR
  /\ wCurRow' = [wCurRow EXCEPT ![w] = nextScan0]
  /\ nextScan0' = nextScan0 + 1
  /\ UNCHANGED <<phase, wState, rowP1, rowP2, hasLimit1, ht1Part, ht2Part, ht1Copies, ht2Copies,
                 wSpill1, wSpill2, mergedSpill1, mergedSpill2, emitted, interrupt,
                 uafViolation, dupEmit, spill2Corrupted, wTwoStageSpill>>

\* Step 1b: Worker probes shared HT1[0] -> HT2[0] for its claimed row.
WorkerPhase1Probe(w) ==
  /\ phase = "Phase1"
  /\ wState[w] = "Running"
  /\ wCurRow[w] # 0
  /\ LET r == wCurRow[w]
         p1 == rowP1[r]
         p2 == rowP2[r]
         uaf1 == (ht1Part # 0)
         uaf2 == (p1 = 0 /\ ht2Part # 0)
     IN
       /\ wCurRow' = [wCurRow EXCEPT ![w] = 0]
       /\ IF interrupt # "NONE" THEN
            UNCHANGED <<wSpill1, wSpill2, emitted, dupEmit, interrupt, uafViolation, spill2Corrupted>>
          ELSE
            /\ uafViolation' = (uafViolation \/ uaf1 \/ uaf2)
            /\ IF p1 = 1 THEN
                 /\ wSpill1' = [wSpill1 EXCEPT ![w] = @ \cup {r}]
                 /\ UNCHANGED <<wSpill2, emitted, dupEmit, interrupt, spill2Corrupted>>
               ELSE IF p2 = 1 THEN
                 /\ wSpill2' = [wSpill2 EXCEPT ![w] = @ \cup {r}]
                 /\ spill2Corrupted' = (spill2Corrupted \/ (Mutant = "forget_upstream_val"))
                 /\ UNCHANGED <<wSpill1, emitted, dupEmit, interrupt>>
               ELSE IF hasLimit1 /\ emitted # {} THEN
                 \* The quota is full: this row draws a number beyond it, is not emitted, and raises the limit.
                 /\ interrupt' = "LIMIT"
                 /\ UNCHANGED <<wSpill1, wSpill2, emitted, dupEmit, spill2Corrupted>>
               ELSE
                 /\ dupEmit' = (dupEmit \/ (r \in emitted))
                 /\ emitted' = emitted \cup {r}
                 /\ UNCHANGED <<wSpill1, wSpill2, interrupt, spill2Corrupted>>
  /\ UNCHANGED <<phase, wState, rowP1, rowP2, hasLimit1, ht1Part, ht2Part, ht1Copies, ht2Copies,
                 nextScan0, mergedSpill1, mergedSpill2, wTwoStageSpill>>

\* Worker finishes Phase 1 when it holds no claimed row and Scan0 is exhausted (or interrupt raised).
\* Mutant "worker_frees_ht0" frees HT1[0] immediately while another worker may still hold wCurRow # 0!
WorkerPhase1Finish(w) ==
  /\ phase = "Phase1"
  /\ wState[w] = "Running"
  /\ wCurRow[w] = 0
  /\ (nextScan0 > NR \/ interrupt # "NONE")
  /\ wState' = [wState EXCEPT ![w] = "Done"]
  /\ IF Mutant = "worker_frees_ht0" THEN
       \* dead-ok: mutant-only: `WorkerPhase1Finish` `Mutant = "worker_frees_ht0"` premature free branch
       /\ ht1Part' = -1
       /\ ht1Copies' = 0
     ELSE
       UNCHANGED <<ht1Part, ht1Copies>>
  /\ UNCHANGED <<phase, wCurRow, rowP1, rowP2, hasLimit1, ht2Part, ht2Copies,
                 nextScan0, wSpill1, wSpill2, mergedSpill1, mergedSpill2,
                 emitted, interrupt, uafViolation, dupEmit, spill2Corrupted, wTwoStageSpill>>

\* Worker raises a runtime error or sees user cancel during any parallel probe phase.
WorkerError(w) ==
  /\ phase \in {"Phase1", "Stage1P2", "Stage2P2"}
  /\ wState[w] = "Running"
  /\ interrupt = "NONE"
  /\ wState' = [wState EXCEPT ![w] = "Done"]
  /\ wCurRow' = [wCurRow EXCEPT ![w] = 0]
  /\ IF Mutant = "skip_worker_error" THEN
       \* Mutant: worker aborts silently without propagating error interrupt (dropping in-flight or next row)
       \* dead-ok: mutant-only: `WorkerError` `Mutant = "skip_worker_error"` silent-abort branch
       /\ nextScan0' = IF phase = "Phase1" /\ wCurRow[w] = 0 /\ nextScan0 <= NR THEN nextScan0 + 1 ELSE nextScan0
       /\ UNCHANGED <<interrupt>>
     ELSE
       /\ interrupt' = "ERROR"
       /\ UNCHANGED <<nextScan0>>
  /\ UNCHANGED <<phase, rowP1, rowP2, hasLimit1, ht1Part, ht2Part, ht1Copies, ht2Copies,
                 wSpill1, wSpill2, mergedSpill1, mergedSpill2,
                 emitted, uafViolation, dupEmit, spill2Corrupted, wTwoStageSpill>>

\* Leader joins all Phase 1 workers, merges wSpill1[*], and transitions to Stage1P2 or Merge2/Teardown.
\* A limit raised in Phase 1 belongs to the driving scan: the leader goes on to the Phase 2 stages, which
\* start with an interrupt of their own and the quota already drawn, so their first row raises it again.
LeaderMerge1 ==
  /\ phase = "Phase1"
  /\ AllWorkersDone
  /\ IF interrupt = "ERROR" THEN
       /\ phase' = "Teardown"
       /\ UNCHANGED <<wState, ht1Part, ht1Copies, wSpill1, mergedSpill1, interrupt>>
     ELSE
       LET m1 == AllSpill1
       IN
         /\ wSpill1' = EmptySpill
         /\ IF m1 = {} THEN
              \* Nothing spilled at stage 1: free HT1 immediately and check stage 2 spill
              /\ ht1Part' = -1
              /\ ht1Copies' = 0
              /\ mergedSpill1' = {}
              /\ phase' = "Merge2"
              /\ UNCHANGED <<wState>>
            ELSE
              \* Free HT1[0], load ONE shared read-only HT1[1], launch workers for Stage1P2
              /\ ht1Part' = 1
              /\ ht1Copies' = IF Mutant = "per_worker_ht_copy" THEN Cardinality(Workers) ELSE 1
              /\ mergedSpill1' = m1
              /\ wState' = [w \in Workers |-> "Running"]
              /\ phase' = "Stage1P2"
         /\ interrupt' = "NONE"
  /\ UNCHANGED <<wCurRow, rowP1, rowP2, hasLimit1, ht2Part, ht2Copies, nextScan0,
                 wSpill2, mergedSpill2, emitted, uafViolation, dupEmit, spill2Corrupted, wTwoStageSpill>>

\* Worker claims one spilled row from mergedSpill1, probes shared HT1[1] -> shared HT2[0].
WorkerStage1P2Row(w) ==
  /\ phase = "Stage1P2"
  /\ wState[w] = "Running"
  /\ interrupt = "NONE"
  /\ mergedSpill1 # {}
  /\ \E r \in mergedSpill1 :
       LET p2 == rowP2[r]
           uaf == (ht1Part # 1 \/ ht2Part # 0)
       IN
         /\ mergedSpill1' = mergedSpill1 \ {r}
         /\ uafViolation' = (uafViolation \/ uaf)
         /\ IF p2 = 1 THEN
              /\ IF Mutant = "drop_stage1_to_stage2_spill" THEN
                   \* dead-ok: mutant-only: `WorkerStage1P2Row` `Mutant = "drop_stage1_to_stage2_spill"` drop branch
                   UNCHANGED <<wSpill2, spill2Corrupted>>
                 ELSE
                   /\ wSpill2' = [wSpill2 EXCEPT ![w] = @ \cup {r}]
                   /\ spill2Corrupted' = (spill2Corrupted \/ (Mutant = "forget_upstream_val"))
              /\ UNCHANGED <<emitted, dupEmit, interrupt>>
            ELSE IF hasLimit1 /\ emitted # {} THEN
              /\ interrupt' = "LIMIT"
              /\ UNCHANGED <<wSpill2, emitted, dupEmit, spill2Corrupted>>
            ELSE
              /\ dupEmit' = (dupEmit \/ (r \in emitted))
              /\ emitted' = emitted \cup {r}
              /\ UNCHANGED <<wSpill2, interrupt, spill2Corrupted>>
  /\ UNCHANGED <<phase, wState, wCurRow, rowP1, rowP2, hasLimit1, ht1Part, ht2Part, ht1Copies, ht2Copies,
                 nextScan0, wSpill1, mergedSpill2, wTwoStageSpill>>

WorkerStage1P2Finish(w) ==
  /\ phase = "Stage1P2"
  /\ wState[w] = "Running"
  /\ (mergedSpill1 = {} \/ interrupt # "NONE")
  /\ wState' = [wState EXCEPT ![w] = "Done"]
  /\ UNCHANGED <<phase, wCurRow, rowP1, rowP2, hasLimit1, ht1Part, ht2Part, ht1Copies, ht2Copies,
                 nextScan0, wSpill1, wSpill2, mergedSpill1, mergedSpill2,
                 emitted, interrupt, uafViolation, dupEmit, spill2Corrupted, wTwoStageSpill>>

\* Leader joins Stage1P2 (or comes from Merge1), frees HT1 completely, merges ALL wSpill2[*],
\* and either starts Stage2P2 with ONE shared HT2[1] or goes to Teardown.
LeaderMerge2 ==
  /\ (phase = "Stage1P2" /\ AllWorkersDone) \/ (phase = "Merge2")
  /\ ht1Part' = -1
  /\ ht1Copies' = 0
  /\ IF interrupt # "NONE" THEN
       /\ phase' = "Teardown"
       /\ UNCHANGED <<wState, ht2Part, ht2Copies, wSpill2, mergedSpill2>>
     ELSE
       LET m2 == AllSpill2
       IN
         /\ wSpill2' = EmptySpill
         /\ IF m2 = {} THEN
              /\ mergedSpill2' = {}
              /\ phase' = "Teardown"
              /\ UNCHANGED <<wState, ht2Part, ht2Copies>>
            ELSE
              /\ ht2Part' = 1
              /\ ht2Copies' = IF Mutant = "per_worker_ht_copy" THEN Cardinality(Workers) ELSE 1
              /\ mergedSpill2' = m2
              /\ wState' = [w \in Workers |-> "Running"]
              /\ phase' = "Stage2P2"
  /\ UNCHANGED <<wCurRow, rowP1, rowP2, hasLimit1, nextScan0, wSpill1, mergedSpill1,
                 emitted, interrupt, uafViolation, dupEmit, spill2Corrupted, wTwoStageSpill>>

\* Worker claims one spilled row from mergedSpill2 and probes shared HT2[1].
WorkerStage2P2Row(w) ==
  /\ phase = "Stage2P2"
  /\ wState[w] = "Running"
  /\ interrupt = "NONE"
  /\ mergedSpill2 # {}
  /\ \E r \in mergedSpill2 :
       LET uaf == (ht2Part # 1)
       IN
         /\ mergedSpill2' = mergedSpill2 \ {r}
         /\ uafViolation' = (uafViolation \/ uaf)
         /\ IF hasLimit1 /\ emitted # {} THEN
              /\ interrupt' = "LIMIT"
              /\ UNCHANGED <<emitted, dupEmit, wTwoStageSpill>>
            ELSE
              /\ dupEmit' = (dupEmit \/ (r \in emitted))
              /\ emitted' = emitted \cup {r}
              /\ wTwoStageSpill' = (wTwoStageSpill \/ (rowP1[r] = 1 /\ rowP2[r] = 1))
              /\ UNCHANGED <<interrupt>>
  /\ UNCHANGED <<phase, wState, wCurRow, rowP1, rowP2, hasLimit1, ht1Part, ht2Part, ht1Copies, ht2Copies,
                 nextScan0, wSpill1, wSpill2, mergedSpill1, spill2Corrupted>>

WorkerStage2P2Finish(w) ==
  /\ phase = "Stage2P2"
  /\ wState[w] = "Running"
  /\ (mergedSpill2 = {} \/ interrupt # "NONE")
  /\ wState' = [wState EXCEPT ![w] = "Done"]
  /\ UNCHANGED <<phase, wCurRow, rowP1, rowP2, hasLimit1, ht1Part, ht2Part, ht1Copies, ht2Copies,
                 nextScan0, wSpill1, wSpill2, mergedSpill1, mergedSpill2,
                 emitted, interrupt, uafViolation, dupEmit, spill2Corrupted, wTwoStageSpill>>

\* Final cleanup: release all HTs and spill files.
LeaderTeardown ==
  /\ (phase = "Stage2P2" /\ AllWorkersDone) \/ (phase = "Teardown")
  /\ ht1Part' = -1
  /\ ht2Part' = -1
  /\ ht1Copies' = 0
  /\ ht2Copies' = 0
  /\ wCurRow' = ZeroCurRow
  /\ wSpill1' = EmptySpill
  /\ wSpill2' = EmptySpill
  /\ mergedSpill1' = {}
  /\ mergedSpill2' = {}
  /\ phase' = "Done"
  /\ UNCHANGED <<wState, rowP1, rowP2, hasLimit1, nextScan0,
                 emitted, interrupt, uafViolation, dupEmit, spill2Corrupted, wTwoStageSpill>>

DoneStutter ==
  /\ phase = "Done"
  /\ UNCHANGED vars

Next ==
  \/ StartRun
  \/ \E w \in Workers : WorkerPhase1Claim(w)
  \/ \E w \in Workers : WorkerPhase1Probe(w)
  \/ \E w \in Workers : WorkerPhase1Finish(w)
  \/ \E w \in Workers : WorkerError(w)
  \/ LeaderMerge1
  \/ \E w \in Workers : WorkerStage1P2Row(w)
  \/ \E w \in Workers : WorkerStage1P2Finish(w)
  \/ LeaderMerge2
  \/ \E w \in Workers : WorkerStage2P2Row(w)
  \/ \E w \in Workers : WorkerStage2P2Finish(w)
  \/ LeaderTeardown
  \/ DoneStutter

Fairness ==
  /\ WF_vars(StartRun)
  /\ \A w \in Workers : WF_vars(WorkerPhase1Claim(w))
  /\ \A w \in Workers : WF_vars(WorkerPhase1Probe(w))
  /\ \A w \in Workers : WF_vars(WorkerPhase1Finish(w))
  /\ WF_vars(LeaderMerge1)
  /\ \A w \in Workers : WF_vars(WorkerStage1P2Row(w))
  /\ \A w \in Workers : WF_vars(WorkerStage1P2Finish(w))
  /\ WF_vars(LeaderMerge2)
  /\ \A w \in Workers : WF_vars(WorkerStage2P2Row(w))
  /\ \A w \in Workers : WF_vars(WorkerStage2P2Finish(w))
  /\ WF_vars(LeaderTeardown)

Spec == Init /\ [][Next]_vars /\ Fairness

\* ======================== Safety & Liveness Properties ========================

TypeOK ==
  /\ phase \in {"InitPhase", "Phase1", "Merge2", "Stage1P2", "Stage2P2", "Teardown", "Done"}
  /\ wState \in [Workers -> {"Idle", "Running", "Done"}]
  /\ wCurRow \in [Workers -> 0..NR]
  /\ rowP1 \in [RowIds -> {0, 1}]
  /\ rowP2 \in [RowIds -> {0, 1}]
  /\ hasLimit1 \in BOOLEAN
  /\ ht1Part \in {-1, 0, 1}
  /\ ht2Part \in {-1, 0, 1}
  /\ ht1Copies \in 0..Cardinality(Workers)
  /\ ht2Copies \in 0..Cardinality(Workers)
  /\ nextScan0 \in 1..(NR + 1)
  /\ wSpill1 \in [Workers -> SUBSET RowIds]
  /\ wSpill2 \in [Workers -> SUBSET RowIds]
  /\ mergedSpill1 \in SUBSET RowIds
  /\ mergedSpill2 \in SUBSET RowIds
  /\ emitted \in SUBSET RowIds
  /\ interrupt \in {"NONE", "LIMIT", "ERROR"}
  /\ uafViolation \in BOOLEAN
  /\ dupEmit \in BOOLEAN
  /\ spill2Corrupted \in BOOLEAN
  /\ wTwoStageSpill \in BOOLEAN

NoUseAfterFree == ~uafViolation
NoDupOrCorrupt == ~dupEmit /\ ~spill2Corrupted

\* Shared HT memory NEVER multiplies by |Workers|; HT1 is freed before Stage2P2 loads HT2[1].
ParallelMemBounded ==
  /\ ht1Copies <= 1
  /\ ht2Copies <= 1
  /\ (phase = "Stage2P2" => (ht1Part = -1 /\ ht1Copies = 0))

ParallelResultParity ==
  (phase = "Done" /\ interrupt = "NONE" /\ ~hasLimit1) => (emitted = RowIds)

\* LIMIT 1 returns exactly one row, whether or not a second row came to raise the limit.
ParallelLimitExact ==
  /\ (interrupt = "LIMIT") => hasLimit1
  /\ (phase = "Done" /\ hasLimit1 /\ interrupt # "ERROR") => (Cardinality(emitted) = 1)

ParallelNoOrphan ==
  (phase = "Done") =>
    (/\ ht1Part = -1 /\ ht2Part = -1
     /\ ht1Copies = 0 /\ ht2Copies = 0
     /\ wCurRow = ZeroCurRow
     /\ mergedSpill1 = {} /\ mergedSpill2 = {}
     /\ AllSpill1 = {} /\ AllSpill2 = {})

ParallelFinishes == <>(phase = "Done")

\* Witness
NotTwoStageParallelSpill == ~(wTwoStageSpill /\ phase = "Done" /\ interrupt = "NONE")

\* ======================== Inductive Invariant (for Apalache) ========================

\* No row has been dropped at a raised limit yet: the limit needs a row already emitted.
NoRowDropped == ~hasLimit1 \/ emitted = {}

InvParallelSync ==
  /\ (phase # "Phase1") => (wCurRow = ZeroCurRow)
  /\ \A w \in Workers : (wState[w] # "Running" => wCurRow[w] = 0)
  /\ (phase = "InitPhase") =>
       (/\ \A w \in Workers : wState[w] = "Idle"
        /\ ht1Part = -1 /\ ht2Part = -1 /\ ht1Copies = 0 /\ ht2Copies = 0
        /\ nextScan0 = 1 /\ emitted = {} /\ interrupt = "NONE"
        /\ AllSpill1 = {} /\ AllSpill2 = {} /\ mergedSpill1 = {} /\ mergedSpill2 = {})
  /\ (phase = "Phase1") =>
       (/\ ht1Part = 0 /\ ht2Part = 0 /\ ht1Copies = 1 /\ ht2Copies = 1
        /\ \A w \in Workers : wState[w] \in {"Running", "Done"}
        /\ mergedSpill1 = {} /\ mergedSpill2 = {})
  /\ (phase = "Stage1P2") =>
       (/\ ht1Part = 1 /\ ht2Part = 0 /\ ht1Copies = 1 /\ ht2Copies = 1
        /\ \A w \in Workers : wState[w] \in {"Running", "Done"}
        /\ (NoRowDropped => nextScan0 = NR + 1) /\ AllSpill1 = {} /\ mergedSpill2 = {})
  /\ (phase = "Merge2") =>
       (/\ ht1Part = -1 /\ ht2Part = 0 /\ ht1Copies = 0 /\ ht2Copies = 1
        /\ AllWorkersDone /\ (NoRowDropped => nextScan0 = NR + 1) /\ AllSpill1 = {} /\ mergedSpill1 = {} /\ mergedSpill2 = {}
        /\ interrupt = "NONE")
  /\ (phase = "Stage2P2") =>
       (/\ ht1Part = -1 /\ ht2Part = 1 /\ ht1Copies = 0 /\ ht2Copies = 1
        /\ \A w \in Workers : wState[w] \in {"Running", "Done"}
        /\ (NoRowDropped => nextScan0 = NR + 1) /\ AllSpill1 = {} /\ AllSpill2 = {} /\ mergedSpill1 = {})
  /\ (phase = "Teardown") =>
       (/\ AllWorkersDone
        /\ (interrupt = "NONE" => (AllSpill1 = {} /\ AllSpill2 = {} /\ mergedSpill1 = {} /\ mergedSpill2 = {})))
  /\ (interrupt = "LIMIT") => (hasLimit1 /\ Cardinality(emitted) = 1)
  /\ hasLimit1 => (Cardinality(emitted) <= 1)

InvDisjointConservation ==
  LET claimed == { r \in RowIds : r < nextScan0 }
      s1 == AllSpill1 \cup mergedSpill1
      s2 == AllSpill2 \cup mergedSpill2
      inf == InFlightRows
  IN
    /\ (phase # "InitPhase" /\ phase # "Done" /\ phase # "Teardown" /\ interrupt = "NONE" /\ NoRowDropped) =>
         (/\ \A w1, w2 \in Workers : w1 # w2 =>
               (/\ wSpill1[w1] \cap wSpill1[w2] = {}
                /\ wSpill2[w1] \cap wSpill2[w2] = {}
                /\ (wCurRow[w1] = 0 \/ wCurRow[w1] # wCurRow[w2]))
          /\ inf \cap s1 = {}
          /\ inf \cap s2 = {}
          /\ inf \cap emitted = {}
          /\ s1 \cap s2 = {}
          /\ s1 \cap emitted = {}
          /\ s2 \cap emitted = {}
          /\ (inf \cup s1 \cup s2 \cup emitted = claimed)
          /\ \A r \in s1 : rowP1[r] = 1
          /\ \A r \in s2 : rowP2[r] = 1)
    /\ (phase = "Teardown" /\ interrupt = "NONE" /\ NoRowDropped) => (emitted = RowIds)
    /\ (phase = "Done" /\ interrupt = "NONE" /\ NoRowDropped) => (emitted = RowIds)
    /\ (phase = "Phase1" /\ interrupt = "NONE") =>
         (AllWorkersDone => (nextScan0 = NR + 1 /\ inf = {}))
    /\ (phase = "Stage1P2" /\ interrupt = "NONE") =>
         (AllWorkersDone => mergedSpill1 = {})
    /\ (phase = "Stage2P2" /\ interrupt = "NONE") =>
         (AllWorkersDone => mergedSpill2 = {})

ParallelIndInv ==
  /\ TypeOK
  /\ NoUseAfterFree
  /\ NoDupOrCorrupt
  /\ ParallelMemBounded
  /\ ParallelResultParity
  /\ ParallelLimitExact
  /\ ParallelNoOrphan
  /\ InvParallelSync
  /\ InvDisjointConservation

CInit ==
  /\ Workers = {1, 2}
  /\ NR = 2
  /\ Mutant = "none"

=============================================================================
