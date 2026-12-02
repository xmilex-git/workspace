----------------------- MODULE PxIndexReadAheadTraceInd -----------------------
(* Apalache's inductive check of PxIndexReadAheadTrace's IndInv.
   NW and NP are fixed (2 workers, 2 partitions); MaxSteps and MaxResets range over every natural
   (unbounded passes per partition and unbounded read-ahead calls per worker), and all counters
   range over arbitrary non-negative integers. Checked by Apalache only. *)
EXTENDS PxIndexReadAheadTrace, Apalache

CInit ==
  /\ NW = 2
  /\ NP = 2
  /\ MaxSteps \in Nat
  /\ MaxHint = 2
  /\ MaxResets \in Nat
  /\ PartMode = "accum"
  /\ WorkerLine \in {"omit", "range"}
  /\ Mutant = "none"

IndInit ==
  /\ scanKind = Gen(1)
  /\ onTrace = Gen(1)
  /\ partExecMode = Gen(2)
  /\ curPart = Gen(1)
  /\ resetsLeft = Gen(1)
  /\ lpc = Gen(1)
  /\ wpc = Gen(2)
  /\ wStat = Gen(2)
  /\ wHinted = Gen(2)
  /\ wSteps = Gen(2)
  /\ reported = Gen(2)
  /\ childVal = Gen(2)
  /\ merged = Gen(1)
  /\ outerStat = Gen(1)
  /\ partStat = Gen(2)
  /\ tsAllocated = Gen(1)
  /\ tsAdded = Gen(1)
  /\ tsLast = Gen(1)
  /\ tsHasWorker = Gen(2)
  /\ tsWorker = Gen(2)
  /\ groundTruth = Gen(1)
  /\ partTruth = Gen(2)
  /\ passTruth = Gen(1)
  /\ bitmapHinted = Gen(1)
  /\ anyInitFail = Gen(1)
  /\ anyResetBothHinted = Gen(1)
  /\ passHintedPrior = Gen(1)
  /\ outerShown = Gen(1)
  /\ outerPrinted = Gen(1)
  /\ partShown = Gen(2)
  /\ partPrinted = Gen(2)
  /\ workerRangeShown = Gen(1)
  /\ workerMin = Gen(1)
  /\ workerMax = Gen(1)
  /\ mergeRaced = Gen(1)
  /\ mergeOverflow = Gen(1)
  /\ IndInv
=============================================================================
