--------------------------- MODULE SortBufferInd ---------------------------
\* Apalache's inductive check of the IndInv of SortBuffer: any state that IndInv admits, for a buffer of any size and any limit.
EXTENDS SortBuffer, Apalache

CInit ==
  /\ S \in Int /\ S >= 3
  /\ Limit \in Int
  /\ Mutant = "none"

IndInit ==
  /\ phase = Gen(1) /\ mem = Gen(3) /\ work = Gen(3)
  /\ gapFrom = Gen(3) /\ gapTo = Gen(3) /\ pend = Gen(3)
  /\ low = Gen(3) /\ high = Gen(3)
  /\ counter = Gen(1) /\ badWrite = Gen(1)
  /\ IndInv

\* Next with the sizes of a step taken from all integers: the guards of Shrink bound them
NextInd ==
  \/ Start \/ Join
  \/ \E b \in Bufs :
       \/ Take(b) \/ CountFirst(b) \/ WriteLow(b) \/ WriteHigh(b) \/ CountMore(b) \/ Look(b) \/ EndWork(b) \/ GiveBack(b)
       \/ \E from \in Int : \E to \in Int : Shrink(b, from, to)

\* the claims follow from IndInv
IndInvAndClaims == IndInv /\ C1_CountedNotBelowTouched /\ C2_NothingStays /\ C3_NoWriteAfterGiveBack
=============================================================================
