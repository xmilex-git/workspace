------------------------------ MODULE ExecLifetimeInd ------------------------------
(* Apalache's inductive check of ExecLifetime's IndInv for the design (Variant "A_top", Mutant "none",
   AnyRoute TRUE, the root on T or D); two executions, two workers, one error. *)
EXTENDS ExecLifetime, Apalache

CInit ==
  /\ Execs = 2 /\ NW = 2 /\ MaxFaults = 1
  /\ Variant = "A_top" /\ AnyRoute = TRUE /\ RootChoices = {"T", "D"} /\ Mutant = "none"

IndInit ==
  /\ rootAt = Gen(1) /\ px = Gen(4) /\ alive = Gen(6) /\ freed = Gen(6) /\ rootOf = Gen(6) /\ isRoot = Gen(6)
  /\ nextId = Gen(1) /\ k = Gen(1) /\ lpc = Gen(1) /\ root = Gen(1) /\ target = Gen(1) /\ ret = Gen(1)
  /\ stopped = Gen(1) /\ skip = Gen(3) /\ statusP = Gen(1) /\ job = Gen(2) /\ wpc = Gen(2) /\ holds = Gen(2)
  /\ faults = Gen(1) /\ uaf = Gen(1) /\ dbl = Gen(1) /\ sawOld = Gen(1) /\ cteRun2 = Gen(1)
  /\ errRunning = Gen(1) /\ skipSeen = Gen(1)
  /\ IndInv
=============================================================================
