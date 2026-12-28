--------------------------- MODULE RedoDiffBodyInd ---------------------------
(* Apalache's inductive check of RedoDiffBody's IndInv.  IndInit draws the scalars and
   the reader maps with Gen and the log from every record the core pairs P1 (eligible, same
   body) and P4 (front of the body shrinks) yield, and keeps the states IndInv admits; the
   decode of every other pair is TLC's exhaustive table-all-pairs cfg (with Xor written
   with % and \div, neither Gen over image functions nor all eleven SmallPairs finished
   Apalache's first step in 20 minutes; with the XorT table the core pairs pass);
   NEXT is RedoDiffBody's Next.  The crash budget ranges over every natural, MaxRecs = 2.  Checked by Apalache only (EXTENDS Apalache). *)
EXTENDS RedoDiffBody, Apalache

CInit ==
  /\ Mutant = "none" /\ PairSet = "core" /\ MaxRecs = 2 /\ HugeData = FALSE
  /\ MaxCrash \in Nat

\* every record the writer can append from Pairs (here {P1, P4}); WfPairs and the field ranges hold for each
RecSet ==
  {[w |-> w, rcv |-> c, u |-> p.u, r |-> p.r, zip |-> z, uzip |-> uz, huge |-> FALSE] :
     w \in {"old", "new"}, c \in Rcvs, p \in Pairs, z \in BOOLEAN, uz \in BOOLEAN}

IndInit ==
  /\ bin = Gen(1) /\ up = Gen(1) /\ nw = Gen(1) /\ nd = Gen(1) /\ crashes = Gen(1)
  /\ upgraded = Gen(1) /\ ooo = Gen(1) /\ lost = Gen(1)
  /\ seen = Gen(3) /\ bad = Gen(3)
  /\ DOMAIN seen = Readers /\ DOMAIN bad = Readers
  /\ log \in [1..MaxRecs -> RecSet]
  /\ IndInv
=============================================================================
