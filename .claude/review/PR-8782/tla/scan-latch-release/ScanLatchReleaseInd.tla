---- MODULE ScanLatchReleaseInd ----
(* Apalache inductive check of ScanLatchRelease!IndInv.
   IndInit draws every variable with Gen and constrains to IndInv; NEXT is Next. *)
EXTENDS ScanLatchRelease, Apalache

CInit ==
  /\ Workers = {"w1", "w2"}
  /\ Modes = {"serial_seq", "bitmap_heap", "px_idx_where", "px_idx_outlist", "mvcc_reeval"}
  /\ CodeBitmapBug = FALSE
  /\ CodeOutlistBug = FALSE
  /\ Mutant = "none"

IndInit ==
  /\ mode = Gen(1)
  /\ lpc = Gen(1)
  /\ wpc = Gen(2)
  /\ upc = Gen(1)
  /\ lHeld = Gen(1)
  /\ wHeld = Gen(2)
  /\ subqPrecomp = Gen(1)
  /\ subqRuns = Gen(1)
  /\ evalBad = Gen(1)
  /\ nestedBad = Gen(1)
  /\ deadlatch = Gen(1)
  /\ DOMAIN wpc = Workers
  /\ DOMAIN wHeld = Workers
  /\ IndInv
====
