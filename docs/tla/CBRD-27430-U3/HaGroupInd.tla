------------------------------ MODULE HaGroupInd ------------------------------
(* Apalache's inductive check of HaGroup's IndInv. IndInit draws the set- and sequence-valued variables with Gen
   and keeps the states IndInv admits; NEXT is HaGroup's Next. Two groups; the budgets of failures, crashes and
   user commands are the main cfg's. Checked by Apalache only (EXTENDS Apalache). *)
EXTENDS HaGroup, Apalache

CInit ==
    /\ Groups = {"g1", "g2"} /\ MaxGen = 3 /\ MaxFail = 1 /\ MaxSCrash = 1 /\ MaxMCrash = 1 /\ MaxUser = 2
    /\ GenReset = TRUE /\ UseGen = FALSE /\ Escalate = "kill_server" /\ Mutant = "none"

IndInit ==
    /\ ent \in [Groups -> {"none", "started", "registered", "dead", "dereg"}]
    /\ entGen \in [Groups -> 0..MaxGen]
    /\ mUp \in BOOLEAN /\ mEp \in 0..MaxMCrash
    /\ link \in {"none", "up", "srvGone", "masGone"}
    /\ srvUp \in BOOLEAN /\ sConn = Gen(1)
    /\ alive = Gen(2) /\ stopReq = Gen(2) /\ toSrv = Gen(3) /\ toMas = Gen(3)
    /\ nFail \in 0..MaxFail /\ nSCrash \in 0..MaxSCrash /\ nUser \in 0..MaxUser
    /\ ev \in SUBSET {"refused", "failed", "stopped", "escalated", "quit"}
    /\ quitRead \in [Groups -> BOOLEAN]
    /\ IndInv
=============================================================================
