---------------------------- MODULE ShareGroupSettle ----------------------------
(* Share-group lifecycle of view references in a query (PR #8440 review, commit 14b4f25b52).
   Models:
     1. mq_share_view_refs        (view_transform.c:17162) : collect refs into one group
     2. mq_rewrite_vclass_spec_as_derived (6449) & mq_translate_local (10037) : expand/merge refs
     3. mq_share_settle_groups    (view_transform.c:10038) : pre-opt settle after translation
     4. mq_copypush_sargable_terms (query_rewrite_select.c:127) : predicate pushdown drops a member
     5. do_check_subquery_cache -> do_prepare_subquery (execute_statement.c:4082, 16525)
     6. mq_share_settle_groups / mq_share_narrow_cols / mq_share_mark_pre (16525, 29543, 17337..17556)
     7. pt_generate_shared_view_body / pt_set_aptr (xasl_generation.c:29279, 18290) & fetch *)
EXTENDS Naturals, FiniteSets

CONSTANTS NM, NC, Mutant

\* apalache-type: NM Int
\* apalache-type: NC Int
\* apalache-type: Mutant Str
\* apalache-type: phase Str
\* apalache-type: inSubq Int -> Bool
\* apalache-type: readCols Int -> Set(Int)
\* apalache-type: rewritten Int -> Bool
\* apalache-type: inGroup Int -> Bool
\* apalache-type: hasDerived Int -> Bool
\* apalache-type: pushed Int -> Bool
\* apalache-type: attrKind Int -> Str
\* apalache-type: attrCols Int -> Set(Int)
\* apalache-type: sharedFlag Int -> Bool
\* apalache-type: groupAttrs Set(Int)
\* apalache-type: subqSettled Bool
\* apalache-type: donor Int
\* apalache-type: badNarrow Bool
\* apalache-type: slotMismatch Bool

VARIABLES phase, inSubq, readCols, rewritten, inGroup, hasDerived, pushed,
  attrKind, attrCols, sharedFlag, groupAttrs, subqSettled, donor, badNarrow, slotMismatch

vars == <<phase, inSubq, readCols, rewritten, inGroup, hasDerived, pushed,
          attrKind, attrCols, sharedFlag, groupAttrs, subqSettled, donor, badNarrow, slotMismatch>>

M == 1..NM
C == 1..NC

HasQCacheBug   == Mutant \in {"head", "qcache_subq"}
HasSentinelBug == Mutant \in {"head", "sentinel_narrow"}
ClearOnDrop    == Mutant # "no_clear_flag"
NarrowOnDrop   == Mutant # "no_narrow_drop"

MinSet(S) == CHOOSE x \in S : \A y \in S : x <= y

NarrowAttrs(m, targetCols) ==
  IF targetCols = {} /\ HasSentinelBug /\ attrKind[m] = "sentinel"
  THEN attrCols[m]
  ELSE IF attrKind[m] = "sentinel" THEN {} ELSE attrCols[m] \cap targetCols

NarrowKind(targetCols) == IF targetCols = {} THEN "sentinel" ELSE "names"

Init ==
  /\ NM >= 2 /\ NC >= 1
  /\ phase = "init"
  /\ inSubq \in [M -> BOOLEAN]
  /\ readCols \in [M -> SUBSET C]
  /\ rewritten = [m \in M |-> FALSE]
  /\ inGroup = [m \in M |-> FALSE]
  /\ hasDerived = [m \in M |-> FALSE]
  /\ pushed = [m \in M |-> FALSE]
  /\ attrKind = [m \in M |-> "none"]
  /\ attrCols = [m \in M |-> {}]
  /\ sharedFlag = [m \in M |-> FALSE]
  /\ groupAttrs = {}
  /\ subqSettled = FALSE
  /\ donor = 0
  /\ badNarrow = FALSE
  /\ slotMismatch = FALSE

Collect ==
  /\ phase = "init"
  /\ groupAttrs' = UNION {readCols[m] : m \in M}
  /\ inGroup' = [m \in M |-> TRUE]
  /\ phase' = "collected"
  /\ UNCHANGED <<inSubq, readCols, rewritten, hasDerived, pushed,
               attrKind, attrCols, sharedFlag, subqSettled, donor, badNarrow, slotMismatch>>

RewriteDerived(m) ==
  /\ phase = "collected" /\ ~rewritten[m]
  /\ rewritten' = [rewritten EXCEPT ![m] = TRUE]
  /\ hasDerived' = [hasDerived EXCEPT ![m] = TRUE]
  /\ attrKind' = [attrKind EXCEPT ![m] = IF groupAttrs = {} THEN "sentinel" ELSE "names"]
  /\ attrCols' = [attrCols EXCEPT ![m] = groupAttrs]
  /\ UNCHANGED <<phase, inSubq, readCols, inGroup, pushed,
               sharedFlag, groupAttrs, subqSettled, donor, badNarrow, slotMismatch>>

RewriteMerged(m) ==
  /\ phase = "collected" /\ ~rewritten[m]
  /\ rewritten' = [rewritten EXCEPT ![m] = TRUE]
  /\ inGroup' = [inGroup EXCEPT ![m] = FALSE]
  /\ hasDerived' = [hasDerived EXCEPT ![m] = FALSE]
  /\ attrKind' = [attrKind EXCEPT ![m] = "none"]
  /\ attrCols' = [attrCols EXCEPT ![m] = {}]
  /\ UNCHANGED <<phase, inSubq, readCols, pushed,
               sharedFlag, groupAttrs, subqSettled, donor, badNarrow, slotMismatch>>

FinishRewrite ==
  /\ phase = "collected" /\ \A m \in M : rewritten[m]
  /\ phase' = "pre_opt"
  /\ UNCHANGED <<inSubq, readCols, rewritten, inGroup, hasDerived, pushed,
               attrKind, attrCols, sharedFlag, groupAttrs, subqSettled, donor, badNarrow, slotMismatch>>

\* Shared settlement step over slice S \subseteq M (used by SettlePreOpt, SubqSettle, SettleMain)
ApplySettle(S, nextPhase) ==
  LET active == {m \in S : inGroup[m] /\ hasDerived[m] /\ ~pushed[m]}
      kept == UNION {readCols[m] : m \in active}
      drop(m) == m \in S /\ inGroup[m] /\ m \notin active
  IN /\ IF Cardinality(active) < 2
        THEN /\ inGroup' = [m \in M |-> IF m \in S THEN FALSE ELSE inGroup[m]]
             /\ donor' = IF S = M THEN 0 ELSE donor
             /\ sharedFlag' = [m \in M |-> IF (m \in active \/ drop(m)) /\ ClearOnDrop THEN FALSE ELSE sharedFlag[m]]
             /\ attrCols' = [m \in M |->
                  IF (m \in active \/ drop(m)) /\ hasDerived[m] /\ NarrowOnDrop
                  THEN NarrowAttrs(m, readCols[m]) ELSE attrCols[m]]
             /\ attrKind' = [m \in M |->
                  IF (m \in active \/ drop(m)) /\ hasDerived[m] /\ NarrowOnDrop
                  THEN NarrowKind(readCols[m]) ELSE attrKind[m]]
             /\ badNarrow' = (badNarrow \/ (HasSentinelBug /\ \E m \in M :
                  (m \in active \/ drop(m)) /\ hasDerived[m] /\ attrKind[m] = "sentinel"))
        ELSE /\ inGroup' = [m \in M |-> IF m \in active THEN TRUE ELSE IF m \in S THEN FALSE ELSE inGroup[m]]
             /\ donor' = MinSet(active)
             /\ sharedFlag' = [m \in M |->
                  IF m \in active THEN TRUE ELSE IF drop(m) /\ ClearOnDrop THEN FALSE ELSE sharedFlag[m]]
             /\ attrCols' = [m \in M |->
                  IF m \in active THEN NarrowAttrs(m, kept)
                  ELSE IF drop(m) /\ hasDerived[m] /\ NarrowOnDrop THEN NarrowAttrs(m, readCols[m])
                  ELSE attrCols[m]]
             /\ attrKind' = [m \in M |->
                  IF m \in active THEN NarrowKind(kept)
                  ELSE IF drop(m) /\ hasDerived[m] /\ NarrowOnDrop THEN NarrowKind(readCols[m])
                  ELSE attrKind[m]]
             /\ badNarrow' = (badNarrow \/ (HasSentinelBug /\ \E m \in active : attrKind[m] = "sentinel"))
     /\ phase' = nextPhase

