---------------------------- MODULE BindHistory ----------------------------
(* The bind values that a transaction keeps for the lock wait and deadlock logs (query_manager.c
   qmgr_keep_bind_values_for_logs, lock_manager.c lock_event_log_*, log_tran_table.c logtb_clear_tdes). Another thread
   prints them: it finds the entry of the transaction on a lock resource, under the mutex of the resource. The owner frees
   the block at the end of the transaction, after lock_unlock_all () took its entries off under the same mutex. *)
EXTENDS Integers
CONSTANTS
  \* @type: Int;
  MaxTran,
  \* @type: Str;
  Mutant
VARIABLES
  \* @type: Str;
  own,
  \* @type: Str;
  rd,
  \* @type: Str;
  mutex,
  \* @type: Bool;
  entry,
  \* @type: Str;
  block,
  \* @type: Bool;
  uaf,
  \* @type: Int;
  tran
vars == <<own, rd, mutex, entry, block, uaf, tran>>

Init == own = "start" /\ rd = "idle" /\ mutex = "free" /\ entry = FALSE /\ block = "none" /\ uaf = FALSE /\ tran = 1

\* the block is written to its end before its address is stored, and never changed after
Write == own = "start" /\ block' = "written" /\ own' = "written" /\ UNCHANGED <<rd, mutex, entry, uaf, tran>>
Publish == own = "written" /\ block' = "kept" /\ own' = "kept" /\ UNCHANGED <<rd, mutex, entry, uaf, tran>>
\* a lock is taken by a statement whose values are kept already: lock_event_set_xasl_id_to_entry notes their index
Lock == /\ own = (IF Mutant = "lock_first" THEN "start" ELSE "kept") /\ ~entry /\ mutex = "free" /\ entry' = TRUE
        /\ own' = (IF Mutant = "lock_first" THEN "start" ELSE "locked") /\ UNCHANGED <<rd, mutex, block, uaf, tran>>
Unlock == /\ own = (IF Mutant = "free_first" THEN "freed" ELSE "locked") /\ mutex = "free" /\ entry' = FALSE
          /\ own' = (IF Mutant = "free_first" THEN "end" ELSE "unlocked") /\ UNCHANGED <<rd, mutex, block, uaf, tran>>
Free == /\ own = (IF Mutant = "free_first" THEN "locked" ELSE "unlocked") /\ block' = "freed"
        /\ own' = (IF Mutant = "free_first" THEN "freed" ELSE "end") /\ UNCHANGED <<rd, mutex, entry, uaf, tran>>
Again == /\ own = "end" /\ tran < MaxTran /\ tran' = tran + 1 /\ own' = "start" /\ UNCHANGED <<rd, mutex, entry, block, uaf>>

Take == rd = "idle" /\ mutex = "free" /\ mutex' = "reader" /\ rd' = "in" /\ UNCHANGED <<own, entry, block, uaf, tran>>
Find == rd = "in" /\ rd' = (IF entry THEN "read" ELSE "out") /\ UNCHANGED <<own, mutex, entry, block, uaf, tran>>
Read == rd = "read" /\ uaf' = (uaf \/ block # "kept") /\ rd' = "out" /\ UNCHANGED <<own, mutex, entry, block, tran>>
Leave == rd = "out" /\ mutex' = "free" /\ rd' = "idle" /\ UNCHANGED <<own, entry, block, uaf, tran>>

Next == Write \/ Publish \/ Lock \/ Unlock \/ Free \/ Again \/ Take \/ Find \/ Read \/ Leave
Spec == Init /\ [][Next]_vars

\* B1: a block that is printed is complete and not freed
B1_NoReadAfterFree == ~uaf
IndInv ==
  /\ own \in {"start", "written", "kept", "locked", "unlocked", "freed", "end"} /\ rd \in {"idle", "in", "read", "out"}
  /\ mutex \in {"free", "reader"} /\ entry \in BOOLEAN /\ block \in {"none", "written", "kept", "freed"} /\ uaf \in BOOLEAN
  /\ tran \in 1..MaxTran
  /\ B1_NoReadAfterFree
  /\ entry <=> own = "locked"
  /\ own \in {"kept", "locked"} => block = "kept"
  /\ mutex = "reader" <=> rd # "idle"
  /\ rd = "read" => entry
CInit == MaxTran \in 1..5 /\ Mutant = "none"
W1_NotPrinted == ~(rd = "out" /\ entry /\ tran = 2)
=============================================================================
