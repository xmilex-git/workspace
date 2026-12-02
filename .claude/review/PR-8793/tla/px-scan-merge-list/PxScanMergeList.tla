-------------------------- MODULE PxScanMergeList --------------------------
(* Formal model of parallel_scan::merge_list_ids () in
   src/query/parallel/px_scan/px_scan_result_handler.cpp:651-713 (PR #8793,
   CBRD-28416), together with its temp-file / m_qlist_count lifecycle through
   qfile_connect_list, qfile_destroy_list, qfile_copy_list_id, and query
   teardown (qexec_clear_xasl -> qexec_execute_query m_qlist_count assert).

   Index 0 represents dest (m_xasl->list_id or agg_hash_context->part_list_id).
   Indices 1..N represent the worker QFILE_LIST_IDs in lists[1..N]. *)
EXTENDS Integers, FiniteSets

CONSTANTS N, InitQlistCount, Mutant
ASSUME Assm ==
  /\ N \in Nat /\ N >= 2
  /\ InitQlistCount \in Nat
  /\ Mutant \in {
       "none",
       "pre_fix_loop",
       "pre_fix_dest",
       "no_destroy_on_copy_fail",
       "partial_chain_on_fail",
       "no_error_on_connect_fail",
       "skip_empty_destroy"
     }

\* apalache-type: N Int
\* apalache-type: InitQlistCount Int
\* apalache-type: Mutant Str
\* apalache-type: hasTuples Int -> Bool
\* apalache-type: destInitLive Bool
\* apalache-type: destOpen Bool
\* apalache-type: listLoc Int -> Str
\* apalache-type: fileState Int -> Str
\* apalache-type: qlistCount Int
\* apalache-type: idx Int
\* apalache-type: phase Str
\* apalache-type: errCode Str
\* apalache-type: tranInterrupted Bool
\* apalache-type: doubleRetire Bool
\* apalache-type: connectFailed Bool
\* apalache-type: loopFailHit Bool
\* apalache-type: destFailHit Bool
\* apalache-type: destConnectedHit Bool

VARIABLES hasTuples, destInitLive, destOpen, listLoc, fileState,
          qlistCount, idx, phase, errCode, tranInterrupted,
          doubleRetire, connectFailed, loopFailHit, destFailHit,
          destConnectedHit

vars == <<hasTuples, destInitLive, destOpen, listLoc, fileState,
          qlistCount, idx, phase, errCode, tranInterrupted,
          doubleRetire, connectFailed, loopFailHit, destFailHit,
          destConnectedHit>>

AllIds == 0..N
WIds == 1..N

LocSet == {"none", "in_lists", "tmp_head", "tmp_dep",
           "dest_head", "dest_dep", "freed", "leaked"}
LiveLocs == {"in_lists", "tmp_head", "tmp_dep", "dest_head", "dest_dep", "leaked"}
FileStates == {"none", "alive", "retired"}
Phases == {"loop", "after_loop", "done", "cleaned"}
ErrCodes == {"ok", "err"}

HasTmpHead == \E id \in WIds : listLoc[id] = "tmp_head"
TmpChain == {id \in WIds : listLoc[id] \in {"tmp_head", "tmp_dep"}}
DestChain == {id \in AllIds : listLoc[id] \in {"dest_head", "dest_dep"}}
LiveSet == {id \in AllIds : listLoc[id] \in LiveLocs}

Init ==
  /\ hasTuples \in [AllIds -> BOOLEAN]
  /\ destInitLive \in BOOLEAN
  /\ hasTuples[0] => destInitLive
  /\ destOpen \in BOOLEAN
  /\ destOpen => destInitLive
  /\ listLoc = [id \in AllIds |->
       IF id = 0 THEN (IF destInitLive THEN "dest_head" ELSE "none")
       ELSE "in_lists"]
  /\ fileState = [id \in AllIds |->
       IF id = 0 THEN (IF destInitLive THEN "alive" ELSE "none")
       ELSE "alive"]
  /\ qlistCount = InitQlistCount + N + (IF destInitLive THEN 1 ELSE 0)
  /\ idx = 1
  /\ phase = "loop"
  /\ errCode = "ok"
  /\ tranInterrupted = FALSE
  /\ doubleRetire = FALSE
  /\ connectFailed = FALSE
  /\ loopFailHit = FALSE
  /\ destFailHit = FALSE
  /\ destConnectedHit = FALSE

