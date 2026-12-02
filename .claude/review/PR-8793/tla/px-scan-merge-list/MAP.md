# PxScanMergeList -- parallel_scan::merge_list_ids () ownership and list-count accounting (PR #8793 / CBRD-28416)

Formal model of `parallel_scan::merge_list_ids ()` (`src/query/parallel/px_scan/px_scan_result_handler.cpp:651-713`) at PR #8793 HEAD (`49ea25ec4ed925fc18c76569adad3ab03f6fcfc6`), together with `qfile_connect_list ()`, `qfile_destroy_list ()`, `qfile_copy_list_id ()`, `QFILE_FREE_AND_INIT_LIST_ID ()`, sibling-job transaction interrupts (`px_query_task.cpp:116`), and query teardown (`qexec_clear_xasl ()` -> `qexec_execute_query ()` `m_qlist_count` assertion at `query_executor.c:26939`).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | When `merge_list_ids ()` returns (on success or error) and query teardown finishes, every worker list and `dest` is destroyed with its temp file retired and `m_qlist_count` returns to `qlist_enter_count` (no leak). | JIRA CBRD-28416 Expected Result; PR #8793 Purpose & Implementation (`query_executor.c:26939`) |
| C2 | No temp file is retired twice and no `QFILE_LIST_ID` is destroyed or freed twice (chains remain disjoint and `qfile_connect_list` performs no partial chaining on failure). | PR #8793 Implementation ("실패 때 부분 연결이 없습니다"); `list_file.c:2909-2928`; `file_manager.c:9822` (`assert_release(false)` on double retire) |
| C3 | If any `qfile_connect_list ()` or `qfile_copy_list_id ()` fails, `merge_list_ids ()` returns `ER_FAILED` (no silent truncation). | `px_scan_result_handler.cpp:649-650` comment; PR #8793 Purpose |
| C4 | If `merge_list_ids ()` returns `NO_ERROR`, every input list with `tuple_cnt > 0` (including `dest` if non-empty) is in `dest`'s chain, and every empty worker list (`tuple_cnt == 0`) is destroyed and freed. | PR #8793 Remarks ("오류 경로에서만 바뀌므로 성공 경로·결과·오류 코드는 같습니다") |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `TranInterrupt` | `src/query/parallel/px_query_execute/px_query_task.cpp:116` `logtb_set_tran_index_interrupt (cur_thread_p, parent_thread_p->tran_index, true)` | atomic/synchronized per-transaction interrupt flag read by `pgbuf_fix ()` (`page_buffer.c:2357`) |
| `LoopDestroyEmpty` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:674-678` `else { qfile_destroy_list (thread_p, list_id); QFILE_FREE_AND_INIT_LIST_ID (list_id); }` | single-owner leader thread after `active_results == 0`; `file_temp_retire` disables interrupt (`file_manager.c:4083`) and retires + uncounts atomically |
| `LoopTakeFirst` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:661-664` `if (tmp_merged_list == nullptr) { tmp_merged_list = list_id; }` | local pointer assignment on single-owner leader thread |
| `LoopConnectOk` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:665` `qfile_connect_list (thread_p, tmp_merged_list, list_id) == NO_ERROR` (`list_file.c:2885-2952`) | fixes both private temp pages unconditionally while `~tranInterrupted`, chains `dependent_list_id`, unfixes both |
| `LoopConnectFail` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:665-672` `qfile_connect_list != NO_ERROR -> error = ER_FAILED; qfile_destroy_list; QFILE_FREE_AND_INIT_LIST_ID` | `qfile_connect_list` fails at `qmgr_get_old_page`/`pgbuf_fix` before modifying either list (`list_file.c:2917-2927`), then leader destroys unchained `list_id` |
| `FinishLoop` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:681` `lists.clear ()` | single-owner vector clear after loop completes |
| `AfterNoTmp` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:682,712` `if (tmp_merged_list != nullptr)` skipped -> `return error` | single-owner check |
| `AfterCloseDest` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:686-689` `if (dest->last_pgptr != nullptr) { qfile_close_list (thread_p, dest); }` | single-owner page unfix on `dest` before `qfile_connect_list` |
| `AfterConnectDestOk` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:690` `qfile_connect_list (thread_p, dest, tmp_merged_list) == NO_ERROR` | fixes both private temp pages while `~tranInterrupted`, appends `tmp_merged_list` chain onto `dest->dependent_list_id` |
| `AfterConnectDestFail` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:690-696` `qfile_connect_list != NO_ERROR -> error = ER_FAILED; qfile_destroy_list (tmp_merged_list); QFILE_FREE_AND_INIT_LIST_ID` | fails before mutating `dest` or `tmp_merged_list`, then recursively destroys `tmp_merged_list` and all its `dependent_list_id`s (`list_file.c:2096-2100`) |
| `AfterMoveToEmptyDestOk` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:698-710` destroy empty `dest` (if `type_cnt > 0`), `qfile_copy_list_id (dest, tmp_merged_list, true, QFILE_MOVE_DEPENDENT) == NO_ERROR`, `QFILE_FREE_AND_INIT_LIST_ID (tmp_merged_list)` | single-owner ownership transfer; `+1` in `qfile_copy_list_id` and `-1` in `QFILE_FREE_AND_INIT_LIST_ID` cancel cleanly |
| `AfterMoveToEmptyDestOom` | `src/query/parallel/px_scan/px_scan_result_handler.cpp:700-709` destroy empty `dest` (if `type_cnt > 0`), `qfile_copy_list_id` OOM -> `error = ER_FAILED; qfile_destroy_list (tmp_merged_list); QFILE_FREE_AND_INIT_LIST_ID` | `qfile_copy_list_id` clears `dest` without incrementing count (`list_file.c:626-639`), then leader destroys `tmp_merged_list` chain |
| `QueryCleanup` | `src/query/query_executor.c:26892` `qexec_clear_xasl (thread_p, xasl, true, false)` -> `qfile_destroy_list (thread_p, dest)` and exit check `query_executor.c:26939` | single-owner teardown of `dest` and its `dependent_list_id` chain after `read ()` returns |
| `qlistCount` | `thread_get_main_thread (thread_p)->m_qlist_count` (`src/thread/thread_entry.hpp:350`, updated in `qfile_update_qlist_count` `list_file.c:7680-7697`) | `std::atomic_int` fetch_add; all scan workers already finished before `merge_list_ids` (`active_results == 0`) |
| `doubleRetire` | ghost: retiring a temp file whose `fileState # "alive"` (models `file_tempcache_pop_tran_file` `assert_release(false)` at `file_manager.c:9822`) | ghost flag |

