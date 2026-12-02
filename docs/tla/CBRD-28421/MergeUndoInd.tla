---------------------------- MODULE MergeUndoInd ----------------------------
(* Apalache's inductive check of MergeUndo's IndInv: 3 leaves, 6 keys, 2 scans, every set of faults, any number
   of merges and of failed conditional latches. Checked by Apalache only. *)
EXTENDS MergeUndo, Apalache

\* NLeaf, NKey, NScan and Mutant are set in the cfg, so that Pages, Keys and Scans are constant ranges
CInit ==
  /\ MaxOps \in Nat /\ MaxLatchFail \in Nat
  /\ Faults \in SUBSET {"latch", "intr", "link", "dealloc"}

IndInit ==
  /\ inUse = Gen(3) /\ dead = Gen(3) /\ own = Gen(6) /\ nxt = Gen(3) /\ prv = Gen(3)
  /\ mpc = Gen(1) /\ ml = Gen(1) /\ mr = Gen(1) /\ mn = Gen(1) /\ wl = Gen(4) /\ logged = Gen(1) /\ ops = Gen(1)
  /\ seen = Gen(4) /\ latchLost = Gen(1)
  /\ spc = Gen(2) /\ pos = Gen(2) /\ wpv = Gen(2) /\ cpos = Gen(2) /\ last = Gen(2) /\ ret = Gen(6)
  /\ fails = Gen(1)
  /\ DOMAIN inUse = Pages /\ DOMAIN dead = Pages /\ DOMAIN own = Keys /\ DOMAIN nxt = Pages /\ DOMAIN prv = Pages
  /\ DOMAIN spc = Scans /\ DOMAIN pos = Scans /\ DOMAIN wpv = Scans /\ DOMAIN cpos = Scans
  /\ DOMAIN last = Scans /\ DOMAIN ret = Scans
  /\ IndInv
=============================================================================