(* Sibling parallel subquery job (px_query_task.cpp:116) interrupts the
   transaction while merge_list_ids is running. *)
TranInterrupt ==
  /\ phase \in {"loop", "after_loop"}
  /\ ~tranInterrupted
  /\ tranInterrupted' = TRUE
  /\ UNCHANGED <<hasTuples, destInitLive, destOpen, listLoc, fileState,
                 qlistCount, idx, phase, errCode, doubleRetire, connectFailed,
                 loopFailHit, destFailHit, destConnectedHit>>

(* px_scan_result_handler.cpp:674-678: list_id->tuple_cnt == 0 -> destroy + free *)
LoopDestroyEmpty ==
  /\ phase = "loop"
  /\ idx <= N
  /\ ~hasTuples[idx]
  /\ IF Mutant = "skip_empty_destroy" THEN
       /\ listLoc' = [listLoc EXCEPT ![idx] = "leaked"]
       /\ UNCHANGED <<fileState, qlistCount, doubleRetire>>
     ELSE
       /\ doubleRetire' = (doubleRetire \/ fileState[idx] # "alive")
       /\ fileState' = [fileState EXCEPT ![idx] = "retired"]
       /\ listLoc' = [listLoc EXCEPT ![idx] = "freed"]
       /\ qlistCount' = qlistCount - 1
  /\ idx' = idx + 1
  /\ UNCHANGED <<hasTuples, destInitLive, destOpen, phase, errCode,
                 tranInterrupted, connectFailed, loopFailHit, destFailHit,
                 destConnectedHit>>

(* px_scan_result_handler.cpp:661-664: first non-empty list becomes tmp_merged_list *)
LoopTakeFirst ==
  /\ phase = "loop"
  /\ idx <= N
  /\ hasTuples[idx]
  /\ ~HasTmpHead
  /\ listLoc' = [listLoc EXCEPT ![idx] = "tmp_head"]
  /\ idx' = idx + 1
  /\ UNCHANGED <<hasTuples, destInitLive, destOpen, fileState, qlistCount,
                 phase, errCode, tranInterrupted, doubleRetire, connectFailed,
                 loopFailHit, destFailHit, destConnectedHit>>

(* px_scan_result_handler.cpp:665: qfile_connect_list(tmp_merged_list, list_id) == NO_ERROR *)
LoopConnectOk ==
  /\ phase = "loop"
  /\ idx <= N
  /\ hasTuples[idx]
  /\ HasTmpHead
  /\ ~tranInterrupted
  /\ listLoc' = [listLoc EXCEPT ![idx] = "tmp_dep"]
  /\ idx' = idx + 1
  /\ UNCHANGED <<hasTuples, destInitLive, destOpen, fileState, qlistCount,
                 phase, errCode, tranInterrupted, doubleRetire, connectFailed,
                 loopFailHit, destFailHit, destConnectedHit>>

