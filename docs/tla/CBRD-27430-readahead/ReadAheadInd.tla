------------------------------ MODULE ReadAheadInd ------------------------------
(* Apalache's inductive check of ReadAhead's IndInv. IndInit draws every variable with Gen (integers unbounded) and
   keeps the states IndInv admits; NEXT is ReadAhead's Next. CInit fixes NC = 2, NR = 2, the bodies <<3, 5>>, Tool
   = {2}, InTran = {1} and leaves HS, CAP, AS and Pipe open. Checked by Apalache only (EXTENDS Apalache). *)
EXTENDS ReadAhead, Apalache

IndInit ==
  /\ c = Gen(1) /\ pc = Gen(1) /\ stage = Gen(1) /\ r = Gen(1) /\ want = Gen(1) /\ bq = Gen(1) /\ bc = Gen(1)
  /\ snt = Gen(1) /\ rd = Gen(1) /\ got = Gen(1) /\ st = Gen(1) /\ wake = Gen(1)
  /\ outTran = Gen(1) /\ cm = Gen(1) /\ cpart = Gen(1) /\ cu = Gen(1) /\ replied = Gen(1) /\ prompted = Gen(1)
  /\ closed = Gen(1) /\ np = Gen(1) /\ nr = Gen(1) /\ whole = Gen(1) /\ endKind = Gen(1)
  /\ IndInv
=============================================================================