Callers of `merge_list_ids`: `parallel_scan::result_handler<MERGEABLE_LIST>::read ()` at `px_scan_result_handler.cpp:796` (`m_.writer_results` -> `m_xasl->list_id`) and `:819` (`m_.hgby_results` -> `agg_hash_context->part_list_id`). Both callers are entered only after `m_.active_results == 0` (all scan workers finalized), and on `!= NO_ERROR` both return `S_ERROR`, after which `manager::end ()` calls `read_finalize ()` (cleaning any unmerged sibling vector) and `qexec_execute_query ()` calls `qexec_clear_xasl ()` (`QueryCleanup`).

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | variable domains | -- |
| `NoListLeak` | invariant | at `phase = "cleaned"`, `qlistCount = InitQlistCount`, all lists in `{"none", "freed"}`, all files in `{"none", "retired"}` | C1 |
| `NoDoubleDestroy` | invariant | `~doubleRetire` | C2 |
| `NoSilentTruncation` | invariant | at `phase \in {"done", "cleaned"}`, `connectFailed => errCode = "err"` | C3 |
| `SuccessCompleteness` | invariant | at `phase = "done" /\ errCode = "ok"`, every non-empty list is in `dest`'s chain and every empty worker list is freed and retired | C4 |
| `IndInv` | inductive invariant | implies C1-C4; checked by Apalache (`--cinit=CInit --length=1`) for all `InitQlistCount \in Nat` | C1, C2, C3, C4 |

## Fault model