(* px_scan_result_handler.cpp:665-672: qfile_connect_list(tmp_merged_list, list_id) != NO_ERROR *)
LoopConnectFail ==
  /\ phase = "loop"
  /\ idx <= N
  /\ hasTuples[idx]
  /\ HasTmpHead
  /\ tranInterrupted
  /\ connectFailed' = TRUE
  /\ loopFailHit' = TRUE
  /\ errCode' = IF Mutant = "no_error_on_connect_fail" THEN errCode ELSE "err"
  /\ IF Mutant = "pre_fix_loop" THEN
       /\ listLoc' = [listLoc EXCEPT ![idx] = "leaked"]
       /\ UNCHANGED <<fileState, qlistCount, doubleRetire>>
     ELSE IF Mutant = "partial_chain_on_fail" THEN
       (* Models a broken qfile_connect_list that already chained list_id onto
          tmp_merged_list before failing, while merge_list_ids also destroys it:
          file is retired now, yet list_id remains in tmp_dep and is retired again later. *)
       /\ doubleRetire' = (doubleRetire \/ fileState[idx] # "alive")
       /\ fileState' = [fileState EXCEPT ![idx] = "retired"]
       /\ listLoc' = [listLoc EXCEPT ![idx] = "tmp_dep"]
       /\ qlistCount' = qlistCount - 1
     ELSE
       /\ doubleRetire' = (doubleRetire \/ fileState[idx] # "alive")
       /\ fileState' = [fileState EXCEPT ![idx] = "retired"]
       /\ listLoc' = [listLoc EXCEPT ![idx] = "freed"]
       /\ qlistCount' = qlistCount - 1
  /\ idx' = idx + 1
  /\ UNCHANGED <<hasTuples, destInitLive, destOpen, phase, tranInterrupted,
                 destFailHit, destConnectedHit>>

(* px_scan_result_handler.cpp:681: lists.clear() *)
FinishLoop ==
  /\ phase = "loop"
  /\ idx = N + 1
  /\ phase' = "after_loop"
  /\ UNCHANGED <<hasTuples, destInitLive, destOpen, listLoc, fileState,
                 qlistCount, idx, errCode, tranInterrupted, doubleRetire,
                 connectFailed, loopFailHit, destFailHit, destConnectedHit>>

(* px_scan_result_handler.cpp:682: tmp_merged_list == nullptr -> return error *)
AfterNoTmp ==
  /\ phase = "after_loop"
  /\ ~HasTmpHead
  /\ phase' = "done"
  /\ UNCHANGED <<hasTuples, destInitLive, destOpen, listLoc, fileState,
                 qlistCount, idx, errCode, tranInterrupted, doubleRetire,
                 connectFailed, loopFailHit, destFailHit, destConnectedHit>>

(* px_scan_result_handler.cpp:686-689: dest->tuple_cnt > 0 /\ dest->last_pgptr != nullptr -> qfile_close_list *)
AfterCloseDest ==
  /\ phase = "after_loop"
  /\ HasTmpHead
  /\ hasTuples[0]
  /\ destOpen
  /\ destOpen' = FALSE
  /\ UNCHANGED <<hasTuples, destInitLive, listLoc, fileState, qlistCount,
                 idx, phase, errCode, tranInterrupted, doubleRetire,
                 connectFailed, loopFailHit, destFailHit, destConnectedHit>>

(* px_scan_result_handler.cpp:690: qfile_connect_list(dest, tmp_merged_list) == NO_ERROR *)
AfterConnectDestOk ==
  /\ phase = "after_loop"
  /\ HasTmpHead
  /\ hasTuples[0]
  /\ ~destOpen
  /\ ~tranInterrupted
  /\ listLoc' = [id \in AllIds |->
       IF id \in TmpChain THEN "dest_dep" ELSE listLoc[id]]
  /\ destConnectedHit' = TRUE
  /\ phase' = "done"
  /\ UNCHANGED <<hasTuples, destInitLive, destOpen, fileState, qlistCount,
                 idx, errCode, tranInterrupted, doubleRetire, connectFailed,
                 loopFailHit, destFailHit>>

