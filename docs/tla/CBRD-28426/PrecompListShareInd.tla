------------------------ MODULE PrecompListShareInd ------------------------
(* Apalache's inductive check of PrecompListShare's IndInv for the recommended option ("list_object"): 2 workers,
   3 clones, 2 consumers, any number of executions, with and without the initialize () fault. Apalache only. *)
EXTENDS PrecompListShare, Apalache

\* NW, NC, NR, Inject and Mutant are set in the cfg, so that Workers, Clones and Consumers are constant ranges
CInit ==
  /\ MaxExec \in Nat /\ MaxExec >= 1
  /\ Faults \in SUBSET {"init_err"}

IndInit ==
  /\ exec = Gen(1) /\ lpc = Gen(1) /\ runs = Gen(1) /\ lfile = Gen(1)
  /\ wpc = Gen(2) /\ wcl = Gen(2) /\ evald = Gen(4) /\ pooled = Gen(3) /\ content = Gen(3) /\ saved = Gen(3)
  /\ ptr = Gen(6) /\ status = Gen(3) /\ ownList = Gen(3) /\ bad = Gen(5)
  /\ DOMAIN wpc = Workers /\ DOMAIN wcl = Workers /\ DOMAIN evald = Workers
  /\ DOMAIN pooled = Clones /\ DOMAIN content = Clones /\ DOMAIN saved = Clones /\ DOMAIN ptr = Clones
  /\ DOMAIN status = Clones /\ DOMAIN ownList = Clones
  /\ \A c \in Clones : DOMAIN ptr[c] = Srlists
  /\ IndInv
=============================================================================
