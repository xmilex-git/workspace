----------------------- MODULE ExprBatchRtfClassify -----------------------
(* PR #8863 (HEAD 5fa02e7204) review model of expr_batch Blocked Bloom RTF
   key classification and chunk evaluation:
     - hjoin_find_rtf_target_stage (src/query/query_hash_join.c:949-1037)
     - eb_build_slot_map           (src/query/expr_batch.c:1204)
     - eb_build_rtf_leaf           (src/query/expr_batch.c:2325-2557)
     - eb_rtf_kid                  (src/query/expr_batch.c:5429-5475)

   When FixCheckOwner = FALSE (HEAD 5fa02e7204), eb_build_rtf_leaf treats any
   probe key missing from b->slots as EB_RTF_KEY_OUTER_VAL without checking
   whether the key belongs to an outer stage or to target->val_list (e.g.,
   local TYPE_OID, TYPE_SHARED_ATTR_ID, TYPE_CLASS_ATTR_ID, TYPE_CLASSOID).
   In a composite join key with at least one regular TYPE_ATTR_ID column
   (local_keys >= 1), the RTF installs into the batch plan; eb_rtf_kid then
   reads the undecoded target->val_list slot (NULL/stale) once per chunk and
   drops every matching row (violates NoFalseDrop).

   When FixCheckOwner = TRUE (candidate fix), eb_build_rtf_leaf accepts
   EB_RTF_KEY_OUTER_VAL only when keyOwner[k] = "outer" and falls back to the
   row path otherwise, restoring NoFalseDrop while keeping valid outer-stage
   composite RTF pushdown on the batch path. *)

EXTENDS Integers, FiniteSets

CONSTANTS NKeys, FixCheckOwner, Mutant

\* apalache-type: NKeys Int
\* apalache-type: FixCheckOwner Bool
\* apalache-type: Mutant Str
\* apalache-type: pc Str
\* apalache-type: keyOwner Int -> Str
\* apalache-type: keyKind Int -> Str
\* apalache-type: keyClass Int -> Str
\* apalache-type: idx Int
\* apalache-type: ok Bool
\* apalache-type: localKeys Int
\* apalache-type: installed Str
\* apalache-type: falseDrop Bool

VARIABLES pc, keyOwner, keyKind, keyClass, idx, ok, localKeys, installed, falseDrop

vars == <<pc, keyOwner, keyKind, keyClass, idx, ok, localKeys, installed, falseDrop>>

Keys == 1..NKeys

CInit ==
  /\ NKeys = 2
  /\ FixCheckOwner = TRUE
  /\ Mutant = "none"

TypeOK ==
  /\ pc \in {"Init", "Classify", "Install", "Eval", "Done"}
  /\ keyOwner \in [Keys -> {"local", "outer"}]
  /\ keyKind \in [Keys -> {"attr_id", "non_attr", "outer_val"}]
  /\ keyClass \in [Keys -> {"NONE", "LOCAL_SLOT", "OUTER_VAL", "REJECT"}]
  /\ idx \in 1..(NKeys + 1)
  /\ ok \in BOOLEAN
  /\ localKeys \in 0..NKeys
  /\ installed \in {"none", "batch", "row"}
  /\ falseDrop \in BOOLEAN

Init ==
  /\ pc = "Init"
  /\ keyOwner = [k \in Keys |-> "local"]
  /\ keyKind = [k \in Keys |-> "attr_id"]
  /\ keyClass = [k \in Keys |-> "NONE"]
  /\ idx = 1
  /\ ok = TRUE
  /\ localKeys = 0
  /\ installed = "none"
  /\ falseDrop = FALSE

(* hjoin_find_rtf_target_stage chooses target stage for a valid RTF entry:
   at least one key belongs to target (keyOwner[k] = "local"); local keys are
   either TYPE_ATTR_ID ("attr_id") or non-TYPE_ATTR_ID ("non_attr": TYPE_OID,
   TYPE_SHARED_ATTR_ID, TYPE_CLASS_ATTR_ID, TYPE_CLASSOID); outer keys have
   keyKind = "outer_val". *)
AttachRtf ==
  /\ pc = "Init"
  /\ \E own \in [Keys -> {"local", "outer"}],
        knd \in [Keys -> {"attr_id", "non_attr", "outer_val"}] :
       /\ \E k \in Keys : own[k] = "local"
       /\ \A k \in Keys :
            (own[k] = "local" => knd[k] \in {"attr_id", "non_attr"})
            /\ (own[k] = "outer" => knd[k] = "outer_val")
       /\ keyOwner' = own
       /\ keyKind' = knd
  /\ keyClass' = [k \in Keys |-> "NONE"]
  /\ idx' = 1
  /\ ok' = TRUE
  /\ localKeys' = 0
  /\ installed' = "none"
  /\ falseDrop' = FALSE
  /\ pc' = "Classify"

(* eb_build_rtf_leaf key classification loop (expr_batch.c:2349-2547).
   eb_build_slot_map registers only local TYPE_ATTR_ID columns in b->slots. *)
