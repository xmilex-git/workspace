--------------------------- MODULE RedoDiffSplitInd ---------------------------
(* Apalache's inductive check of RedoDiffSplit's IndInv.  IndInit draws the scalars and
   the reader maps with Gen and the log from every record the core pairs P1 (eligible, same body), P4 (front
   of the body shrinks) and P16 (the middle) yield, and keeps the states IndInv admits; the
   decode of every other pair is TLC's exhaustive table-all-pairs cfg (with Xor written
   with % and \div, neither Gen over image functions nor all eleven SmallPairs finished
   Apalache's first step in 20 minutes; with the XorT table the core pairs pass);
   NEXT is RedoDiffSplit's Next, with the core pairs' split lengths, eligibility, middle and
   decode verdict read from LitRow and LitDecOK (LitTables, checked by the main cfg's LitOK).  The crash budget ranges over every natural, MaxRecs = 2.  Checked by Apalache only (EXTENDS Apalache). *)
EXTENDS RedoDiffSplit, Apalache

(* the cfgs fix Mutant, PairSet, MaxRecs and HugeData (CONSTANTS Mutant = "none" ...) and replace
   LitTables by Yes, so Apalache folds them before the SMT encoding; CInit leaves the crash budget
   free *)
CInit == MaxCrash \in Nat

\* every record the writer can append from Pairs (here {P1, P4, P16}); WfPairs and the field ranges hold for each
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

(* IndInv in three parts, one Apalache cfg each (apalache-wf, apalache-read, apalache-split), all
   under IndInit, which assumes the whole IndInv; together they are IndInv's conjuncts *)
IndWf ==
  /\ TypeOK
  /\ WfCounts
  /\ WfSeen
  /\ WfUpgrade
  /\ WfWriter
  /\ WfPairs
  /\ WfRcv
  /\ WfHuge
  /\ WfUzip
  /\ NoDowngradeRead

IndRead ==
  /\ NoBadRcv
  /\ NoBadHa
  /\ NoBadCdc

IndSplit ==
  /\ SplitIffEligible
  /\ MiddleRule
  /\ FormatUnchanged
  /\ Shrinks
=============================================================================
