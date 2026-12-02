---------------------------- MODULE LeafLatchReentryInd ----------------------------
(* Apalache's inductive check of LeafLatchReentry's IndInv. IndInit draws every variable with Gen and keeps the
   states IndInv admits; NEXT is LeafLatchReentry's Next. Role sets and the number of leaves stay fixed (2 queries
   and their helpers, 1 splitter, 1 merger, 3 leaves); the give-up budget ranges over every natural. Checked by Apalache only. *)
EXTENDS LeafLatchReentry, Apalache

CInit ==
  /\ Queries = {"q1", "q2"} /\ Helpers = {"h1", "h2"} /\ Splitters = {"s1"} /\ Mergers = {"m1"}
  /\ NLeaf = 3 /\ MaxGiveUp \in Nat
  /\ Options = {"preexec"} /\ Kinds = {"subquery", "sp"} /\ Needs = BOOLEAN /\ Mutant = "none" /\ Timeouts = TRUE

IndInit ==
  /\ pc = Gen(6) /\ cnt = Gen(6) /\ pmode = Gen(6) /\ wantP = Gen(6) /\ wantM = Gen(6) /\ qpos = Gen(6)
  /\ resume = Gen(6) /\ tgt = Gen(6) /\ cur = Gen(6) /\ need = Gen(6) /\ opt = Gen(6) /\ after = Gen(6)
  /\ merge = Gen(6) /\ subqRuns = Gen(6) /\ failed = Gen(6) /\ kind = Gen(6)
  /\ subqUnneeded = Gen(1) /\ heapBeforeFilter = Gen(1) /\ prevStale = Gen(1) /\ gaveUp = Gen(1)
  /\ DOMAIN pc = Threads /\ DOMAIN cnt = Threads /\ DOMAIN pmode = Pages /\ DOMAIN wantP = Threads
  /\ DOMAIN wantM = Threads /\ DOMAIN qpos = Threads /\ DOMAIN resume = Threads /\ DOMAIN tgt = Threads
  /\ DOMAIN cur = Threads /\ DOMAIN need = Threads /\ DOMAIN opt = Threads /\ DOMAIN after = Threads
  /\ DOMAIN merge = Threads /\ DOMAIN subqRuns = Threads /\ DOMAIN failed = Threads /\ DOMAIN kind = Threads
  /\ \A t \in Threads : DOMAIN cnt[t] = Pages
  /\ IndInv
=============================================================================