| Fault | Modeled as / Reason not applicable |
|---|---|
| error return | `LoopConnectFail`, `AfterConnectDestFail` (`qfile_connect_list` failing on transaction interrupt), `AfterMoveToEmptyDestOom` (`qfile_copy_list_id` OOM). Non-interrupt transient `pgbuf_fix` error (e.g., `ER_PB_ALL_BUFFERS_FIXED` followed by a buffer-pool hit on a later list) is not modeled in `LoopConnectFail` because continuing the loop without checking `error == NO_ERROR` is pre-existing in `merge_list_ids` (see review report finding on `list_file.c:2951` `ASSERT_NO_ERROR_OR_INTERRUPTED ()`). |
| interrupt / query cancel | `TranInterrupt`: nondeterministic action enabled at any point during `loop` or `after_loop` (models `px_query_task.cpp:116` `logtb_set_tran_index_interrupt`). |
| lock timeout, deadlock victim | N/A: `merge_list_ids` acquires no lock-manager locks; it only latches private temp-file pages. |
| conditional latch failure | N/A: `qmgr_get_old_page` uses `PGBUF_UNCONDITIONAL_LATCH` (`query_manager.c:2702`). |
| OOM | `AfterMoveToEmptyDestOom` (`qfile_copy_list_id` `malloc` / `qfile_type_list_copy` failure). |
| crash / `kill -9` | N/A: temp list files live in temporary volumes discarded on server restart; `m_qlist_count` is process memory. |
| spurious wakeup | N/A: `merge_list_ids` runs after the `m_result_cv` wait (`active_results == 0`) has already finished. |
| concurrent DML | N/A: temp list files are query-private; no other transaction accesses them. |
| vacuum | N/A: temp list files hold no MVCC versions. |
| checkpoint, page flush, page replacement | Modeled implicitly: `qmgr_get_old_page` re-fixes pages from disk/buffer pool on every `qfile_connect_list`. |
| HA log apply | N/A: temp list files are not logged or replicated. |
| nested statement (SP SQL from client) | N/A: `merge_list_ids` does not read the READ COMMITTED statement snapshot. |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `PxScanMergeList.mutant-pre-fix-loop.cfg` | Omits `qfile_destroy_list` + `QFILE_FREE_AND_INIT_LIST_ID` on loop `qfile_connect_list` failure (merge-base `bed13689eb` behavior at line 665) | `violation NoListLeak` | C1 |
| `PxScanMergeList.mutant-pre-fix-dest.cfg` | Omits `qfile_destroy_list` + `QFILE_FREE_AND_INIT_LIST_ID` on dest `qfile_connect_list` failure (merge-base `bed13689eb` behavior at line 690) | `violation NoListLeak` | C1 |
| `PxScanMergeList.mutant-no-destroy-on-copy-fail.cfg` | Omits `qfile_destroy_list (tmp_merged_list)` when `qfile_copy_list_id` fails with OOM (line 707) | `violation NoListLeak` | C1 |
| `PxScanMergeList.mutant-partial-chain-on-fail.cfg` | `qfile_connect_list` chains `list_id` onto `tmp_merged_list` before failing while `merge_list_ids` also destroys `list_id` | `violation NoDoubleDestroy` | C2 |
| `PxScanMergeList.mutant-no-error-on-connect-fail.cfg` | Omits `error = ER_FAILED` on `qfile_connect_list` failure | `violation NoSilentTruncation` | C3 |
| `PxScanMergeList.mutant-skip-empty-destroy.cfg` | Omits destroying empty worker list (`tuple_cnt == 0`, line 676) | `violation SuccessCompleteness` | C4 |

## Witnesses

| cfg | Reached state |
|---|---|
| `PxScanMergeList.witness-loop-connect-fail.cfg` | `LoopConnectFail` fired, `errCode = "err"`, cleaned up with `qlistCount = InitQlistCount` |
| `PxScanMergeList.witness-dest-connect-fail.cfg` | `AfterConnectDestFail` fired, `errCode = "err"`, cleaned up with `qlistCount = InitQlistCount` |
| `PxScanMergeList.witness-success-merge.cfg` | `AfterConnectDestOk` fired, `errCode = "ok"` with non-empty `dest` and merged worker lists |
| `PxScanMergeListTrace.witness-trace-ok.cfg` | Recorded normal parallel scan run from instrumented PR #8793 build (`49ea25ec4e`) accepted |
| `PxScanMergeListTrace.witness-trace-fail.cfg` | Recorded `CBRD-28416` interrupted `UNION ALL` run hitting `LoopConnectFail` from instrumented PR #8793 build (`49ea25ec4e`) accepted |
| `PxScanMergeListTrace.reject-swapped.cfg` | Corrupted trace (events swapped with renumbered `seq`, P85) refused by trace spec |

## Dead expressions (pass cfg)

