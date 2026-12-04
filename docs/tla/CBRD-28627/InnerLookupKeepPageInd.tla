--------------------- MODULE InnerLookupKeepPageInd ---------------------
(* Apalache's inductive check of InnerLookupKeepPage's IndInv for the design (Mutant "none"): one lookup, one
   parallel index scan worker, one leaf writer and one heap writer (C7 is a property of each worker alone; two
   workers run in TLC's scale cfg); any number of outer rows and writer operations,
   any fault budget, every subset of the faults and of the block kinds. Apalache only. *)
EXTENDS InnerLookupKeepPage, Apalache

\* the role sets and Mutant are fixed; the integer bounds stay open
CInit ==
  /\ HWs = {"h1"} /\ IWs = {"w1"} /\ WFs = {"f1"} /\ WHs = {"u1"}
  /\ NOuter \in Nat /\ NOuter >= 1 /\ MaxW \in Nat /\ MaxW >= 0 /\ MaxFault \in Nat /\ MaxFault >= 0
  /\ Faults \in SUBSET {"error", "timeout", "early_stop"}
  /\ WaitsSet \in SUBSET BOOLEAN /\ WaitsSet # {}
  /\ Mutant = "none"

IndInit ==
  /\ pc = Gen(4) /\ hold = Gen(4) /\ pmode = Gen(4) /\ wantP = Gen(4) /\ wantM = Gen(4) /\ qpos = Gen(4)
  /\ resume = Gen(4) /\ row = Gen(1) /\ cs = Gen(1) /\ co = Gen(1) /\ got = Gen(1) /\ waits = Gen(1)
  /\ rowFix = Gen(1) /\ lf = Gen(1) /\ ops = Gen(2) /\ wpage = Gen(2) /\ faults = Gen(1) /\ failed = Gen(4)
  /\ saved = Gen(1) /\ wrongRead = Gen(1)
  /\ IndInv

\* IndInv's conjuncts in four groups, for the release-and-wake transitions too slow to check against IndInv at once
\* (the walker's end, a writer's unfix: apalache-t38-g<k>, apalache-t41-g<k>)
IndGrp1 == TypeOK /\ HSetStart /\ FixBound /\ WalkerLeafNoHeap
IndGrp2 == LatchOK /\ WPlace /\ SameRows
IndGrp3 == WaitOK /\ XPlace /\ EndNoPage
IndGrp4 == HPlace /\ ScanLeafNoHeap /\ NestedNoHeap
=============================================================================