\* Step 3: mq_share_settle_groups at view_transform.c:10038 (before mq_rewrite)
SettlePreOpt ==
  /\ phase = "pre_opt"
  /\ ApplySettle(M, "opt")
  /\ UNCHANGED <<inSubq, readCols, rewritten, hasDerived, pushed, groupAttrs, subqSettled, slotMismatch>>

\* Step 4: query_rewrite_select.c:127 predicate pushdown sets share_pushed = true
PushPred(m) ==
  /\ phase = "opt" /\ inGroup[m] /\ hasDerived[m] /\ ~pushed[m]
  /\ pushed' = [pushed EXCEPT ![m] = TRUE]
  /\ UNCHANGED <<phase, inSubq, readCols, rewritten, inGroup, hasDerived,
               attrKind, attrCols, sharedFlag, groupAttrs, subqSettled, donor, badNarrow, slotMismatch>>

FinishOpt ==
  /\ phase = "opt"
  /\ phase' = "subq"
  /\ UNCHANGED <<inSubq, readCols, rewritten, inGroup, hasDerived, pushed,
               attrKind, attrCols, sharedFlag, groupAttrs, subqSettled, donor, badNarrow, slotMismatch>>

\* Step 5: do_check_subquery_cache -> do_prepare_subquery -> mq_share_settle_groups(subq)
SubqSettle ==
  /\ phase = "subq" /\ ~subqSettled
  /\ LET sMembers == {m \in M : inSubq[m] /\ inGroup[m]}
     IN IF ~HasQCacheBug \/ sMembers = {}
        THEN /\ phase' = "pre_settle"
             /\ UNCHANGED <<inGroup, sharedFlag, attrCols, attrKind, badNarrow, donor>>
        ELSE ApplySettle(sMembers, "pre_settle")
  /\ subqSettled' = TRUE
  /\ UNCHANGED <<inSubq, readCols, rewritten, hasDerived, pushed, groupAttrs, slotMismatch>>