(* px_scan_result_handler.cpp:690-696: qfile_connect_list(dest, tmp_merged_list) != NO_ERROR *)
AfterConnectDestFail ==
  /\ phase = "after_loop"
  /\ HasTmpHead
  /\ hasTuples[0]
  /\ ~destOpen
  /\ tranInterrupted
  /\ connectFailed' = TRUE
  /\ destFailHit' = TRUE
  /\ errCode' = IF Mutant = "no_error_on_connect_fail" THEN errCode ELSE "err"
  /\ IF Mutant = "pre_fix_dest" THEN
       /\ listLoc' = [id \in AllIds |->
            IF id \in TmpChain THEN "leaked" ELSE listLoc[id]]
       /\ UNCHANGED <<fileState, qlistCount, doubleRetire>>
     ELSE
       /\ doubleRetire' = (doubleRetire \/ (\E id \in TmpChain : fileState[id] # "alive"))
       /\ fileState' = [id \in AllIds |->
            IF id \in TmpChain THEN "retired" ELSE fileState[id]]
       /\ listLoc' = [id \in AllIds |->
            IF id \in TmpChain THEN "freed" ELSE listLoc[id]]
       /\ qlistCount' = qlistCount - Cardinality(TmpChain)
  /\ phase' = "done"
  /\ UNCHANGED <<hasTuples, destInitLive, destOpen, idx, tranInterrupted,
                 loopFailHit, destConnectedHit>>

(* px_scan_result_handler.cpp:698-710: dest->tuple_cnt == 0, qfile_copy_list_id succeeds *)
AfterMoveToEmptyDestOk ==
  /\ phase = "after_loop"
  /\ HasTmpHead
  /\ ~hasTuples[0]
  /\ doubleRetire' = (doubleRetire \/ (listLoc[0] = "dest_head" /\ fileState[0] # "alive"))
  /\ fileState' = [id \in AllIds |->
       IF id = 0 /\ listLoc[0] = "dest_head" THEN "retired" ELSE fileState[id]]
  /\ listLoc' = [id \in AllIds |->
       IF id = 0 /\ listLoc[0] = "dest_head" THEN "freed"
       ELSE IF listLoc[id] = "tmp_head" THEN "dest_head"
       ELSE IF listLoc[id] = "tmp_dep" THEN "dest_dep"
       ELSE listLoc[id]]
  /\ qlistCount' = qlistCount - (IF listLoc[0] = "dest_head" THEN 1 ELSE 0)
  /\ destOpen' = FALSE
  /\ phase' = "done"
  /\ UNCHANGED <<hasTuples, destInitLive, idx, errCode, tranInterrupted,
                 connectFailed, loopFailHit, destFailHit, destConnectedHit>>

(* px_scan_result_handler.cpp:700-709: dest->tuple_cnt == 0, qfile_copy_list_id fails (OOM) *)
AfterMoveToEmptyDestOom ==
  /\ phase = "after_loop"
  /\ HasTmpHead
  /\ ~hasTuples[0]
  /\ connectFailed' = TRUE
  /\ errCode' = "err"
  /\ IF Mutant = "no_destroy_on_copy_fail" THEN
       (* Dest destroyed if type_cnt > 0, QFILE_FREE_AND_INIT_LIST_ID(tmp_merged_list) frees
          struct and clears count, but tmp_merged_list's temp file is never retired. *)
       /\ doubleRetire' = (doubleRetire \/ (listLoc[0] = "dest_head" /\ fileState[0] # "alive"))
       /\ fileState' = [id \in AllIds |->
            IF id = 0 /\ listLoc[0] = "dest_head" THEN "retired" ELSE fileState[id]]
       /\ listLoc' = [id \in AllIds |->
            IF id = 0 /\ listLoc[0] = "dest_head" THEN "freed"
            ELSE IF id \in TmpChain THEN "leaked"
            ELSE listLoc[id]]
       /\ qlistCount' = qlistCount - (IF listLoc[0] = "dest_head" THEN 1 ELSE 0)
     ELSE
       /\ doubleRetire' = (doubleRetire
            \/ (listLoc[0] = "dest_head" /\ fileState[0] # "alive")
            \/ (\E id \in TmpChain : fileState[id] # "alive"))
       /\ fileState' = [id \in AllIds |->
            IF (id = 0 /\ listLoc[0] = "dest_head") \/ id \in TmpChain THEN "retired"
            ELSE fileState[id]]
       /\ listLoc' = [id \in AllIds |->
            IF (id = 0 /\ listLoc[0] = "dest_head") \/ id \in TmpChain THEN "freed"
            ELSE listLoc[id]]
       /\ qlistCount' = qlistCount
            - (IF listLoc[0] = "dest_head" THEN 1 ELSE 0)
            - Cardinality(TmpChain)
  /\ destOpen' = FALSE
  /\ phase' = "done"
  /\ UNCHANGED <<hasTuples, destInitLive, idx, tranInterrupted,
                 loopFailHit, destFailHit, destConnectedHit>>

