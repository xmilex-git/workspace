# PredSlots: the partition expressions that a partition cache entry keeps (PR 9482, CBRD-29335)

Engine: `1adb818718ddf21bf821d3f93e10be536623100e` (third round; before it `412505acbe` and `819db0fec9`). All code sites are in `src/query/partition.c` unless a file is named.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | One context at a time uses an expression. | safety | PR text: "식을 계산하면 식에 값이 적히므로 한 번에 한 곳에서만 씁니다"; JIRA Implementation |
| C2 | A context that borrows never touches a cache entry that a DDL freed, also when a stored function aborted its transaction and the class is locked again. | safety | PR text: "돌려놓을 때는 꺼낸 때와 같은 트랜잭션이고 잠금도 있을 때만 돌려놓습니다"; PR text: "테이블을 잠근 문장만 빌려 씁니다"; comment of `partition_load_pruning_context_of_locked_class ()` |
| C3 | After a change of the definition, a statement uses the new expression. A statement whose transaction was aborted under it keeps the expression that it has, as on develop (review session judgment, P41). | safety | JIRA Acceptance Criteria 2 |
| C4 | An expression taken from a slot holds no value or pointer of an earlier statement. | safety | PR text: "돌려놓기 전에 그 문장이 계산한 값과 속성 정보 포인터를 지웁니다" |
| C5 | No expression leaks: it is in a slot, in a context, or freed. | safety | PR text: "돌려놓을 자리가 없으면 해제합니다", "보관한 식도 함께 해제됩니다" |
| C6 | A statement that runs alone, has the lock, meets no expression lost to an abort and finds room under the limit does not unpack again when one has finished before it. | safety on a ghost counter | JIRA Acceptance Criteria 1, PR text TO-BE |
| C7 | The counter is the number of the expressions made and not freed, so the limit neither leaks nor blocks for ever. | safety | PR text: "서버 전체에서 약 2,000개까지만 보관합니다"; comment of `partition_Num_kept_preds` |

## Refinement map

| Model | Code | One step because |
|---|---|---|
| `isl`, `S_lock` | `xcache_find_xasl_id_for_execute ()` `lock_object ()`, or the lock of the compile; IS or IX on the partitioned class | lock manager grants under its mutex |
| `S_nolock` | a class that only a subquery of ON DUPLICATE KEY UPDATE, a subquery of the INSERT of a MERGE, or an object path (`SELECT h.r.x`) reads: not in `class_oid_list`, so `xcache_find_xasl_id_for_execute ()` does not lock it. Runs on `b51967bba` stop at the assert for these | no step on shared state |
| `S_check` | `partition_take_partition_predicate ()`: `lock_get_object_lock (..) == NULL_LOCK` | reads the holds of its own transaction, under `hold_mutex` |
| `S_own` | the same function: `partition_load_partition_predicate ()`; `cache_entry` is not used after it | private; it reads `partitions` of the entry without the lock, as develop does |
| `S_cap` | the same function: `partition_Num_kept_preds.load () >= PARTITION_PRED_MAX_KEPT` | one atomic load |
| `kept` | `partition_Num_kept_preds`: `++` in `S_unpack`, `--` in `partition_free_pred ()` | one atomic instruction; the thread owns the expression between it and the make or free |
| `S_unlock` | `lock_unlock_all ()` at the end of the transaction | the same |
| `S_lookup` | `partition_load_context_from_cache ()`: `mht_get ()` | under `csect_enter_as_reader (CSECT_PARTITION_CACHE)` |
| `S_load` | `partition_cache_pruning_context ()`: `mht_put_if_not_exists ()`; a loser frees its own entry, whose slots are all NULL | under `csect_enter (CSECT_PARTITION_CACHE)`; the read of the class record before it is covered by the lock of the context |
| `S_take1`, `S_take2` | `partition_take_partition_predicate ()`: `pred_slots[i].exchange (NULL)` | one atomic instruction each (`xchg`) |
| `S_unpack` | the same function: `partition_unpack_partition_predicate (.., true)` in heap 0 | the result is private to the context |
| `S_unpack_err` | the same function: `malloc` or unpack error, then `partition_clear_pruning_context ()` with `pooled_pred` NULL | private |
| `S_use` | `fetch_peek_dbval ()` on `func_regu`; an error in it goes on to the clear | private while C1 holds |
| `S_abort` | `need_to_abort_tran ()`, `tran_server_unilaterally_abort_tran ()`, `log_abort ()`: `lock_unlock_all ()`, then `logtb_get_new_tran_id ()` in `log_complete ()`, on the thread of the callback | the thread of the context waits for the reply of the function |
| `S_relock` | a later statement of the function: `lock_object ()` | the same |
| `tid`, `pt` | `logtb_find_current_tranid ()`, `pinfo->pred_trid`. A count for each context stands for the global id: only equality with its own earlier value is read | private to the transaction |
| `S_ret`, `Kept` | `partition_free_partition_predicate ()`: `is_entry_kept` | two reads of the state of its own transaction; no function runs from here to the end of the put |
| `S_clearg`, `S_freeg` | the same function with `is_entry_kept` false: clear, then `partition_free_pred ()` | private |
| `S_clear` | `partition_free_partition_predicate ()`: `qexec_clear_partition_expression (.., false)`, `partition_set_cache_info_for_expr ()` | private while C1 holds |
| `S_put1`, `S_put2` | the same function: `pred_slots[i].compare_exchange_strong (none, pred)` | one atomic instruction each (`lock cmpxchg`) |
| `S_free` | the same function: `partition_free_pred ()` | private |
| `xl`, `D_lock`, `D_unlock` | SCH_M on the partitioned class; `lock_unlock_all ()` | lock manager |
| `D_change` | the class record update, or the update and its rollback | nobody else reads it under SCH_M |
| `D_rem` | `partition_decache_class ()`: `csect_enter ()` and the lookup in `mht_rem ()` | under the critical section |
| `D_f1`, `D_f2` | `partition_free_cache_entry ()`: `preds[slot].exchange (NULL)`, `partition_free_pred ()`, in the loop over all 32 slots | one atomic instruction, then private |
| `D_fe`, `D_out` | the same function: `free_and_init (entry)`; `csect_exit ()` | under the critical section |
| `sl1`, `sl2` | `preds[(thread index * 2) % 32]` and the next one. The 16 pairs do not touch each other, so the model has one pair that all contexts share, the worst case | - |
| `uaf`, `stale`, `dirty`, `done`, `alone`, `rework` | ghosts | - |

