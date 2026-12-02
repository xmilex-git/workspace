------------------------- MODULE ShareGroupProducer -------------------------
(* Post-translation view-result sharing & XASL producer lifecycle (PR #8440 r4, head aa5caea890).
   Models:
     1. mq_share_text_drop_lists / mq_share_text (view_transform.c:17901-18009)
     2. mq_share_view_results                    (view_transform.c:18469-18621)
     3. do_append_share_key                      (execute_statement.c:16351-16397)
     4. pt_share_collect_groups                  (xasl_generation.c:29536-29615)
     5. pt_make_share_producers / mq_share_make_producer (xasl_generation.c:29648, view_transform.c:18269)
     6. pt_set_aptr / pt_share_producer_pos / qexec_open_scan (xasl_generation.c:7546,18441; query_executor.c:12133)
     7. pt_free_share_producers / pt_share_release_groups (xasl_generation.c:29618, 29698) *)
EXTENDS Naturals, FiniteSets

CONSTANTS NM, NC, Mutant

\* apalache-type: NM Int
\* apalache-type: NC Int
\* apalache-type: Mutant Str
\* apalache-type: phase Str
\* apalache-type: hasOrderBy Bool
\* apalache-type: tailHvar Int -> Bool
\* apalache-type: readCols Int -> Set(Int)
\* apalache-type: objFirst Int -> Bool
\* apalache-type: hasAnalytic Int -> Bool
\* apalache-type: foldDrop Int -> Bool
\* apalache-type: tailLeaked Bool
\* apalache-type: inGroup Int -> Bool
\* apalache-type: sharedFlag Int -> Bool
\* apalache-type: hasGroupsFlag Bool
\* apalache-type: collHeld Bool
\* apalache-type: collMembers Set(Int)
\* apalache-type: prodLive Bool
\* apalache-type: prodCols Set(Int)
\* apalache-type: prodRan Bool
\* apalache-type: analyticShifted Bool
\* apalache-type: readerBad Bool

VARIABLES phase, hasOrderBy, tailHvar, readCols, objFirst, hasAnalytic, foldDrop,
  tailLeaked, inGroup, sharedFlag, hasGroupsFlag, collHeld, collMembers,
  prodLive, prodCols, prodRan, analyticShifted, readerBad

vars == <<phase, hasOrderBy, tailHvar, readCols, objFirst, hasAnalytic, foldDrop,
          tailLeaked, inGroup, sharedFlag, hasGroupsFlag, collHeld, collMembers,
          prodLive, prodCols, prodRan, analyticShifted, readerBad>>

M == 1..NM
C == 1..NC

HasObjAnalyticBug == Mutant \in {"head", "obj_analytic"}
HasOrderByTailBug == Mutant \in {"head", "orderby_tail"}
ReleaseClean      == Mutant # "no_release"
DissolveClean     == Mutant # "no_dissolve"
CteRunsFirst      == Mutant # "no_cte_first"
CopyOtherCols     == Mutant # "bad_pos_map"

MinSet(S) == CHOOSE x \in S : \A y \in S : x <= y

Phases == {"init", "text_done", "grouped", "keyed", "collected", "produced", "executed", "freed"}

Init ==
  /\ NM >= 2 /\ NC >= 1
  /\ phase = "init"
  /\ hasOrderBy \in BOOLEAN
  /\ tailHvar \in [M -> BOOLEAN]
  /\ (~hasOrderBy => \A m \in M : ~tailHvar[m])
  /\ readCols \in [M -> SUBSET C]
  /\ objFirst \in [M -> BOOLEAN]
  /\ hasAnalytic \in [M -> BOOLEAN]
  /\ \A m \in M : readCols[m] = {} => ~objFirst[m] /\ ~hasAnalytic[m]
  /\ foldDrop \in [M -> BOOLEAN]
  /\ tailLeaked = FALSE
  /\ inGroup = [m \in M |-> FALSE]
  /\ sharedFlag = [m \in M |-> FALSE]
  /\ hasGroupsFlag = FALSE
  /\ collHeld = FALSE
  /\ collMembers = {}
  /\ prodLive = FALSE
  /\ prodCols = {}
  /\ prodRan = FALSE
  /\ analyticShifted = FALSE
  /\ readerBad = FALSE

\* Step 1: mq_share_text_drop_lists + mq_share_text (view_transform.c:17901-18009)
DropListsAndText ==
  /\ phase = "init"
  /\ tailLeaked' = (HasOrderByTailBug /\ hasOrderBy /\ \E m1, m2 \in M : tailHvar[m1] # tailHvar[m2])
  /\ phase' = "text_done"
  /\ UNCHANGED <<hasOrderBy, tailHvar, readCols, objFirst, hasAnalytic, foldDrop,
                 inGroup, sharedFlag, hasGroupsFlag, collHeld, collMembers,
                 prodLive, prodCols, prodRan, analyticShifted, readerBad>>

\* Step 2: mq_share_view_results (view_transform.c:18469-18621)
GroupDecide ==
  /\ phase = "text_done"
  /\ LET elig == IF tailLeaked THEN {m \in M : tailHvar[m] = tailHvar[1]} ELSE M
     IN IF Cardinality(elig) >= 2
        THEN /\ inGroup' = [m \in M |-> m \in elig]
             /\ sharedFlag' = [m \in M |-> m \in elig]
             /\ hasGroupsFlag' = TRUE
        ELSE /\ inGroup' = [m \in M |-> FALSE]
             /\ sharedFlag' = [m \in M |-> FALSE]
             /\ hasGroupsFlag' = FALSE
  /\ phase' = "grouped"
  /\ UNCHANGED <<hasOrderBy, tailHvar, readCols, objFirst, hasAnalytic, foldDrop,
                 tailLeaked, collHeld, collMembers, prodLive, prodCols, prodRan,
                 analyticShifted, readerBad>>

\* Step 3: do_append_share_key -> pt_share_collect_groups(POSITIONS) + pt_share_release_groups
AppendShareKey ==
  /\ phase = "grouped"
  /\ collHeld' = IF hasGroupsFlag /\ ~ReleaseClean THEN TRUE ELSE FALSE
  /\ phase' = "keyed"
  /\ UNCHANGED <<hasOrderBy, tailHvar, readCols, objFirst, hasAnalytic, foldDrop,
                 tailLeaked, inGroup, sharedFlag, hasGroupsFlag, collMembers,
                 prodLive, prodCols, prodRan, analyticShifted, readerBad>>

\* Step 4: pt_make_share_producers -> pt_share_collect_groups(SPECS) (after optional pt_fold_union)
CollectForGen ==
  /\ phase = "keyed"
  /\ LET surv == IF hasGroupsFlag THEN {m \in M : inGroup[m] /\ ~foldDrop[m]} ELSE {}
     IN /\ collMembers' = surv
        /\ collHeld' = (collHeld \/ (surv # {}))
  /\ phase' = "collected"
  /\ UNCHANGED <<hasOrderBy, tailHvar, readCols, objFirst, hasAnalytic, foldDrop,
                 tailLeaked, inGroup, sharedFlag, hasGroupsFlag, prodLive, prodCols,
                 prodRan, analyticShifted, readerBad>>

\* Step 5: pt_make_share_producers dissolve (<2) or mq_share_make_producer (>=2)
MakeOrDissolveProducer ==
  /\ phase = "collected"
  /\ IF Cardinality(collMembers) < 2
     THEN /\ inGroup' = [m \in M |-> IF m \in collMembers THEN FALSE ELSE inGroup[m]]
          /\ sharedFlag' = [m \in M |-> IF m \in collMembers /\ DissolveClean THEN FALSE ELSE sharedFlag[m]]
          /\ prodLive' = FALSE
          /\ prodCols' = {}
          /\ analyticShifted' = analyticShifted
     ELSE LET first == MinSet(collMembers)
              others == collMembers \ {first}
              addedCols == (UNION {readCols[m] : m \in others}) \ readCols[first]
              otherAnalytic == \E m \in others : hasAnalytic[m]
              anyAnalytic == \E m \in collMembers : hasAnalytic[m]
              \* Bug in view_transform.c:18179, 18373, 18438, 17499:
              \* leading PT_TYPE_OBJECT column in old_list (first) or member_list (other) skips old_index -= 1
              objShift == HasObjAnalyticBug /\
                            ( (objFirst[first] /\ anyAnalytic /\ (addedCols # {} \/ otherAnalytic))
                              \/ (\E m \in others : hasAnalytic[m] /\ objFirst[m]) )
          IN /\ inGroup' = inGroup
             /\ sharedFlag' = sharedFlag
             /\ prodLive' = TRUE
             /\ prodCols' = IF CopyOtherCols
                            THEN UNION {readCols[m] : m \in collMembers}
                            ELSE readCols[first]
             /\ analyticShifted' = (analyticShifted \/ objShift)
  /\ phase' = "produced"
  /\ UNCHANGED <<hasOrderBy, tailHvar, readCols, objFirst, hasAnalytic, foldDrop,
                 tailLeaked, hasGroupsFlag, collHeld, collMembers, prodRan, readerBad>>

\* Step 6: pt_set_aptr (CTE_PROC first) + qexec_open_scan (ACCESS_SPEC_FLAG_SHARED_VIEW_READER)
RunAndOpenReaders ==
  /\ phase = "produced"
  /\ IF prodLive
     THEN /\ prodRan' = CteRunsFirst
          /\ readerBad' = (readerBad
                            \/ ~CteRunsFirst
                            \/ (\E m \in collMembers : readCols[m] # {} /\ ~(readCols[m] \subseteq prodCols)))
     ELSE /\ prodRan' = FALSE
          /\ readerBad' = readerBad
  /\ phase' = "executed"
  /\ UNCHANGED <<hasOrderBy, tailHvar, readCols, objFirst, hasAnalytic, foldDrop,
                 tailLeaked, inGroup, sharedFlag, hasGroupsFlag, collHeld, collMembers,
                 prodLive, prodCols, analyticShifted>>

\* Step 7: pt_free_share_producers -> pt_share_release_groups (xasl_generation.c:29698)
FreeAndRelease ==
  /\ phase = "executed"
  /\ prodLive' = FALSE
  /\ prodCols' = {}
  /\ collMembers' = {}
  /\ collHeld' = IF ReleaseClean THEN FALSE ELSE collHeld
  /\ phase' = "freed"
  /\ UNCHANGED <<hasOrderBy, tailHvar, readCols, objFirst, hasAnalytic, foldDrop,
                 tailLeaked, inGroup, sharedFlag, hasGroupsFlag, prodRan,
                 analyticShifted, readerBad>>

Done == phase = "freed" /\ UNCHANGED vars

Next ==
  \/ DropListsAndText
  \/ GroupDecide
  \/ AppendShareKey
  \/ CollectForGen
  \/ MakeOrDissolveProducer
  \/ RunAndOpenReaders
  \/ FreeAndRelease
  \/ Done

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
  /\ phase \in Phases
  /\ hasOrderBy \in BOOLEAN
  /\ tailHvar \in [M -> BOOLEAN]
  /\ readCols \in [M -> SUBSET C]
  /\ objFirst \in [M -> BOOLEAN]
  /\ hasAnalytic \in [M -> BOOLEAN]
  /\ foldDrop \in [M -> BOOLEAN]
  /\ tailLeaked \in BOOLEAN
  /\ inGroup \in [M -> BOOLEAN]
  /\ sharedFlag \in [M -> BOOLEAN]
  /\ hasGroupsFlag \in BOOLEAN
  /\ collHeld \in BOOLEAN
  /\ collMembers \subseteq M
  /\ prodLive \in BOOLEAN
  /\ prodCols \subseteq C
  /\ prodRan \in BOOLEAN
  /\ analyticShifted \in BOOLEAN
  /\ readerBad \in BOOLEAN

\* Claims
NoAnalyticKeyShift == ~analyticShifted

NoDroppedTailLeak == ~tailLeaked

CollectionCleanAfterGen ==
  /\ (phase = "keyed" => ~collHeld)
  /\ (phase = "freed" => ~collHeld /\ ~prodLive /\ (\A m \in M : ~inGroup[m] => ~sharedFlag[m]))

ReaderMatchesProducerAfterRun == ~readerBad

\* Witnesses (expected violated on witness cfgs)
NotSharedObjAnalytic ==
  ~(phase = "freed" /\ prodRan /\ (\E m \in M : objFirst[m]) /\ (\E m \in M : hasAnalytic[m]))

NotDissolvedSingle ==
  ~(phase = "freed" /\ hasGroupsFlag /\ ~prodRan /\ (\E m \in M : foldDrop[m]))

-----------------------------------------------------------------------------
\* Inductive invariant for Mutant = "fix"
PhaseInv ==
  /\ (phase = "init" =>
        /\ ~tailLeaked /\ ~hasGroupsFlag /\ ~collHeld /\ collMembers = {}
        /\ ~prodLive /\ prodCols = {} /\ ~prodRan /\ ~analyticShifted /\ ~readerBad
        /\ \A m \in M : ~inGroup[m] /\ ~sharedFlag[m])
  /\ (phase = "text_done" =>
        /\ ~tailLeaked /\ ~hasGroupsFlag /\ ~collHeld /\ collMembers = {}
        /\ ~prodLive /\ prodCols = {} /\ ~prodRan /\ ~analyticShifted /\ ~readerBad
        /\ \A m \in M : ~inGroup[m] /\ ~sharedFlag[m])
  /\ (phase = "grouped" =>
        /\ ~tailLeaked /\ hasGroupsFlag /\ ~collHeld /\ collMembers = {}
        /\ ~prodLive /\ prodCols = {} /\ ~prodRan /\ ~analyticShifted /\ ~readerBad
        /\ \A m \in M : inGroup[m] /\ sharedFlag[m])
  /\ (phase = "keyed" =>
        /\ ~tailLeaked /\ hasGroupsFlag /\ ~collHeld /\ collMembers = {}
        /\ ~prodLive /\ prodCols = {} /\ ~prodRan /\ ~analyticShifted /\ ~readerBad
        /\ \A m \in M : inGroup[m] /\ sharedFlag[m])
  /\ (phase = "collected" =>
        /\ ~tailLeaked /\ hasGroupsFlag /\ ~prodLive /\ prodCols = {} /\ ~prodRan
        /\ ~analyticShifted /\ ~readerBad
        /\ collMembers = {m \in M : inGroup[m] /\ ~foldDrop[m]}
        /\ (collHeld <=> collMembers # {})
        /\ \A m \in M : inGroup[m] /\ sharedFlag[m])
  /\ (phase = "produced" =>
        /\ ~tailLeaked /\ hasGroupsFlag /\ ~prodRan /\ ~analyticShifted /\ ~readerBad
        /\ \A m \in M : ~inGroup[m] => ~sharedFlag[m]
        /\ (Cardinality(collMembers) < 2 =>
              /\ ~prodLive /\ prodCols = {}
              /\ \A m \in M : m \in collMembers => ~inGroup[m] /\ ~sharedFlag[m])
        /\ (Cardinality(collMembers) >= 2 =>
              /\ prodLive /\ collHeld
              /\ prodCols = UNION {readCols[m] : m \in collMembers}
              /\ \A m \in collMembers : inGroup[m] /\ sharedFlag[m]))
  /\ (phase = "executed" =>
        /\ ~tailLeaked /\ hasGroupsFlag /\ ~analyticShifted /\ ~readerBad
        /\ (prodLive => prodRan /\ prodCols = UNION {readCols[m] : m \in collMembers})
        /\ \A m \in M : ~inGroup[m] => ~sharedFlag[m])
  /\ (phase = "freed" =>
        /\ ~tailLeaked /\ ~collHeld /\ ~prodLive /\ prodCols = {} /\ collMembers = {}
        /\ ~analyticShifted /\ ~readerBad
        /\ \A m \in M : ~inGroup[m] => ~sharedFlag[m])

IndInv ==
  /\ TypeOK
  /\ NoAnalyticKeyShift
  /\ NoDroppedTailLeak
  /\ CollectionCleanAfterGen
  /\ ReaderMatchesProducerAfterRun
  /\ PhaseInv

IndInit ==
  /\ NM >= 2 /\ NC >= 1
  /\ phase \in Phases
  /\ hasOrderBy \in BOOLEAN
  /\ tailHvar \in [M -> BOOLEAN]
  /\ readCols \in [M -> SUBSET C]
  /\ objFirst \in [M -> BOOLEAN]
  /\ hasAnalytic \in [M -> BOOLEAN]
  /\ foldDrop \in [M -> BOOLEAN]
  /\ tailLeaked \in BOOLEAN
  /\ inGroup \in [M -> BOOLEAN]
  /\ sharedFlag \in [M -> BOOLEAN]
  /\ hasGroupsFlag \in BOOLEAN
  /\ collHeld \in BOOLEAN
  /\ collMembers \in SUBSET M
  /\ prodLive \in BOOLEAN
  /\ prodCols \in SUBSET C
  /\ prodRan \in BOOLEAN
  /\ analyticShifted \in BOOLEAN
  /\ readerBad \in BOOLEAN
  /\ IndInv
=============================================================================