(* query_executor.c:26892 qexec_clear_xasl destroys dest and its dependent_list_id chain *)
QueryCleanup ==
  /\ phase = "done"
  /\ doubleRetire' = (doubleRetire \/ (\E id \in DestChain : fileState[id] # "alive"))
  /\ fileState' = [id \in AllIds |->
       IF id \in DestChain THEN "retired" ELSE fileState[id]]
  /\ listLoc' = [id \in AllIds |->
       IF id \in DestChain THEN "freed" ELSE listLoc[id]]
  /\ qlistCount' = qlistCount - Cardinality(DestChain)
  /\ destOpen' = FALSE
  /\ phase' = "cleaned"
  /\ UNCHANGED <<hasTuples, destInitLive, idx, errCode, tranInterrupted,
                 connectFailed, loopFailHit, destFailHit, destConnectedHit>>

(* Stutter after query teardown so TLC deadlock check verifies normal termination *)
Terminated ==
  /\ phase = "cleaned"
  /\ UNCHANGED vars

Next ==
  \/ TranInterrupt
  \/ LoopDestroyEmpty
  \/ LoopTakeFirst
  \/ LoopConnectOk
  \/ LoopConnectFail
  \/ FinishLoop
  \/ AfterNoTmp
  \/ AfterCloseDest
  \/ AfterConnectDestOk
  \/ AfterConnectDestFail
  \/ AfterMoveToEmptyDestOk
  \/ AfterMoveToEmptyDestOom
  \/ QueryCleanup
  \/ Terminated

Spec == Init /\ [][Next]_vars

(* ---------- Safety properties (Claims C1-C4) ---------- *)

(* C1: On query exit (qexec_execute_query assert), m_qlist_count == qlist_enter_count,
   no list is leaked, and no temp file remains alive. *)
NoListLeak ==
  phase = "cleaned" =>
    /\ qlistCount = InitQlistCount
    /\ \A id \in AllIds : listLoc[id] \in {"none", "freed"}
    /\ \A id \in AllIds : fileState[id] \in {"none", "retired"}

(* C2: No temp file is ever retired twice (no UAF / double-destroy). *)
NoDoubleDestroy == ~doubleRetire

(* C3: Any connect or copy failure is propagated as ER_FAILED. *)
NoSilentTruncation ==
  phase \in {"done", "cleaned"} => (connectFailed => errCode = "err")

(* C4: On NO_ERROR return, every non-empty input list is in dest's chain and
   every empty worker list is destroyed. *)
SuccessCompleteness ==
  (phase = "done" /\ errCode = "ok") =>
    /\ \A id \in AllIds : hasTuples[id] => listLoc[id] \in {"dest_head", "dest_dep"}
    /\ \A w \in WIds : ~hasTuples[w] => (listLoc[w] = "freed" /\ fileState[w] = "retired")

(* ---------- Witnesses (negated invariants expected violated) ---------- *)
NotLoopConnectFailClean ==
  ~(phase = "cleaned" /\ errCode = "err" /\ loopFailHit /\ qlistCount = InitQlistCount)

NotDestConnectFailClean ==
  ~(phase = "cleaned" /\ errCode = "err" /\ destFailHit /\ qlistCount = InitQlistCount)

NotSuccessMergeDest ==
  ~(phase = "done" /\ errCode = "ok" /\ destConnectedHit)

