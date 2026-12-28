------------------------------ MODULE PredSlots ------------------------------
(* PR 9482 (CBRD-29335): the unpacked partition expressions ("preds") that a partition
   cache entry keeps in the two slots of a thread. Contexts of statements that hold a lock on
   the class take one, use it and put it back; a DDL that holds SCH_M removes the entry and
   frees what its slots hold. Ids of entries and preds are reused after a free, as malloc does;
   which free id comes next does not matter to any claim, so the choice is fixed (CHOOSE).
   Second round (412505acb): a context can start without a lock on the class (a subquery of ON DUPLICATE KEY
   UPDATE or of the INSERT of a MERGE, which the plan does not lock). It borrows only if it has the lock.
   Third round (1adb818718): a stored function that the statement calls can abort the transaction while the context has a
   pred. The lock goes, a DDL can free the entry, and what the function runs next can lock the class again. The
   context puts the pred back only in the transaction that took it and with the lock; else it frees the pred. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Stmts,      \* pruning contexts (one statement can have several)
  Entries, Preds, MaxDdl, MaxKept, MaxAbort, Mutant

VARIABLES pc,         \* step of each context
  isl,                \* contexts whose statement holds a lock (IS or IX) on the class
  xl, cs,             \* the DDL holds SCH_M; the DDL holds CSECT_PARTITION_CACHE exclusively
  dpc, de, nddl,      \* step of the DDL, the entry that it frees, DDLs so far
  defver,             \* the partition definition in the catalog
  ht, alive, ever,    \* entry in the hash table; which entries exist; definition each was built from
  sl1, sl2,           \* preds[slot], preds[slot + 1] of each entry
  pst, pver, clean,   \* state, definition and "holds no value of a statement" of each pred
  ce, cp,             \* cache_entry and pooled_pred of each context
  uaf, stale, dirty,  \* ghosts: touched a freed entry; used an old expression; took one with old values
  kept,               \* partition_Num_kept_preds: preds made and not freed
  tid, pt,            \* transaction id of each context (only its own changes matter), and pred_trid
  done, alone, rework \* ghosts: a context finished with the entry; the only context since its lock; a needless unpack

\* apalache-type: Stmts Set(Str)
\* apalache-type: Entries Set(Str)
\* apalache-type: Preds Set(Str)
\* apalache-type: MaxDdl Int
\* apalache-type: MaxKept Int
\* apalache-type: MaxAbort Int
\* apalache-type: Mutant Str
\* apalache-type: pc Str -> Str
\* apalache-type: isl Set(Str)
\* apalache-type: xl Bool
\* apalache-type: cs Bool
\* apalache-type: dpc Str
\* apalache-type: de Str
\* apalache-type: nddl Int
\* apalache-type: defver Int
\* apalache-type: ht Str
\* apalache-type: alive Str -> Bool
\* apalache-type: ever Str -> Int
\* apalache-type: sl1 Str -> Str
\* apalache-type: sl2 Str -> Str
\* apalache-type: pst Str -> Str
\* apalache-type: pver Str -> Int
\* apalache-type: clean Str -> Bool
\* apalache-type: ce Str -> Str
\* apalache-type: cp Str -> Str
\* apalache-type: tid Str -> Int
\* apalache-type: pt Str -> Int
\* apalache-type: uaf Bool
\* apalache-type: stale Bool
\* apalache-type: dirty Bool
\* apalache-type: done Str -> Bool
\* apalache-type: alone Str
\* apalache-type: rework Bool
\* apalache-type: kept Int

Nil == "nil"
Mutants == {"none", "no_lock", "early_unlock", "take_no_exchange", "put_store", "no_clear",
            "no_slot_free", "no_decache", "no_overflow_free", "never_return", "no_uncount",
            "no_abort_guard", "lock_only", "trid_only", "no_gone_free"}
ASSUME Assm == /\ Mutant \in Mutants /\ MaxDdl \in Nat /\ MaxKept \in Nat /\ MaxAbort \in Nat
               /\ Nil \notin (Stmts \cup Entries \cup Preds)

vars == <<pc, isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean,
          ce, cp, uaf, stale, dirty, done, alone, rework, kept, tid, pt>>

Init ==
  /\ pc = [s \in Stmts |-> "lock"]
  /\ isl = {} /\ xl = FALSE /\ cs = FALSE
  /\ dpc = "lock" /\ de = Nil /\ nddl = 0 /\ defver = 0
  /\ ht = Nil
  /\ alive = [e \in Entries |-> FALSE] /\ ever = [e \in Entries |-> 0]
  /\ sl1 = [e \in Entries |-> Nil] /\ sl2 = [e \in Entries |-> Nil]
  /\ pst = [p \in Preds |-> "free"] /\ pver = [p \in Preds |-> 0] /\ clean = [p \in Preds |-> TRUE]
  /\ ce = [s \in Stmts |-> Nil] /\ cp = [s \in Stmts |-> Nil]
  /\ uaf = FALSE /\ stale = FALSE /\ dirty = FALSE
  /\ done = [e \in Entries |-> FALSE] /\ alone = Nil /\ rework = FALSE /\ kept = 0
  /\ tid = [s \in Stmts |-> 0] /\ pt = [s \in Stmts |-> 0]

(* ---- a context ---- *)
S_lock(s) ==
  /\ pc[s] = "lock"
  /\ ~xl
  /\ isl' = isl \cup {s}
  /\ alone' = IF isl = {} THEN s ELSE Nil
  /\ pc' = [pc EXCEPT ![s] = "lookup"]
  /\ UNCHANGED <<xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

\* the plan does not have the class in its lock list, and the transaction has no lock on it
S_nolock(s) ==
  /\ pc[s] = "lock"
  /\ pc' = [pc EXCEPT ![s] = "lookup"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

S_lookup(s) ==
  /\ pc[s] = "lookup" /\ ~cs
  /\ ce' = [ce EXCEPT ![s] = ht]
  /\ pc' = [pc EXCEPT ![s] = IF ht # Nil THEN "check"
                                        ELSE IF s \in isl THEN "load" ELSE "own"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

\* lock_get_object_lock () == NULL_LOCK: unpack for itself
S_check(s) ==
  /\ pc[s] = "check"
  /\ pc' = [pc EXCEPT ![s] = IF s \in isl \/ Mutant = "no_lock" THEN "take1" ELSE "own"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

\* an expression of its own, as on develop, from the partitions that develop also reads without the lock
S_own(s) ==
  /\ pc[s] = "own"
  /\ ce' = [ce EXCEPT ![s] = Nil]
  /\ pc' = [pc EXCEPT ![s] = "lock"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

S_load(s) ==
  /\ pc[s] = "load" /\ ~cs
  /\ ht = Nil => \E x \in Entries : ~alive[x]
  /\ IF ht = Nil
       THEN LET e == CHOOSE x \in Entries : ~alive[x] IN
              /\ ht' = e
              /\ alive' = [alive EXCEPT ![e] = TRUE]
              /\ ever' = [ever EXCEPT ![e] = defver]
              /\ sl1' = [sl1 EXCEPT ![e] = Nil] /\ sl2' = [sl2 EXCEPT ![e] = Nil]
              /\ done' = [done EXCEPT ![e] = FALSE]
       ELSE UNCHANGED <<ht, alive, ever, sl1, sl2, done>>
  /\ pc' = [pc EXCEPT ![s] = "lookup"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

\* What a context gets from a slot that held p.
Got(s, p, miss) ==
  IF p = Nil
    THEN /\ pc' = [pc EXCEPT ![s] = miss]
         /\ UNCHANGED <<cp, pst, dirty, tid, pt>>
    ELSE /\ pc' = [pc EXCEPT ![s] = "use"]
         /\ cp' = [cp EXCEPT ![s] = p]
         /\ pst' = [pst EXCEPT ![p] = "own"]
         /\ dirty' = (dirty \/ ~clean[p])
         /\ pt' = [pt EXCEPT ![s] = tid[s]] /\ UNCHANGED tid

S_take1(s) ==
  /\ pc[s] = "take1"
  /\ uaf' = (uaf \/ ~alive[ce[s]])
  /\ Got(s, sl1[ce[s]], "take2")
  \* dead-ok: the slot stays as it is in `mutant-take-no-exchange` only (partition.c, preds[].exchange (NULL))
  /\ sl1' = IF Mutant = "take_no_exchange" THEN sl1 ELSE [sl1 EXCEPT ![ce[s]] = Nil]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl2, pver, clean, ce, stale,
                 done, alone, rework, kept>>

S_take2(s) ==
  /\ pc[s] = "take2"
  /\ uaf' = (uaf \/ ~alive[ce[s]])
  /\ Got(s, sl2[ce[s]], "cap")
  \* dead-ok: the slot stays as it is in `mutant-take-no-exchange` only (partition.c, preds[].exchange (NULL))
  /\ sl2' = IF Mutant = "take_no_exchange" THEN sl2 ELSE [sl2 EXCEPT ![ce[s]] = Nil]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, pver, clean, ce, stale,
                 done, alone, rework, kept>>

\* partition_Num_kept_preds.load () >= PARTITION_PRED_MAX_KEPT: unpack for itself, nothing to return
S_cap(s) ==
  /\ pc[s] = "cap"
  /\ pc' = [pc EXCEPT ![s] = IF kept >= MaxKept THEN "unlock" ELSE "unpack"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

S_unpack(s) ==
  /\ pc[s] = "unpack"
  /\ uaf' = (uaf \/ ~alive[ce[s]])
  /\ rework' = (rework \/ (alone = s /\ done[ce[s]]))
  /\ \E x \in Preds : pst[x] = "free"
  /\ LET p == CHOOSE x \in Preds : pst[x] = "free" IN
       /\ pst' = [pst EXCEPT ![p] = "own"]
       /\ pver' = [pver EXCEPT ![p] = ever[ce[s]]]
       /\ clean' = [clean EXCEPT ![p] = TRUE]
       /\ cp' = [cp EXCEPT ![s] = p]
  /\ kept' = kept + 1
  /\ pt' = [pt EXCEPT ![s] = tid[s]] /\ UNCHANGED tid
  /\ pc' = [pc EXCEPT ![s] = "use"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, ce, stale, dirty,
                 done, alone>>

\* fault: malloc of the PARTITION_PRED or the unpack fails; the context is cleared without a pred
S_unpack_err(s) ==
  /\ pc[s] = "unpack"
  /\ pc' = [pc EXCEPT ![s] = "unlock"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

\* evaluation, an error or interrupt in it included: both go on to the clear
S_use(s) ==
  /\ pc[s] = "use"
  /\ stale' = (stale \/ (tid[s] = pt[s] /\ pver[cp[s]] # defver))
  /\ clean' = [clean EXCEPT ![cp[s]] = FALSE]
  /\ pc' = [pc EXCEPT ![s] = "hold"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, ce, cp,
                 uaf, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

\* a stored function that the evaluation of a row calls has its transaction aborted (need_to_abort_tran ()): all locks go,
\* and the transaction gets a new id
S_abort(s) ==
  /\ pc[s] \in {"use", "hold"} /\ tid[s] < MaxAbort
  /\ isl' = isl \ {s}
  /\ tid' = [tid EXCEPT ![s] = tid[s] + 1]
  /\ alone' = IF alone = s THEN Nil ELSE alone
  /\ done' = [done EXCEPT ![ce[s]] = FALSE]  \* the pred of this context is lost for the entry
  /\ UNCHANGED <<pc, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, rework, kept, pt>>

\* a later statement of the function locks the class again
S_relock(s) ==
  /\ pc[s] \in {"use", "hold"} /\ s \notin isl /\ ~xl
  /\ isl' = isl \cup {s}
  /\ alone' = Nil
  /\ UNCHANGED <<pc, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

\* is_entry_kept
Kept(s) ==
  CASE Mutant = "no_abort_guard" -> TRUE
    [] Mutant = "lock_only" -> s \in isl
    [] Mutant = "trid_only" -> tid[s] = pt[s]
    [] OTHER -> tid[s] = pt[s] /\ s \in isl
S_ret(s) ==
  /\ pc[s] = "hold"
  /\ pc' = [pc EXCEPT ![s] = IF Kept(s) THEN "clear" ELSE "clearg"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

\* the entry may be gone: clear and free, no slot is touched
S_clearg(s) ==
  /\ pc[s] = "clearg"
  /\ clean' = [clean EXCEPT ![cp[s]] = TRUE]
  /\ pc' = [pc EXCEPT ![s] = "freeg"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt
S_freeg(s) ==
  /\ pc[s] = "freeg"
  /\ pst' = IF Mutant = "no_gone_free" THEN pst ELSE [pst EXCEPT ![cp[s]] = "free"]
  /\ kept' = kept - 1
  /\ cp' = [cp EXCEPT ![s] = Nil] /\ ce' = [ce EXCEPT ![s] = Nil]
  /\ pc' = [pc EXCEPT ![s] = "unlock"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pver, clean,
                 uaf, stale, dirty, done, alone, rework>> /\ UNCHANGED tid /\ UNCHANGED pt

S_clear(s) ==
  /\ pc[s] = "clear"
  /\ clean' = IF Mutant = "no_clear" THEN clean ELSE [clean EXCEPT ![cp[s]] = TRUE]
  /\ isl' = IF Mutant = "early_unlock" THEN isl \ {s} ELSE isl
  /\ pc' = [pc EXCEPT ![s] = IF Mutant = "never_return" THEN "free" ELSE "put1"]
  /\ UNCHANGED <<xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

S_put1(s) ==
  /\ pc[s] = "put1"
  /\ uaf' = (uaf \/ ~alive[ce[s]])
  /\ IF sl1[ce[s]] = Nil \/ Mutant = "put_store"
       THEN /\ sl1' = [sl1 EXCEPT ![ce[s]] = cp[s]]
            /\ pst' = [pst EXCEPT ![cp[s]] = "slot"]
            /\ cp' = [cp EXCEPT ![s] = Nil]
            /\ done' = [done EXCEPT ![ce[s]] = TRUE]
            /\ pc' = [pc EXCEPT ![s] = "unlock"]
       ELSE /\ pc' = [pc EXCEPT ![s] = "put2"]
            /\ UNCHANGED <<sl1, pst, cp, done>>
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl2, pver, clean, ce,
                 stale, dirty, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

S_put2(s) ==
  /\ pc[s] = "put2"
  /\ uaf' = (uaf \/ ~alive[ce[s]])
  /\ IF sl2[ce[s]] = Nil
       THEN /\ sl2' = [sl2 EXCEPT ![ce[s]] = cp[s]]
            /\ pst' = [pst EXCEPT ![cp[s]] = "slot"]
            /\ cp' = [cp EXCEPT ![s] = Nil]
            /\ done' = [done EXCEPT ![ce[s]] = TRUE]
            /\ pc' = [pc EXCEPT ![s] = "unlock"]
       ELSE /\ pc' = [pc EXCEPT ![s] = "free"]
            /\ UNCHANGED <<sl2, pst, cp, done>>
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, pver, clean, ce,
                 stale, dirty, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

S_free(s) ==
  /\ pc[s] = "free"
  /\ pst' = IF Mutant = "no_overflow_free" THEN pst ELSE [pst EXCEPT ![cp[s]] = "free"]
  /\ kept' = IF Mutant = "no_uncount" THEN kept ELSE kept - 1
  /\ cp' = [cp EXCEPT ![s] = Nil]
  \* the contexts whose puts filled the slots have set done
  \* dead-ok: only `mutant-develop-never-return` comes here without a put (partition.c, the loop over pred_slots)
  /\ done' = IF Mutant = "never_return" THEN [done EXCEPT ![ce[s]] = TRUE] ELSE done
  /\ pc' = [pc EXCEPT ![s] = "unlock"]
  /\ UNCHANGED <<isl, xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pver, clean, ce,
                 uaf, stale, dirty, alone, rework>> /\ UNCHANGED tid /\ UNCHANGED pt

S_unlock(s) ==
  /\ pc[s] = "unlock"
  /\ isl' = isl \ {s}
  /\ alone' = IF alone = s THEN Nil ELSE alone
  /\ ce' = [ce EXCEPT ![s] = Nil]
  /\ pc' = [pc EXCEPT ![s] = "lock"]
  /\ UNCHANGED <<xl, cs, dpc, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, cp,
                 uaf, stale, dirty, done, rework, kept>>
  /\ tid' = [tid EXCEPT ![s] = 0] /\ pt' = [pt EXCEPT ![s] = 0]  \* a new transaction: only differences count

(* ---- the DDL ---- *)
D_lock ==
  /\ dpc = "lock" /\ nddl < MaxDdl /\ isl = {}
  /\ xl' = TRUE /\ nddl' = nddl + 1
  /\ dpc' = "change"
  /\ UNCHANGED <<pc, isl, cs, de, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

\* the class record is updated; or it is updated and rolled back
D_change ==
  /\ dpc = "change"
  /\ defver' \in {defver, defver + 1}
  /\ dpc' = "rem"
  /\ UNCHANGED <<pc, isl, xl, cs, de, nddl, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

D_rem ==
  /\ dpc = "rem"
  /\ cs' = TRUE
  /\ IF ht = Nil \/ Mutant = "no_decache"
       THEN dpc' = "out" /\ UNCHANGED de /\ UNCHANGED ht
       ELSE /\ de' = ht /\ ht' = Nil
            /\ dpc' = IF Mutant = "no_slot_free" THEN "fe" ELSE "f1"
  /\ UNCHANGED <<pc, isl, xl, nddl, defver, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

D_f1 ==
  /\ dpc = "f1"
  /\ pst' = IF sl1[de] = Nil THEN pst ELSE [pst EXCEPT ![sl1[de]] = "free"]
  /\ sl1' = [sl1 EXCEPT ![de] = Nil]
  /\ kept' = IF sl1[de] = Nil THEN kept ELSE kept - 1
  /\ dpc' = "f2"
  /\ UNCHANGED <<pc, isl, xl, cs, de, nddl, defver, ht, alive, ever, sl2, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework>> /\ UNCHANGED tid /\ UNCHANGED pt

D_f2 ==
  /\ dpc = "f2"
  /\ pst' = IF sl2[de] = Nil THEN pst ELSE [pst EXCEPT ![sl2[de]] = "free"]
  /\ sl2' = [sl2 EXCEPT ![de] = Nil]
  /\ kept' = IF sl2[de] = Nil THEN kept ELSE kept - 1
  /\ dpc' = "fe"
  /\ UNCHANGED <<pc, isl, xl, cs, de, nddl, defver, ht, alive, ever, sl1, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework>> /\ UNCHANGED tid /\ UNCHANGED pt

D_fe ==
  /\ dpc = "fe"
  /\ alive' = [alive EXCEPT ![de] = FALSE]
  /\ de' = Nil
  /\ dpc' = "out"
  /\ UNCHANGED <<pc, isl, xl, cs, nddl, defver, ht, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

D_out ==
  /\ dpc = "out"
  /\ cs' = FALSE
  /\ dpc' = "unlock"
  /\ UNCHANGED <<pc, isl, xl, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

D_unlock ==
  /\ dpc = "unlock"
  /\ xl' = FALSE
  /\ dpc' = "lock"
  /\ UNCHANGED <<pc, isl, cs, de, nddl, defver, ht, alive, ever, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, done, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

StmtStep(s) ==
  \/ S_lock(s) \/ S_nolock(s) \/ S_lookup(s) \/ S_check(s) \/ S_own(s) \/ S_cap(s) \/ S_load(s) \/ S_take1(s) \/ S_take2(s) \/ S_unpack(s)
  \/ S_unpack_err(s) \/ S_use(s) \/ S_clear(s) \/ S_put1(s) \/ S_put2(s) \/ S_free(s) \/ S_unlock(s)
  \/ S_abort(s) \/ S_relock(s) \/ S_ret(s) \/ S_clearg(s) \/ S_freeg(s)
DdlStep == D_lock \/ D_change \/ D_rem \/ D_f1 \/ D_f2 \/ D_fe \/ D_out \/ D_unlock
Next == (\E s \in Stmts : StmtStep(s)) \/ DdlStep
Spec == Init /\ [][Next]_vars

(* ---- claims ---- *)
OneUser == \A s \in Stmts : cp[s] # Nil =>          \* C1
             /\ \A t \in Stmts : t # s => cp[t] # cp[s]
             /\ \A e \in Entries : sl1[e] # cp[s] /\ sl2[e] # cp[s]
NoFreedEntry == ~uaf                                \* C2
NewDefinition == ~stale                             \* C3
NoOldValues == ~dirty                               \* C4
NoLeak == \A p \in Preds :                          \* C5
            /\ pst[p] = "own" => \E s \in Stmts : cp[s] = p
            /\ pst[p] = "slot" => \E e \in Entries : alive[e] /\ (sl1[e] = p \/ sl2[e] = p)
NoRework == ~rework                                 \* C6
Counted == kept = Cardinality({p \in Preds : pst[p] # "free"})  \* C7

(* ---- inductive invariant ---- *)
LockedPc == {"take1", "take2", "cap", "unpack", "use", "hold", "clear", "put1", "put2", "free"}
GonePc == {"clearg", "freeg"}
Gone(s) == pc[s] \in {"use", "hold"} \cup GonePc /\ tid[s] # pt[s]   \* aborted since the take
SPc == {"lock", "lookup", "check", "own", "load", "cap", "take1", "take2", "unpack", "use", "hold", "clear", "clearg", "freeg", "put1", "put2", "free", "unlock"}
DPc == {"lock", "change", "rem", "f1", "f2", "fe", "out", "unlock"}
TypeOK ==
  /\ pc \in [Stmts -> SPc] /\ isl \in SUBSET Stmts /\ xl \in BOOLEAN /\ cs \in BOOLEAN
  /\ dpc \in DPc /\ de \in Entries \cup {Nil} /\ nddl \in Nat /\ defver \in Nat
  /\ ht \in Entries \cup {Nil} /\ alive \in [Entries -> BOOLEAN] /\ ever \in [Entries -> Nat]
  /\ sl1 \in [Entries -> Preds \cup {Nil}] /\ sl2 \in [Entries -> Preds \cup {Nil}]
  /\ pst \in [Preds -> {"free", "own", "slot"}] /\ pver \in [Preds -> Nat] /\ clean \in [Preds -> BOOLEAN]
  /\ ce \in [Stmts -> Entries \cup {Nil}] /\ cp \in [Stmts -> Preds \cup {Nil}]
  /\ uaf \in BOOLEAN /\ stale \in BOOLEAN /\ dirty \in BOOLEAN
  /\ done \in [Entries -> BOOLEAN] /\ alone \in Stmts \cup {Nil} /\ rework \in BOOLEAN /\ kept \in Nat
  /\ tid \in [Stmts -> Nat] /\ pt \in [Stmts -> Nat]
Holding == {"use", "hold", "clear", "put1", "put2", "free"} \cup GonePc
InvTran == \A s \in Stmts : pt[s] <= tid[s] /\ (pc[s] \in GonePc => tid[s] # pt[s])
             /\ (pc[s] \in {"clear", "put1", "put2", "free"} => tid[s] = pt[s])
InvLock == /\ xl <=> dpc # "lock"
           /\ xl => isl = {}
           /\ \A s \in Stmts : s \in isl => pc[s] \notin {"lock", "own"}
           /\ \A s \in Stmts : pc[s] \in LockedPc \cup {"load"} /\ ~Gone(s) => s \in isl
InvCsect == cs <=> dpc \in {"f1", "f2", "fe", "out"}
InvEntry == /\ ht # Nil => alive[ht]
            /\ de # Nil <=> dpc \in {"f1", "f2", "fe"}
            /\ de # Nil => alive[de] /\ ht = Nil
            /\ \A e \in Entries : alive[e] => e = ht \/ e = de
            /\ dpc \in {"out", "unlock"} => ht = Nil
InvCtx == \A s \in Stmts :
            /\ pc[s] \in LockedPc \cup GonePc \cup {"check"} => ce[s] # Nil
            /\ pc[s] \in {"lock", "lookup", "load"} => ce[s] = Nil
            /\ ce[s] # Nil /\ s \in isl /\ ~Gone(s) => ce[s] = ht
            /\ cp[s] # Nil <=> pc[s] \in Holding
            /\ cp[s] # Nil => pst[cp[s]] = "own" /\ (Gone(s) \/ pver[cp[s]] = ever[ce[s]])
            /\ pc[s] \in {"use", "put1", "put2", "free", "freeg"} => clean[cp[s]]
InvSlot == \A e \in Entries :
             /\ ~alive[e] => sl1[e] = Nil /\ sl2[e] = Nil
             /\ dpc \in {"f2", "fe"} /\ e = de => sl1[e] = Nil
             /\ dpc = "fe" /\ e = de => sl2[e] = Nil
             /\ sl1[e] # Nil => sl1[e] # sl2[e]
             /\ sl1[e] # Nil => pst[sl1[e]] = "slot" /\ clean[sl1[e]] /\ pver[sl1[e]] = ever[e]
             /\ sl2[e] # Nil => pst[sl2[e]] = "slot" /\ clean[sl2[e]] /\ pver[sl2[e]] = ever[e]
InvVersion == ht # Nil /\ dpc # "rem" => ever[ht] = defver
InvAlone == /\ alone # Nil => isl = {alone}
            /\ \A s \in Stmts : alone = s /\ pc[s] = "take2" => sl1[ce[s]] = Nil
            /\ \A s \in Stmts : alone = s /\ pc[s] \in {"cap", "unpack"} => sl1[ce[s]] = Nil /\ sl2[ce[s]] = Nil
InvDone == ht # Nil => (done[ht] /\ sl1[ht] = Nil /\ sl2[ht] = Nil
                          => \E s \in Stmts : pc[s] \in {"use", "hold", "clear", "put1", "put2"} /\ ~Gone(s))
IndInv ==
  /\ TypeOK
  /\ InvTran
  /\ InvLock
  /\ InvCsect
  /\ InvEntry
  /\ InvCtx
  /\ InvSlot
  /\ InvVersion
  /\ InvAlone
  /\ InvDone
  /\ OneUser
  /\ NoFreedEntry
  /\ NewDefinition
  /\ NoOldValues
  /\ NoLeak
  /\ NoRework
  /\ Counted

(* ---- outcomes that must be reachable ---- *)
NotReused == \A s \in Stmts : ~(pc[s] = "use" /\ \E e \in Entries : done[e] /\ ce[s] = e /\ alone = s)
NotOverflow == \A s \in Stmts : pc[s] # "free"
NotBothSlots == \A e \in Entries : ~(sl1[e] # Nil /\ sl2[e] # Nil)
NotFreedWithSlots == ~(dpc = "f1" /\ sl1[de] # Nil /\ sl2[de] # Nil)
NotUnlockedOwn == \A s \in Stmts : ~(pc[s] = "own" /\ ce[s] # Nil /\ ~alive[ce[s]])
NotCapped == \A s \in Stmts : ~(pc[s] = "cap" /\ kept >= MaxKept)
NotGoneRelocked == \A s \in Stmts : ~(pc[s] = "clearg" /\ s \in isl /\ ht # Nil /\ ce[s] = ht /\ ever[ht] # pver[cp[s]])
NotGoneFreedEntry == \A s \in Stmts : ~(pc[s] = "clearg" /\ ~alive[ce[s]])
NotSecondDefinition == \A s \in Stmts : ~(pc[s] = "use" /\ defver = 1 /\ nddl = 1)

CInit == /\ Stmts = {"s1", "s2", "s3"} /\ Entries = {"e1", "e2"} /\ Preds = {"p1", "p2", "p3", "p4", "p5"}
         /\ Mutant = "none" /\ MaxDdl \in Nat /\ MaxKept \in Nat /\ MaxAbort \in Nat
=============================================================================