`log_cleanup_modified_class_list ()` runs before `lock_unlock_all ()` in commit and abort (`log_manager.c` `log_commit_local ()`, `log_abort_local ()`), so `D_rem` is inside the SCH_M lock. An online index build demotes the lock to IX, but takes SCH_M again, without giving up, before it can fail or commit (`btree_load.c` `xbtree_load_online_index ()`).

Callers of the slot protocol: `partition_prune_spec ()`, `partition_prune_spec_for_row ()`, `qexec_execute_insert ()`, `qexec_create_internal_classes ()`, `qexec_init_agg_hierarchy_helpers ()`. All have the lock (assert in the optdebug build). A parallel worker takes and clears on its own thread, with the transaction of the leader.

## Properties

| Name | Claim |
|---|---|
| `OneUser` | C1 |
| `NoFreedEntry` | C2 |
| `NewDefinition` | C3 |
| `NoOldValues` | C4 |
| `NoLeak` | C5 |
| `NoRework` | C6 |
| `Counted` | C7 |
| `IndInv` | implies all of them |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return, OOM | `S_unpack_err`; the errors of the evaluation go to `S_clear` as a success does |
| interrupt / query cancel, deadlock victim | the statement ends through `partition_clear_pruning_context ()` before the transaction releases its locks: the same path as `S_use` with an error |
| abort by a stored function | `S_abort` at each point of the evaluation, `S_relock` after it. A function can catch the error, and the query goes on (run B, C on the build) |
| deferred abort: deadlock victim in a callback, or an open parallel section | not a step: the abort runs in the request that ends the statement, after its contexts are cleared. Run V: `Held`, `Put`, then `Abort`. A PARALLEL_ENABLE function cannot call the server |
| partial abort (`log_abort_partial ()`) | not applicable: locks and transaction id stay. It decaches every class that the transaction changed, but `partition_load_context_from_cache ()` gives no entry for such a class, and DDL in a query is refused |
| stand-alone mode | one client; `lock_get_object_lock ()` gives X_LOCK; no DDL of another session |
| wrap of the transaction id (2^31) between take and return | excluded |
| lock timeout | not applicable: no borrow has started |
| conditional latch failure | not applicable: no page latch in the protocol |
| crash / `kill -9` | not applicable: memory only |
| spurious wakeup | not applicable: no condition wait |
| concurrent DML, vacuum, checkpoint, page replacement, HA log apply | not applicable: the slots hold no row, page or replicated state |
| nested statement | another context of the same transaction; a COMMIT, ROLLBACK or DDL in it is refused (`sp_check_statement_allowed ()`, `xtran_end_is_refused_or_aborted ()`) |
| a context without the lock fills the cache | excluded, not a claim of the PR: `S_lookup` sends it to `S_own`. In the code it reads the class record without the lock and can put an old definition behind a DDL. develop has the same window for `partitions` of the entry |
| two threads of one transaction, one locks the class between the lookup and the check of the other | excluded: the entry can be freed only when no thread of the transaction has the lock, and in that window the thread already reads `partitions` of a freed entry on develop |
| callers without the lock (foreign key check, DML on a named partition) | excluded: they unpack for themselves and use no slot. They read `partitions` of the entry without the lock on develop too; `mutant-no-lock` shows what a slot access there would do |

No liveness claim: the protocol waits for nothing but the lock and the critical section that develop has.

## Mutants