(* ---------- Inductive Invariant (IndInv) ---------- *)

TypeOK ==
  /\ hasTuples \in [AllIds -> BOOLEAN]
  /\ destInitLive \in BOOLEAN
  /\ destOpen \in BOOLEAN
  /\ listLoc \in [AllIds -> LocSet]
  /\ fileState \in [AllIds -> FileStates]
  /\ qlistCount \in Int
  /\ idx \in 1..(N + 1)
  /\ phase \in Phases
  /\ errCode \in ErrCodes
  /\ tranInterrupted \in BOOLEAN
  /\ doubleRetire \in BOOLEAN
  /\ connectFailed \in BOOLEAN
  /\ loopFailHit \in BOOLEAN
  /\ destFailHit \in BOOLEAN
  /\ destConnectedHit \in BOOLEAN

WellFormedDest ==
  /\ hasTuples[0] => destInitLive
  /\ destOpen => (destInitLive /\ listLoc[0] = "dest_head")
  /\ (~destInitLive => (listLoc[0] = "none" /\ fileState[0] = "none"))
  /\ (destInitLive => listLoc[0] \in {"dest_head", "freed"})
  /\ (phase \in {"loop", "after_loop"} /\ destInitLive => listLoc[0] = "dest_head")
  /\ (phase = "done" /\ hasTuples[0] => listLoc[0] = "dest_head")

WellFormedWorkers ==
  /\ \A w \in WIds : listLoc[w] # "none"
  /\ \A w \in WIds : listLoc[w] # "leaked"
  /\ \A w \in WIds : (phase = "loop" /\ w >= idx) => listLoc[w] = "in_lists"
  /\ \A w \in WIds : (phase = "loop" /\ w < idx) => listLoc[w] \in {"tmp_head", "tmp_dep", "freed"}
  /\ \A w \in WIds : (phase = "after_loop") => listLoc[w] \in {"tmp_head", "tmp_dep", "freed"}
  /\ \A w \in WIds : (phase = "done") => listLoc[w] \in {"dest_head", "dest_dep", "freed"}
  /\ \A w \in WIds : (phase = "cleaned") => listLoc[w] = "freed"
  /\ (phase = "after_loop" => idx = N + 1)

TmpChainInv ==
  /\ (\E w \in WIds : listLoc[w] = "tmp_dep") => HasTmpHead
  /\ \A w \in WIds : listLoc[w] \in {"tmp_head", "tmp_dep"} => hasTuples[w]

FileAndCountInv ==
  /\ \A id \in AllIds : (listLoc[id] \in LiveLocs) <=> (fileState[id] = "alive")
  /\ \A id \in AllIds : (listLoc[id] = "none") <=> (fileState[id] = "none")
  /\ \A id \in AllIds : (listLoc[id] = "freed") <=> (fileState[id] = "retired")
  /\ qlistCount = InitQlistCount + Cardinality(LiveSet)

ErrorAndSuccessInv ==
  /\ connectFailed => errCode = "err"
  /\ (errCode = "ok" /\ phase = "loop") =>
       \A w \in WIds : w < idx =>
         ((hasTuples[w] => listLoc[w] \in {"tmp_head", "tmp_dep"})
          /\ (~hasTuples[w] => listLoc[w] = "freed"))
  /\ (errCode = "ok" /\ phase = "after_loop") =>
       \A w \in WIds :
         ((hasTuples[w] => listLoc[w] \in {"tmp_head", "tmp_dep"})
          /\ (~hasTuples[w] => listLoc[w] = "freed"))

IndInv ==
  /\ TypeOK
  /\ WellFormedDest
  /\ WellFormedWorkers
  /\ TmpChainInv
  /\ FileAndCountInv
  /\ ErrorAndSuccessInv
  /\ NoListLeak
  /\ NoDoubleDestroy
  /\ NoSilentTruncation
  /\ SuccessCompleteness

CInit == N = 3 /\ InitQlistCount \in Nat /\ Mutant = "none"
=============================================================================
