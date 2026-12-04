---------------------------- MODULE PxRestReadInd ----------------------------
(* Apalache's inductive check of PxRestRead's IndInv: 2 workers, any number of
   rows per worker. Apalache only. *)
EXTENDS PxRestRead, Apalache

\* Workers, Leader and Mutant are set in the cfg
CInit == NRows \in Nat /\ NRows >= 1

IndInit ==
  /\ bad = Gen(2) /\ cur = Gen(2) /\ cache = Gen(2) /\ failed = Gen(2) /\ holder = Gen(2) /\ done = Gen(2)
  /\ started = Gen(1) /\ interrupted = Gen(1) /\ fatal = Gen(1) /\ afterErr = Gen(1) /\ qerr = Gen(1)
  /\ emitted = Gen(4) /\ pc = Gen(3)
  /\ \A w \in Workers : bad[w] = Gen(3)
  /\ IndInv
=============================================================================
