---- MODULE PxCloneSourceInd ----
(* Apalache inductive check of PxCloneSource!IndInv: IndInit draws every variable with Gen and keeps
   the states IndInv admits; NEXT is Next. Worker set fixed by CInit, MaxPrune open. *)
EXTENDS PxCloneSource, Apalache

CInit ==
  /\ Workers = {"w1", "w2"}
  /\ MaxPrune \in Nat
  /\ Mutant = "none"

IndInit ==
  /\ kind = Gen(1) /\ alive = Gen(2) /\ fix = Gen(2) /\ flag = Gen(2) /\ qent = Gen(1)
  /\ mainHolds = Gen(1) /\ qinfo = Gen(1) /\ infoAlive = Gen(1) /\ mainPtr = Gen(1) /\ savedPtr = Gen(1)
  /\ pphase = Gen(1) /\ pAlive = Gen(1) /\ pruneLeft = Gen(1) /\ pushed = Gen(2) /\ started = Gen(2)
  /\ active = Gen(1) /\ interrupted = Gen(1) /\ held = Gen(2) /\ src = Gen(2) /\ rHeld = Gen(2)
  /\ dLeft = Gen(1) /\ uaf = Gen(1) /\ nullDeref = Gen(1) /\ assertFail = Gen(1) /\ readInSwap = Gen(1)
  /\ mainDeleted = Gen(1) /\ pc = Gen(5)
  /\ IndInv
====
