--------------------------- MODULE OvfLeftoverIndA ---------------------------
EXTENDS OvfLeftoverInd, Apalache

CInit == MaxOid \in Int /\ MaxOid >= 1

IndInit ==
  /\ np = Gen(1)
  /\ hasDir = Gen(1)
  /\ cont = [p \in Pages |-> Gen(3)]
  /\ sep = [p \in Pages |-> Gen(1)]
  /\ leaf = Gen(1)
  /\ leftover = Gen(1)
  /\ pendSwap = Gen(1)
  /\ missWalk = Gen(1)
  /\ candOid = Gen(1)
  /\ IndInv

NextA == NextStep /\ UNCHANGED candOid
=============================================================================
