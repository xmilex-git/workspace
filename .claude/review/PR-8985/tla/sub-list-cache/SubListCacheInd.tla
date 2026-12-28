---------------------------- MODULE SubListCacheInd ----------------------------
(* Apalache's inductive check of SubListCache!IndInv on the candidate fix: IndInit draws every variable
   from its type's finite range and keeps the states IndInv holds on (P71). *)
EXTENDS SubListCache, Apalache

IndInit ==
  /\ st \in [Ents -> {"fresh", "live", "freed"}]
  /\ kOf \in [Ents -> Keys \cup {NoKey}]
  /\ users \in [Ents -> SUBSET Trans]
  /\ delm \in [Ents -> BOOLEAN]
  /\ ph \in [Trans -> {"idle", "subs", "exec", "fetch", "endq", "done", "cinv", "cpost"}]
  /\ subk \in [Trans -> SUBSET Keys]
  /\ subp \in [Trans -> Keys \cup {NoKey}]
  /\ lent \in [Trans -> SUBSET Ents]
  /\ lk \in [Trans -> SUBSET Keys]
  /\ rec \in [Trans -> SUBSET Ents]
  /\ pend \in [TT -> Ents \cup {None}]
  /\ sflag \in [TT -> BOOLEAN]
  /\ snap \in [TT -> SUBSET Ents]
  /\ reading \in [Trans -> SUBSET Ents]
  /\ mopen \in [Trans -> BOOLEAN]
  /\ fail \in [Trans -> BOOLEAN]
  /\ mod \in [Trans -> SUBSET Keys]
  /\ runs \in [Trans -> 0..MaxRuns]
  /\ uafRec \in BOOLEAN /\ uafLent \in BOOLEAN /\ freedByRec \in BOOLEAN
  /\ oomed \in BOOLEAN /\ pxBoth \in BOOLEAN /\ preWork \in BOOLEAN
  /\ IndInv
=============================================================================
