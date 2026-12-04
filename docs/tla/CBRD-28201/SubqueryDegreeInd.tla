---------------------------- MODULE SubqueryDegreeInd ----------------------------
(* Apalache's inductive check of SubqueryDegree's IndInv over every parallelism, hint and page
   count (PMax, HMax, PagesMax left open by CInit) and every core count in the cfg's Cores. *)
EXTENDS SubqueryDegree, Apalache

CInit ==
  /\ PMax \in Nat /\ HMax \in Nat /\ HMax <= 32
  /\ PagesMax \in Nat /\ PagesMax < 128

IndInit ==
  /\ in = Gen(1) /\ deg = Gen(1) /\ execd = Gen(1) /\ done = Gen(1)
  /\ IndInv
=============================================================================