ClassifyKey ==
  /\ pc = "Classify"
  /\ idx <= NKeys
  /\ LET k == idx
         inSlotMap == (keyOwner[k] = "local" /\ keyKind[k] = "attr_id")
         checkOwner == FixCheckOwner /\ (Mutant # "ignore_owner")
     IN IF inSlotMap
        THEN /\ keyClass' = [keyClass EXCEPT ![k] = "LOCAL_SLOT"]
             /\ localKeys' = localKeys + 1
             /\ ok' = ok
        ELSE IF (~checkOwner) \/ (keyOwner[k] = "outer")
             THEN /\ keyClass' = [keyClass EXCEPT ![k] = "OUTER_VAL"]
                  /\ localKeys' = localKeys
                  /\ ok' = ok
             ELSE /\ keyClass' = [keyClass EXCEPT ![k] = "REJECT"]
                  /\ localKeys' = localKeys
                  /\ ok' = FALSE
  /\ idx' = idx + 1
  /\ pc' = IF idx = NKeys THEN "Install" ELSE "Classify"
  /\ UNCHANGED <<keyOwner, keyKind, installed, falseDrop>>

(* eb_build_rtf_leaf install decision (expr_batch.c:2548):
   installs in batch plan iff ok /\ local_keys > 0; otherwise falls back to
   row path (hjoin_rtf_list_pass_row). *)
InstallDecision ==
  /\ pc = "Install"
  /\ IF ok /\ localKeys > 0 /\ Mutant # "force_row_only"
     THEN installed' = "batch"
     ELSE installed' = "row"
  /\ pc' = "Eval"
  /\ UNCHANGED <<keyOwner, keyKind, keyClass, idx, ok, localKeys, falseDrop>>

(* Evaluate a matching probe row (every key equals a build key):
   - row path decodes all local val_list attributes before hashing -> always passes.
   - batch path (eb_rtf_kid, expr_batch.c:5449-5472) reads OUTER_VAL keys from
     val_list BEFORE decoding the chunk's rows; any key with keyClass = "OUTER_VAL"
     and keyOwner = "local" reads NULL/stale -> drops the matching row! *)
EvalMatchingRow ==
  /\ pc = "Eval"
  /\ IF installed = "batch"
        /\ \E k \in Keys : keyClass[k] = "OUTER_VAL" /\ keyOwner[k] = "local"
     THEN falseDrop' = TRUE
     ELSE falseDrop' = FALSE
  /\ pc' = IF Mutant = "stall_eval" THEN "Eval" ELSE "Done"
  /\ UNCHANGED <<keyOwner, keyKind, keyClass, idx, ok, localKeys, installed>>

DoneStutter ==
  /\ pc = "Done"
  /\ UNCHANGED vars

Next ==
  \/ AttachRtf
  \/ ClassifyKey
  \/ InstallDecision
  \/ EvalMatchingRow
  \/ DoneStutter

Spec == Init /\ [][Next]_vars /\ WF_vars(AttachRtf \/ ClassifyKey \/ InstallDecision \/ EvalMatchingRow)

(* Claims *)
NoFalseDrop == ~falseDrop

SafeInstall ==
  installed = "batch" =>
    \A k \in Keys : keyClass[k] = "OUTER_VAL" => keyOwner[k] = "outer"

AlwaysFinishes == <>(pc = "Done")

(* Witnesses *)
WitnessOuterCompositeBatched ==
  ~(pc = "Done" /\ installed = "batch" /\ (\E k \in Keys : keyOwner[k] = "outer") /\ ~falseDrop)

WitnessLocalNonAttrFallback ==
  ~(pc = "Done" /\ installed = "row" /\ (\E k \in Keys : keyKind[k] = "non_attr") /\ ~falseDrop)

(* Inductive invariant for Apalache (when FixCheckOwner = TRUE /\ Mutant = "none") *)
IndInv ==
  /\ TypeOK
  /\ ~falseDrop
  /\ (pc # "Init" =>
       /\ \E k \in Keys : keyOwner[k] = "local"
       /\ \A k \in Keys :
            (keyOwner[k] = "local" => keyKind[k] \in {"attr_id", "non_attr"})
            /\ (keyOwner[k] = "outer" => keyKind[k] = "outer_val"))
  /\ (pc = "Init" => idx = 1 /\ ok = TRUE /\ localKeys = 0 /\ installed = "none" /\ \A k \in Keys : keyClass[k] = "NONE")
  /\ (pc = "Classify" =>
       /\ idx \in 1..NKeys
       /\ localKeys <= idx - 1
       /\ installed = "none"
       /\ \A k \in Keys :
            IF k < idx
            THEN /\ keyClass[k] # "NONE"
                 /\ (keyClass[k] = "OUTER_VAL" => keyOwner[k] = "outer")
                 /\ (keyClass[k] = "REJECT" => ~ok)
            ELSE keyClass[k] = "NONE")
  /\ (pc \in {"Install", "Eval", "Done"} =>
       /\ idx = NKeys + 1
       /\ \A k \in Keys :
            /\ keyClass[k] # "NONE"
            /\ (keyClass[k] = "OUTER_VAL" => keyOwner[k] = "outer")
            /\ (keyClass[k] = "REJECT" => ~ok))
  /\ (pc = "Install" => installed = "none")
  /\ (pc \in {"Eval", "Done"} => installed \in {"batch", "row"} /\ SafeInstall)
=============================================================================
