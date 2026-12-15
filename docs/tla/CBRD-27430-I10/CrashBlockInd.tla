------------------------------ MODULE CrashBlockInd ------------------------------
(* Apalache's inductive check of CrashBlock's IndInv. IndInit draws every variable with Gen (functions over the
   fixed role sets, integers unbounded) and keeps the states IndInv admits; NEXT is CrashBlock's Next. CInit fixes
   NT = 2, NS = 3, NB = 2 and the defect sets and leaves Th and MaxDeaths over every natural. Checked by Apalache
   only (EXTENDS Apalache). *)
EXTENDS CrashBlock, Apalache

IndInit ==
  /\ up = Gen(1) /\ disp = Gen(1) /\ build = Gen(1) /\ need = Gen(1) /\ wrote = Gen(1) /\ lost = Gen(1)
  /\ deaths = Gen(1) /\ lines = Gen(1) /\ dflBy = Gen(1) /\ lostOwn = Gen(1)
  /\ pc = Gen(2) /\ st = Gen(2) /\ attr = Gen(2)
  /\ rec = Gen(3) /\ fc = Gen(3)
  /\ blocked = Gen(3) /\ refused = Gen(3)
  /\ IndInv
=============================================================================
