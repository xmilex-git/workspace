------------------------------ MODULE MvccDisabledScanInd ------------------------------
(* Apalache's inductive check of MvccDisabledScan's IndInv for the design (DecideAt "scanopen", Mutant "none",
   PxOwnWrite TRUE). The rows and pages stay fixed (NR = 3, PerPage = 2: two rows on page 1, one on page 2);
   the budgets MaxOwn and MaxOther and the row versions range over every integer IndInv admits. *)
EXTENDS MvccDisabledScan, Apalache

CInit ==
  /\ NR = 3 /\ PerPage = 2
  /\ MaxOwn \in Nat /\ MaxOther \in Nat
  /\ DecideAt = "scanopen" /\ PxOwnWrite = TRUE /\ Mutant = "none"

IndInit ==
  /\ cls = Gen(1) /\ opener = Gen(1) /\ innermost = Gen(1) /\ waits = Gen(1) /\ pc = Gen(1) /\ mode = Gen(1)
  /\ i = Gen(1) /\ ver = Gen(3) /\ startVer = Gen(3) /\ cp = Gen(1) /\ cver = Gen(3) /\ held = Gen(1)
  /\ own = Gen(3) /\ nOwn = Gen(1) /\ oth = Gen(1) /\ ot = Gen(1) /\ nOther = Gen(1)
  /\ stale = Gen(1) /\ selfWait = Gen(1) /\ lostCache = Gen(1) /\ ownSeen = Gen(1) /\ otherSeen = Gen(1)
  /\ ordCopyRead = Gen(1)
  /\ IndInv
=============================================================================
