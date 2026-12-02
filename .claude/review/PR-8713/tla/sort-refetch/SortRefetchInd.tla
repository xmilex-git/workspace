--------------------------- MODULE SortRefetchInd ---------------------------
(* Apalache inductive check of SortRefetch's IndInv: IndInit draws every variable of the right type, then
   restricts to IndInv; the roles are fixed by CInit (RoleMain), the iteration bounds open. *)
EXTENDS SortRefetch, Apalache

AllPcs == RPcs \cup WPcs \cup XPcs \cup {"a_try"}

IndInit ==
  /\ pc \in [Procs -> AllPcs]
  /\ iter = Gen(5)
  /\ mtx \in Procs \cup {NONE}
  /\ latch \in {"NO", "READ", "WRITE"}
  /\ fcnt = Gen(1)
  /\ waiters \in SUBSET Procs
  /\ granted \in SUBSET Procs
  /\ vpid \in {"P", "Q"}
  /\ zone \in {"LRU", "VOID"}
  /\ dv \in BOOLEAN /\ inv \in BOOLEAN /\ xwait \in BOOLEAN /\ xassigned \in BOOLEAN
  /\ assertFail \in BOOLEAN /\ invByFix \in BOOLEAN /\ xTook \in BOOLEAN /\ voidReturn \in BOOLEAN
  /\ lfTaken \in BOOLEAN /\ reload \in BOOLEAN /\ waited \in BOOLEAN
  /\ IndInv
=============================================================================