\* Step 6: mq_share_settle_groups(Q0) at execute_statement.c:16525 / xasl_generation.c:29543
SettleMain ==
  /\ phase = "pre_settle"
  /\ ApplySettle(M, "settled")
  /\ UNCHANGED <<inSubq, readCols, rewritten, hasDerived, pushed, groupAttrs, subqSettled, slotMismatch>>

\* Step 7: pt_generate_shared_view_body & XASL slot lookup check
GenAndCheck ==
  /\ phase = "settled"
  /\ slotMismatch' =
       (slotMismatch \/
         (donor # 0 /\ (~inGroup[donor]
                       \/ \E m \in M : inGroup[m] /\ (attrCols[m] # attrCols[donor]
                                                     \/ ~(readCols[m] \subseteq attrCols[donor])))))
  /\ phase' = "done"
  /\ UNCHANGED <<inSubq, readCols, rewritten, inGroup, hasDerived, pushed,
               attrKind, attrCols, sharedFlag, groupAttrs, subqSettled, donor, badNarrow>>

Done == phase = "done" /\ UNCHANGED vars

Next ==
  \/ Collect
  \/ (\E m \in M : RewriteDerived(m) \/ RewriteMerged(m) \/ PushPred(m))
  \/ FinishRewrite
  \/ SettlePreOpt
  \/ FinishOpt
  \/ SubqSettle
  \/ SettleMain
  \/ GenAndCheck
  \/ Done

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
Phases == {"init", "collected", "pre_opt", "opt", "subq", "pre_settle", "settled", "done"}
Kinds == {"none", "names", "sentinel"}

