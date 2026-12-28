------------------------------- MODULE OvcPxInd -------------------------------
(* Apalache's inductive check of OvcPx's IndInv. IndInit draws every variable with Gen and keeps the states IndInv
   admits; NEXT is OvcPx's Next. The worker set is fixed (N = 3, PoolN = 2); MaxFlush, K and PutTarget range over
   every natural they allow, OvcOn over both values. *)
EXTENDS OvcPx, Apalache

CInit == /\ N = 3 /\ PoolN = 2 /\ Mutant = "none"
         /\ MaxFlush \in Nat /\ MaxFlush >= 1 /\ K \in Nat /\ K >= 2 /\ PutTarget \in Nat /\ PutTarget >= 1
         /\ OvcOn \in BOOLEAN

IndInit ==
  /\ wpc = Gen(3) /\ wRuns = Gen(3) /\ wExact = Gen(3) /\ ovcTree = Gen(3) /\ nkOff = Gen(3)
  /\ wOut = Gen(3) /\ wUse = Gen(3) /\ runs = Gen(6)
  /\ phase = Gen(1) /\ pxType = Gen(1) /\ leaderTree = Gen(1) /\ nextId = Gen(1)
  /\ poolRuns = Gen(2) /\ wrongOrder = Gen(1) /\ methods = Gen(2) /\ race = Gen(1) /\ wasted = Gen(1)
  /\ IndInv
=============================================================================
