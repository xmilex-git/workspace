---------------------------- MODULE PrevLinkCheckInd ----------------------------
(* Apalache's inductive check of PrevLinkCheck's IndInv: 4 pages, 6 keys, a database that may carry stale
   previous-leaf links, any number of splits and merges. Checked by Apalache only. *)
EXTENDS PrevLinkCheck, Apalache

\* NPage, NKey, Stale and Mutant are set in the cfg, so that Pages and Keys are constant ranges
CInit ==
  /\ MaxOps \in Nat /\ MaxLatchFail \in Nat /\ OnStale \in {"below", "error"}

IndInit ==
  /\ inUse = Gen(4) /\ own = Gen(6) /\ lo = Gen(4) /\ nxt = Gen(4) /\ prv = Gen(4)
  /\ pc = Gen(1) /\ pos = Gen(1) /\ last = Gen(1) /\ ret = Gen(6) /\ ops = Gen(1) /\ wrongMove = Gen(1)
  /\ relocs = Gen(1) /\ fails = Gen(1)
  /\ DOMAIN inUse = Pages /\ DOMAIN own = Keys /\ DOMAIN lo = Pages /\ DOMAIN nxt = Pages /\ DOMAIN prv = Pages
  /\ IndInv
=============================================================================