TypeOK ==
  /\ phase \in Phases
  /\ inSubq \in [M -> BOOLEAN]
  /\ readCols \in [M -> SUBSET C]
  /\ rewritten \in [M -> BOOLEAN]
  /\ inGroup \in [M -> BOOLEAN]
  /\ hasDerived \in [M -> BOOLEAN]
  /\ pushed \in [M -> BOOLEAN]
  /\ attrKind \in [M -> Kinds]
  /\ attrCols \in [M -> SUBSET C]
  /\ sharedFlag \in [M -> BOOLEAN]
  /\ groupAttrs \subseteq C
  /\ subqSettled \in BOOLEAN
  /\ donor \in 0..NM
  /\ badNarrow \in BOOLEAN
  /\ slotMismatch \in BOOLEAN

NoSlotMismatch ==
  /\ ~slotMismatch
  /\ (phase \in {"settled", "done"} /\ donor # 0 =>
        /\ donor \in M /\ inGroup[donor] /\ hasDerived[donor] /\ ~pushed[donor]
        /\ \A m \in M : inGroup[m] => attrCols[m] = attrCols[donor] /\ readCols[m] \subseteq attrCols[donor])

NoSentinelCorrupt == ~badNarrow

DropClean == phase \in {"settled", "done"} => \A m \in M : ~inGroup[m] => ~sharedFlag[m]

DroppedRestoresOwn ==
  phase \in {"settled", "done"} =>
    \A m \in M : (hasDerived[m] /\ ~inGroup[m]) => attrCols[m] = readCols[m]

