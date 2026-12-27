--------------------------- MODULE WorkBoundInd ---------------------------
\* Apalache's inductive check of the IndInv of WorkBound: any state that IndInv admits, for three threads and any number of areas.
EXTENDS WorkBound, Apalache

IndInit ==
  /\ now = Gen(3) /\ last = Gen(3) /\ bound = Gen(3)
  /\ marks = Gen(1) /\ left = Gen(1)
  /\ pc = Gen(3) /\ seen = Gen(3) /\ known = Gen(3) /\ round = Gen(3)
  /\ IndInv
=============================================================================