| Line | Why never evaluated |
|---|---|
| PxScanMergeList.tla:109 | `Mutant = "skip_empty_destroy"` branch in `LoopDestroyEmpty` |
| PxScanMergeList.tla:110 | `Mutant = "skip_empty_destroy"` UNCHANGED clause in `LoopDestroyEmpty` |
| PxScanMergeList.tla:157 | `Mutant = "pre_fix_loop"` branch in `LoopConnectFail` |
| PxScanMergeList.tla:158 | `Mutant = "pre_fix_loop"` UNCHANGED clause in `LoopConnectFail` |
| PxScanMergeList.tla:163 | `Mutant = "partial_chain_on_fail"` `doubleRetire'` in `LoopConnectFail` |
| PxScanMergeList.tla:164 | `Mutant = "partial_chain_on_fail"` `fileState'` in `LoopConnectFail` |
| PxScanMergeList.tla:165 | `Mutant = "partial_chain_on_fail"` `listLoc'` in `LoopConnectFail` |
| PxScanMergeList.tla:166 | `Mutant = "partial_chain_on_fail"` `qlistCount'` in `LoopConnectFail` |
| PxScanMergeList.tla:231 | `Mutant = "pre_fix_dest"` `listLoc'` in `AfterConnectDestFail` |
| PxScanMergeList.tla:233 | `Mutant = "pre_fix_dest"` UNCHANGED clause in `AfterConnectDestFail` |
| PxScanMergeList.tla:274 | `Mutant = "no_destroy_on_copy_fail"` `doubleRetire'` in `AfterMoveToEmptyDestOom` |
| PxScanMergeList.tla:275 | `Mutant = "no_destroy_on_copy_fail"` `fileState'` in `AfterMoveToEmptyDestOom` |
| PxScanMergeList.tla:277 | `Mutant = "no_destroy_on_copy_fail"` `listLoc'` in `AfterMoveToEmptyDestOom` |
| PxScanMergeList.tla:281 | `Mutant = "no_destroy_on_copy_fail"` `qlistCount'` in `AfterMoveToEmptyDestOom` |

## Bounds and limits

- TLC main cfg: `N = 3`, `InitQlistCount = 0`; scale cfg: `N = 4`, `InitQlistCount = 2`.
- Apalache inductive check (`PxScanMergeList.apalache-indinv.cfg`): `N = 3` (fixed worker-list set size), `InitQlistCount \in Nat` (unbounded enter count), `Mutant = "none"`.
- TLAPS: TLAPS 요청 없음 (P48).
- Scope boundary: models `merge_list_ids ()` in `px_scan_result_handler.cpp:651-713` under `ER_INTERRUPTED` and OOM. It does not model `BUILDVALUE_OPT::finalize_node` (`px_scan_result_handler.cpp:2386, 2451, 2520`) or non-interrupt transient `pgbuf_fix` errors (both are outside PR #8793's diff and noted separately in the review report).

## Result

- 2026-11-30, `tools/tla/tla-check .claude/review/PR-8793/tla/px-scan-merge-list`, toolchain `/nix/store/mcnrlar201f0kiwhaz2d8pfxhbl6h3zb-tla-tools`: `RESULT: OK`.
- Run dir: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/px-scan-merge-list-20261130-174833-2469526`.
- TLC: main `947/650` states (depth 8, 2s), scale `N=4, InitQlistCount=2` `2317/1616` states (depth 9, 2s); 6/6 mutants rejected (`NoListLeak` x3, `NoDoubleDestroy`, `NoSilentTruncation`, `SuccessCompleteness`); 3/3 model witnesses reached.
- Apalache inductive check (`PxScanMergeList.apalache-indinv.cfg`, `--cinit=CInit --length=1`, `N=3`, `InitQlistCount \in Nat`): PASS (10s).
- TLAPS: TLAPS 요청 없음 (P48).
- Trace validation: instrumented optdebug build of PR #8793 HEAD `49ea25ec4ed925fc18c76569adad3ab03f6fcfc6` (`libcubrid.so.11.5` sha256 `2d7e24549fd5bbca84866efff9466751c933f7bcb105e696ca2d87db0ba3eca9`); accepted 2 recorded runs (`OkRun` 17/14 states depth 8, `FailLoopRun` 10/9 states depth 8), refused 1 corrupted run (`CorruptSwappedRun` 6/5 states depth 4).
- Spec sha256:
  - `dbf8e6d2583462005be438bf558e954cbd55f98e29b4e52c1ce6ce566c75315b  PxScanMergeList.tla`
  - `c6a586b7379548ebda77cf9ccd04e738a67053914a50c958c2f4e1f8a38b47ae  PxScanMergeListTrace.tla`
  - `1128f55100e995eabee167e6b62bfcd7c9415b15540108affe12163634c58740  PxScanMergeListTraceData.tla`