NotSharedNarrow ==
  ~(phase = "done" /\ donor # 0 /\ (\E m \in M : ~inGroup[m]) /\ attrCols[donor] # C /\ attrCols[donor] # {})

NotCountStarShared ==
  ~(phase = "done" /\ donor # 0 /\ attrKind[donor] = "sentinel")

-----------------------------------------------------------------------------
\* Inductive invariant for Mutant = "none"
PhaseOrder ==
  /\ (phase = "init" =>
        /\ ~subqSettled /\ donor = 0 /\ ~badNarrow /\ ~slotMismatch /\ groupAttrs = {}
        /\ \A m \in M : ~rewritten[m] /\ ~inGroup[m] /\ ~hasDerived[m] /\ ~pushed[m]
                        /\ attrKind[m] = "none" /\ attrCols[m] = {} /\ ~sharedFlag[m])
  /\ (phase = "collected" =>
        /\ ~subqSettled /\ donor = 0 /\ ~badNarrow /\ ~slotMismatch
        /\ groupAttrs = UNION {readCols[m] : m \in M}
        /\ \A m \in M : /\ (rewritten[m] =>
                              IF hasDerived[m]
                              THEN inGroup[m] /\ attrCols[m] = groupAttrs
                                   /\ attrKind[m] = IF groupAttrs = {} THEN "sentinel" ELSE "names"
                              ELSE ~inGroup[m] /\ attrKind[m] = "none" /\ attrCols[m] = {})
                        /\ (~rewritten[m] => inGroup[m] /\ ~hasDerived[m] /\ attrKind[m] = "none" /\ attrCols[m] = {})
                        /\ ~pushed[m] /\ ~sharedFlag[m])
  /\ (phase = "pre_opt" =>
        /\ ~subqSettled /\ donor = 0 /\ ~badNarrow /\ ~slotMismatch
        /\ groupAttrs = UNION {readCols[m] : m \in M}
        /\ \A m \in M : /\ rewritten[m]
                        /\ (hasDerived[m] => inGroup[m] /\ attrCols[m] = groupAttrs
                                          /\ attrKind[m] = IF groupAttrs = {} THEN "sentinel" ELSE "names")
                        /\ (~hasDerived[m] => ~inGroup[m] /\ attrKind[m] = "none" /\ attrCols[m] = {})
                        /\ ~pushed[m] /\ ~sharedFlag[m])
  /\ (phase \in {"opt", "subq", "pre_settle", "settled", "done"} =>
        /\ ~badNarrow /\ ~slotMismatch
        /\ (phase \in {"pre_settle", "settled", "done"} <=> subqSettled)
        /\ \A m \in M : rewritten[m]
        /\ (phase \in {"opt", "subq", "pre_settle"} =>
              /\ (donor = 0 => \A m \in M : ~inGroup[m] /\ ~sharedFlag[m]
                                          /\ (hasDerived[m] => attrCols[m] = readCols[m]
                                                            /\ attrKind[m] = IF readCols[m] = {} THEN "sentinel" ELSE "names"))
              /\ (donor # 0 =>
                    LET active == {m \in M : inGroup[m]}
                        kept == UNION {readCols[m] : m \in active}
                    IN /\ Cardinality(active) >= 2 /\ donor \in active
                       /\ \A m \in active : hasDerived[m] /\ sharedFlag[m] /\ attrCols[m] = kept
                                         /\ attrKind[m] = IF kept = {} THEN "sentinel" ELSE "names"
                       /\ \A m \in M \ active : ~sharedFlag[m]
                                            /\ (hasDerived[m] => attrCols[m] = readCols[m]
                                                              /\ attrKind[m] = IF readCols[m] = {} THEN "sentinel" ELSE "names")))
        /\ (phase \in {"settled", "done"} =>
              /\ (donor = 0 => \A m \in M : ~inGroup[m] /\ ~sharedFlag[m]
                                          /\ (hasDerived[m] => attrCols[m] = readCols[m]
                                                            /\ attrKind[m] = IF readCols[m] = {} THEN "sentinel" ELSE "names"))
              /\ (donor # 0 =>
                    LET active == {m \in M : inGroup[m]}
                        kept == UNION {readCols[m] : m \in active}
                    IN /\ Cardinality(active) >= 2 /\ donor \in active
                       /\ \A m \in active : hasDerived[m] /\ ~pushed[m] /\ sharedFlag[m] /\ attrCols[m] = kept
                                         /\ attrKind[m] = IF kept = {} THEN "sentinel" ELSE "names"
                       /\ \A m \in M \ active : ~sharedFlag[m]
                                            /\ (hasDerived[m] => attrCols[m] = readCols[m]
                                                              /\ attrKind[m] = IF readCols[m] = {} THEN "sentinel" ELSE "names"))))

IndInv ==
  /\ TypeOK
  /\ NoSlotMismatch
  /\ NoSentinelCorrupt
  /\ DropClean
  /\ DroppedRestoresOwn
  /\ PhaseOrder

IndInit ==
  /\ NM >= 2 /\ NC >= 1
  /\ phase \in Phases
  /\ inSubq \in [M -> BOOLEAN]
  /\ readCols \in [M -> SUBSET C]
  /\ rewritten \in [M -> BOOLEAN]
  /\ inGroup \in [M -> BOOLEAN]
  /\ hasDerived \in [M -> BOOLEAN]
  /\ pushed \in [M -> BOOLEAN]
  /\ attrKind \in [M -> Kinds]
  /\ attrCols \in [M -> SUBSET C]
  /\ sharedFlag \in [M -> BOOLEAN]
  /\ groupAttrs \in SUBSET C
  /\ subqSettled \in BOOLEAN
  /\ donor \in 0..NM
  /\ badNarrow \in BOOLEAN
  /\ slotMismatch \in BOOLEAN
  /\ IndInv
=============================================================================