| cfg | Change | Rejected by | Claim |
|---|---|---|---|
| `mutant-take-no-exchange` | the take leaves the pointer in the slot | `OneUser` | C1 |
| `mutant-no-lock` | no `S_check`: the code of `819db0fec9` and `b51967bba`, without the assert | `NoFreedEntry` | C2 |
| `mutant-no-abort-guard` | no check at the return: the release build of `412505acbe` | `NoFreedEntry` | C2 |
| `mutant-lock-only` | the return checks only the lock (the fix proposed in discussion_r5045362320) | `NoFreedEntry` | C2 |
| `mutant-no-gone-free` | no free after an abort | `NoLeak` | C5 |
| `mutant-early-unlock` | the lock goes before the put | `NoFreedEntry` | C2 |
| `mutant-no-decache` | the DDL leaves the entry in the cache | `NewDefinition` | C3 |
| `mutant-no-clear` | no clear before the put | `NoOldValues` | C4 |
| `mutant-put-store` | a store instead of the compare-and-swap | `NoLeak` | C5 |
| `mutant-no-slot-free` | the removal of the entry skips the slots | `NoLeak` | C5 |
| `mutant-no-overflow-free` | no free when both slots are full | `NoLeak` | C5 |
| `mutant-develop-never-return` | the behavior before the PR: each statement unpacks and frees | `NoRework` | C6 |
| `mutant-no-uncount` | a free does not count down | `Counted` | C7 |

`trid-only` (expect: pass): the return checks only the transaction id. No property needs the lock check beside it, because no code path releases the class lock of a running statement without an end of the transaction (`lock_unlock_object ()` callers release their own count). The check is defensive.

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-reused` | a context that is alone uses an expression of an earlier one |
| `witness-both-slots` | both slots are full |
| `witness-overflow` | a context finds both slots full and frees |
| `witness-freed-with-slots` | a DDL frees an entry with two full slots |
| `witness-second-definition` | a context uses an expression after a DDL changed the definition |
| `witness-unlocked-own` | a context without the lock unpacks for itself while its entry is already freed |
| `witness-gone-relocked` | an aborted context has the lock again, and its `cache_entry` address is that of a new entry with another definition |
| `witness-gone-freed-entry` | an aborted context returns while its entry is freed |
| `witness-capped` | a context finds the limit reached |

## Dead expressions

Each has a `dead-ok` line in the spec.

## Trace validation

- Build: the gha-ci optdebug build of run 51573607325 (`1f29cc31780e95b2d9a25f4d66c7fd73d795050d`, the PR head merged into develop), without a change. Uprobes after each atomic instruction, after `lock_get_object_lock ()`, at both branches of `is_entry_kept` and at `log_abort ()` (`traces/slots.bt`).
- `relock` (53 events): a `read_only=yes` server; the function `g` catches the serial error, sleeps, and reads the table again after another session changed the partition key. The context ends in `Gone`, `Clear`, `Free`.
- `unlocked` (77 events) and `conc` (260 events): `traces/T9482.java` through JDBC as in the second round.
- `lk` of a Lookup is the lock that the build found later in the same context.
- Corrupted copies, refused: `gone-puts-back` (the aborted context puts back, as `412505acbe` did), `put-after-decache`, `put-overwrites`, `unlocked-takes`.
- No probe, so hidden: `S_lock`, `S_nolock`, `S_cap`, `S_use`, `S_own`, `S_relock`, `S_unlock`, `D_lock`, `D_change`, `D_fe`, `D_unlock`.
- Not in a recorded run: `S_unpack_err`, the limit (2,000), the loser branch of `S_load`.

## Bounds and limits

- TLC: 3 contexts on one slot pair, 1 DDL, 1 abort for each context, limit 3; scale: 2 DDLs. Apalache: IndInv is inductive for every `MaxDdl`, `MaxAbort` and `MaxKept`, with 3 contexts, 2 entries, 5 expressions.
- Not covered: the evaluation of the expression itself; the two excluded rows of the fault table.

## Counterexamples

One CTI of a first `InvDone` (a context at `free` while both slots are empty and nothing holds an expression): not reachable, the invariant was too weak. 
A second CTI: `done` was set by an overflow free after both slots were taken and lost to aborts. Ghost only; the puts set it now. No counterexample of the correct variant.

## Result

- 2026-12-24, `tools/tla/tla-check --final`: `RESULT: OK`, 33 cfgs, log `.claude/review/PR-9482/evidence/r3/tla-final.log` (the run dir is deleted).
- TLC distinct states/depth: main 2,722,528/95, scale 9,314,388/109, `trid-only` 2,722,528/95. 13 mutants rejected, 9 witnesses reached.
- Apalache: `PredSlots.apalache-indinv` passed. TLAPS 요청 없음.
- Trace: `relock`, `unlocked` and `conc` accepted, 4 corrupted runs refused.
- sha256: `PredSlots.tla` b9e170d266ce, `PredSlotsTrace.tla` a74e65a755cd, `PredSlotsTraceData.tla` 0d8d7fbed645.
