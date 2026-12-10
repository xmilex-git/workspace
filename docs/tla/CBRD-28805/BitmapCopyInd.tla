------------------------------ MODULE BitmapCopyInd ------------------------------
(* Apalache's inductive check of BitmapCopy's IndInv for the design (Mode "copy", Nested FALSE, Mutant "none").
   The page's slots stay fixed (NS = 3); MaxT, MaxFaults, the commit times and the ghost counters range over every
   integer IndInv admits. *)
EXTENDS BitmapCopy, Apalache

CInit ==
  /\ NS = 3
  /\ MaxT \in Nat /\ MaxFaults \in Nat
  /\ Mode = "copy" /\ Nested = FALSE /\ Mutant = "none"

IndInit ==
  /\ kind = Gen(3) /\ cur = Gen(3) /\ delT = Gen(3) /\ gen = Gen(3) /\ vis = Gen(3)
  /\ snap = Gen(1) /\ clock = Gen(1) /\ marked = Gen(3)
  /\ cpKind = Gen(3) /\ cpCur = Gen(3) /\ cpDelT = Gen(3) /\ cpGen = Gen(3) /\ fresh = Gen(1)
  /\ st = Gen(1) /\ next = Gen(1) /\ fixedP1 = Gen(1) /\ w = Gen(1) /\ retv = Gen(3)
  /\ entries = Gen(1) /\ fixes = Gen(1) /\ liveReads = Gen(1) /\ wasted = Gen(1) /\ diverged = Gen(1)
  /\ fastSeen = Gen(1) /\ liveNewSeen = Gen(1) /\ liveRelocSeen = Gen(1) /\ wroteBetween = Gen(1)
  /\ faults = Gen(1)
  /\ IndInv
=============================================================================
