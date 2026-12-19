----------------------------- MODULE Detach2PC ------------------------------
(* CBRD-27430 B1b extension: SQL 2PC prepared transactions alongside XA prepare
   at detach and retire boundaries (src/connection/driver_session.cpp).

   A folded session must not detach (yield) or roll back on client disconnect
   while its transaction is prepared for either XA or SQL 2PC
   (TRAN_UNACTIVE_2PC_PREPARE).  Keeping this in a sibling module preserves the
   cached TLC results for AutoSession.tla (scale-nt3 / scale-on-nt3).

   Claims (numbered after AutoSession's C1-C11 in MAP.md):
     C12 (PreparedNeverDetached): a session holding an XA or SQL 2PC prepared
         transaction is never marked idle or yielded for detach/reclaim/reset.
     C13 (PreparedNeverRolledBack): on client disconnect/retire without yield,
         a session holding an XA or SQL 2PC prepared transaction is never
         rolled back by ux_end_tran (CCI_TRAN_ROLLBACK). *)
EXTENDS Naturals

CONSTANTS NS, Mutant

\* apalache-type: NS Int
\* apalache-type: Mutant Str
\* apalache-type: pc Int -> Str
\* apalache-type: prep Int -> Str
\* apalache-type: st Int -> Str
\* apalache-type: yielded Int -> Bool
\* apalache-type: rolledBack Int -> Bool
\* apalache-type: keptClose2pc Bool
\* apalache-type: keptCloseXa Bool

Mutants == {"none", "ignore_2pc_detach", "ignore_2pc_retire"}
PrepKinds == {"none", "xa", "sql2pc"}

ASSUME Assm ==
  /\ NS \in Nat \ {0}
  /\ Mutant \in Mutants

S == 1..NS

VARIABLES pc, prep, st, yielded, rolledBack, keptClose2pc, keptCloseXa

vars == <<pc, prep, st, yielded, rolledBack, keptClose2pc, keptCloseXa>>

Prepared(s) == prep[s] # "none"

Detachable(s) ==
  IF Mutant = "ignore_2pc_detach"
    THEN prep[s] # "xa"
    ELSE prep[s] = "none"

ShouldRollback(s) ==
  /\ ~yielded[s]
  /\ IF Mutant = "ignore_2pc_retire"
       THEN prep[s] # "xa"
       ELSE prep[s] = "none"

TypeOK ==
  /\ pc \in [S -> {"active", "top", "wait", "retire", "done"}]
  /\ prep \in [S -> PrepKinds]
  /\ st \in [S -> {"busy", "idle", "yielded", "closing"}]
  /\ yielded \in [S -> BOOLEAN]
  /\ rolledBack \in [S -> BOOLEAN]
  /\ keptClose2pc \in BOOLEAN
  /\ keptCloseXa \in BOOLEAN

Init ==
  /\ pc = [s \in S |-> "active"]
  /\ prep = [s \in S |-> "none"]
  /\ st = [s \in S |-> "busy"]
  /\ yielded = [s \in S |-> FALSE]
  /\ rolledBack = [s \in S |-> FALSE]
  /\ keptClose2pc = FALSE
  /\ keptCloseXa = FALSE

(* Request prepares either an XA branch or a SQL 2PC transaction, or stays plain. *)
FinishReq(s, k) ==
  /\ pc[s] = "active"
  /\ prep' = [prep EXCEPT ![s] = k]
  /\ pc' = [pc EXCEPT ![s] = "top"]
  /\ UNCHANGED <<st, yielded, rolledBack, keptClose2pc, keptCloseXa>>

(* Top of request loop: connection_is_detachable() controls registry_auto_ready. *)
CheckDetach(s) ==
  /\ pc[s] = "top"
  /\ IF Detachable(s)
       THEN st' = [st EXCEPT ![s] = "idle"]
       ELSE UNCHANGED st
  /\ pc' = [pc EXCEPT ![s] = "wait"]
  /\ UNCHANGED <<prep, yielded, rolledBack, keptClose2pc, keptCloseXa>>

(* Broker seat refusal or reset tries to yield an idle session. *)
Yield(s) ==
  /\ pc[s] = "wait"
  /\ st[s] = "idle"
  /\ st' = [st EXCEPT ![s] = "yielded"]
  /\ pc' = [pc EXCEPT ![s] = "retire"]
  /\ UNCHANGED <<prep, yielded, rolledBack, keptClose2pc, keptCloseXa>>

(* Client disconnects (or socket closes), entering retire:. *)
ClientClose(s) ==
  /\ pc[s] = "wait"
  /\ pc' = [pc EXCEPT ![s] = "retire"]
  /\ UNCHANGED <<prep, st, yielded, rolledBack, keptClose2pc, keptCloseXa>>

(* retire: registry_auto_finish + conditional ux_end_tran(CCI_TRAN_ROLLBACK). *)
Retire(s) ==
  /\ pc[s] = "retire"
  /\ LET y == (st[s] = "yielded")
         rb == ~y /\ (IF Mutant = "ignore_2pc_retire" THEN prep[s] # "xa" ELSE prep[s] = "none")
     IN
       /\ yielded' = [yielded EXCEPT ![s] = y]
       /\ st' = [st EXCEPT ![s] = "closing"]
       /\ rolledBack' = [rolledBack EXCEPT ![s] = rb]
       /\ keptClose2pc' = (keptClose2pc \/ (~y /\ prep[s] = "sql2pc" /\ ~rb))
       /\ keptCloseXa' = (keptCloseXa \/ (~y /\ prep[s] = "xa" /\ ~rb))
       /\ pc' = [pc EXCEPT ![s] = "done"]
       /\ UNCHANGED prep

Finished ==
  /\ \A s \in S : pc[s] = "done"
  /\ UNCHANGED vars

Next ==
  \/ \E s \in S, k \in PrepKinds : FinishReq(s, k)
  \/ \E s \in S : CheckDetach(s) \/ Yield(s) \/ ClientClose(s) \/ Retire(s)
  \/ Finished

Spec == Init /\ [][Next]_vars

(* ---- safety properties ---- *)

\* C12: neither XA nor SQL 2PC prepared transactions are marked idle or yielded
PreparedNeverDetached ==
  \A s \in S : Prepared(s) => (st[s] \notin {"idle", "yielded"} /\ ~yielded[s])

\* C13: neither XA nor SQL 2PC prepared transactions are rolled back at retire
PreparedNeverRolledBack ==
  \A s \in S : (pc[s] = "done" /\ Prepared(s)) => ~rolledBack[s]

(* ---- inductive invariant ---- *)

WfState ==
  \A s \in S :
    /\ pc[s] = "active" => st[s] = "busy" /\ ~yielded[s] /\ ~rolledBack[s] /\ prep[s] = "none"
    /\ pc[s] = "top" => st[s] = "busy" /\ ~yielded[s] /\ ~rolledBack[s]
    /\ pc[s] = "wait" => st[s] \in {"busy", "idle"} /\ ~yielded[s] /\ ~rolledBack[s]
    /\ pc[s] = "retire" => st[s] \in {"busy", "idle", "yielded"} /\ ~yielded[s] /\ ~rolledBack[s]
    /\ pc[s] = "done" => st[s] = "closing"
    /\ st[s] \in {"idle", "yielded"} => ~Prepared(s)
    /\ yielded[s] => pc[s] = "done" /\ ~rolledBack[s] /\ ~Prepared(s)

IndInv ==
  /\ TypeOK
  /\ WfState
  /\ PreparedNeverDetached
  /\ PreparedNeverRolledBack

CInit ==
  /\ NS = 2
  /\ Mutant = "none"

(* ---- witnesses ---- *)
Not2pcClosePreserved == ~keptClose2pc
NotXaClosePreserved == ~keptCloseXa

===============================================================================
