# PxCloneSource — the XASL a parallel worker clones (PR 8968, CBRD-28602 / CBRD-28655)

Engine: CUBRID/cubrid#8968 head `4cdc9ff553` (merge-base `cad1c980b0`). Review worktree
`~/dev/cubrid-worktree/pr8968-review`; instrumented trace builds `pr8968-tla-head` / `pr8968-tla-base`
(scratch, thrown away). TLAPS 요청 없음.

## Claim and sources

| Claim | Sentence | Source |
|---|---|---|
| C1 | A worker of a cached query clones the entry its main thread executes, never another plan found by the query's XASL_ID, even when the SQL is recompiled while the query runs. | CBRD-28655 Expected Result (COUNT 162000), PR description "CBRD-28655 TO-BE", `xcache_clone_fixed_entry ()` header note |
| C2 | A worker of a one-shot query unpacks the query's own stream (`QMGR_QUERY_ENTRY.xasl_unpack_info`), never the stream the main thread's `xasl_unpack_info_ptr` names at the moment (a partition expression the pruning frees). | CBRD-28602 Expected Result ("워커가 리더 질의의 수명 안에서만 XASL 을 복제"), PR description "CBRD-28602 TO-BE", comment in `qmgr_process_query ()` |
| C3 | No thread reads a freed cache entry, a freed one-shot unpack info, or a freed partition stream; no NULL unpack info is dereferenced. | CBRD-28602 Expected Result ("서버가 죽지 않는다"), PR Remarks (자기 리뷰) |
| C4 | Every fix of an entry has exactly one holder and one unfix: the worker's fix (the CAS in `xcache_clone_fixed_entry ()`) pairs with its `xcache_unfix ()` in finalize, and a failed clone unfixes inside the function. | PR description ("고정·해제 짝: 성공 시 워커 정리에서 해제, 클론 얻기 실패 시 함수 안에서 해제"), `xcache_clone_fixed_entry ()` return comment |
| C5 | When every thread is done, nothing stays fixed, a recompiled or deleted entry is gone, and the one-shot unpack info is freed. | change correctness (no leak); `xcache_unfix ()` last-unfix delete |
| C6 | The asserts the change adds hold: the fix count is not 0 when a worker fixes the main thread's entry; a one-shot query has its unpack info when its scan opens. | `xcache_clone_fixed_entry ()` `assert ((cache_flag & XCACHE_ENTRY_FIX_COUNT_MASK) != 0)`, `manager::open ()` `assert (false)` branch |
| C7 | The query ends (the main thread's wait for its workers returns). | change correctness (no deadlock) |
| C8 | The main thread frees the one-shot info and unfixes its entry only after every worker it pushed ended. | PR description ("메인 스레드가 워커보다 늦게 고정을 푸는 순서"), comment "the workers that unpacked it again ended with the clear above" |

## Refinement map

| Model step | Code (head 4cdc9ff553) | Shared state | One step because |
|---|---|---|---|
| `M_begin` cached | `xqmgr_execute_query ()` -> `xcache_find_xasl_id_for_execute ()` -> `xcache_find_sha1 ()` -> `xcache_compare_key ()` CAS fix+1; `query_p->xasl_ent = xasl_cache_entry_p` | `xasl_id.cache_flag` | the CAS is one atomic; `xasl_ent` is written by M before any worker exists |
| `M_begin` one-shot | `xqmgr_prepare_and_execute_query ()` -> `qmgr_process_query ()` `stx_map_stream_to_xasl ()` | M's private heap (I) | private to M until published |
| `M_setinfo` | `qmgr_process_query ()`: `set_xasl_unpack_info_ptr (thread_p, xasl_buf_info)`, `query_p->xasl_unpack_info = xasl_buf_info` | `thread_p->xasl_unpack_info_ptr`, `QMGR_QUERY_ENTRY.xasl_unpack_info` | two plain stores by M before any worker exists (push publishes them) |
| `M_open` | `parallel_scan::manager::open ()` (`h == 0 && xasl_unpack_info == nullptr` -> `assert (false)`), `hjoin_p2_px_try_start ()`, `hjoin_px_exchange_promote ()` (serial when NULL) | read of the query entry | M-local read |
| `M_run` push | `manager::start_tasks ()` -> `worker_manager::push_task ()` `m_active_tasks.fetch_add` then enqueue | `m_active_tasks` | one atomic; the enqueue publishes M's earlier stores |
| `M_run` swap / restore | `stx_map_stream_to_func_pred ()`: `stx_init_xasl_unpack_info ()` sets the thread pointer to P; `set_xasl_unpack_info_ptr (thread_p, unpack_info_p_orig)` | `thread_p->xasl_unpack_info_ptr` of M | one plain store each |
| `M_run` pfree | `partition_load_partition_predicate ()` `pr_clear_value (&val)` frees the expression stream | P's stream | one free |
| `M_run` interrupt | `manager::start_tasks ()` stop on error / interrupt | push stops | M-local decision |
| `M_join` | `worker_manager::release_workers ()` -> `wait_workers ()` spin until `m_active_tasks == 0` | `m_active_tasks` | the final acquire load that sees 0 |
| `M_null`, `M_free` | `qmgr_process_query ()` end: `query_p->xasl_unpack_info = NULL`, `free_xasl_unpack_info ()` | query entry, I | plain store, free |
| `M_unfix` | `xqmgr_execute_query ()` end: `xcache_retire_clone ()`, `xcache_unfix ()` CAS fix-1 (delete when last and flagged) | `cache_flag` | the CAS; retire reads the entry under its clones mutex while M's own fix holds it |
| `W_start` | `cubthread` pool runs the task: `task::execute ()` -> `initialize ()` | none | worker-local |
| `W_clone` cached | `task::clone_xasl ()` / `hjoin_p2_worker_task::clone_xasl ()` / `hjoin_exch_worker_task::clone_xasl ()` under `m_px_lock_mutex` -> `xcache_clone_fixed_entry ()` CAS fix+1 on `m_query_entry->xasl_ent` | `cache_flag` | one atomic CAS (the loop retries until one succeeds) |
| `W_clone` one-shot | same functions: `stx_map_stream_to_xasl (..., m_query_entry->xasl_unpack_info->packed_xasl, ...)` | query entry, I | the two loads of the pointer read the same value (written only before push and after join) |
| `W_get` | `xcache_get_clone ()`: pop a cached clone under `cache_clones_mutex`, or unpack `xcache_entry->stream`; on error `xcache_unfix ()` in `xcache_clone_fixed_entry ()`; then `m_xasl_cache_entry = ...xasl_ent` | entry clones, stream | the clone pop is one mutex section; the error unfix is one CAS |
| `W_run` | the scan on the clone (`loop ()`) | clone | private clone |
| `W_retire` | `finalize ()`: `xcache_retire_clone ()` under `cache_clones_mutex` | entry clones | one mutex section |
| `W_unfix` | `finalize ()`: `xcache_unfix (m_xasl_cache_entry)` | `cache_flag` | one CAS |
| `W_pop` | `task::retire ()` -> `worker_manager::pop_task ()` `m_active_tasks.fetch_sub` | `m_active_tasks` | one atomic |
| `R_find` | another session's `xcache_insert ()` -> `insert_given ()` finds E1 -> `xcache_compare_key ()` CAS fix+1 | `cache_flag` | one CAS |
| `R_tbr` | `xcache_insert ()` CAS `| XCACHE_ENTRY_TO_BE_RECOMPILED` | `cache_flag` | one CAS |
| `R_insert` | `xcache_insert ()` `insert_given ()` of E2 (fix 1, `time_stored` of E1) | hash, E2 | lock-free insert, one step |
| `R_rec` | `xcache_insert ()` CAS to `(fix) | XCACHE_ENTRY_WAS_RECOMPILED` | `cache_flag` | one CAS |
| `R_unfix1`, `R_unfix2` | `xcache_unfix (to_be_recompiled)`, the prepare's unfix of E2 | `cache_flag` | one CAS each |
| `R_look`, `R_lookun` | the other session's PREPARE: `xqmgr_prepare_query ()` -> `xcache_find_sha1 ()` fix and unfix of E1 (seen in every recorded run before the recompile) | `cache_flag` | one CAS each |
| `R_exec`, `R_exun` | the other session's EXECUTE of E2: `xqmgr_execute_query ()` fix and unfix | `cache_flag` | one CAS each |
| `D_loop` | `xcache_drop_all ()` / `xcache_invalidate_entries ()` / cleanup -> `xcache_entry_mark_deleted ()` CAS | `cache_flag` | one CAS |

Callers of the protocol entry points (code-index at head): `xcache_clone_fixed_entry ()` — `task::clone_xasl ()` (px_scan_task.cpp), `hjoin_p2_worker_task::clone_xasl ()`, `hjoin_exch_worker_task::clone_xasl ()`; `xcache_get_clone ()` — `xcache_find_xasl_id_for_execute ()`, `xcache_clone_fixed_entry ()`; `QMGR_QUERY_ENTRY.xasl_unpack_info` readers — the three `clone_xasl ()`, `manager::open ()`, `hjoin_p2_px_try_start ()`, `hjoin_px_exchange_promote ()`; writers — `qmgr_allocate_query_entry ()` (NULL), `qmgr_process_query ()` (set, NULL). `xcache_find_xasl_id_for_execute ()` has one caller left: `xqmgr_execute_query ()`.

## Fault model

| Fault | Modeled | Where / why not |
|---|---|---|
| error return | yes | `W_get` error branch (`xcache_get_clone ()` / `stx_map_stream_to_xasl ()` failure); `xasl_find_by_id ()` returning NULL keeps the fix and the clone and goes to finalize like the success path (no shared state differs) |
| interrupt / query cancel | yes | `M_run` interrupt: no more pushes; pushed workers still run initialize/finalize (`task::execute ()` calls `finalize ()` on an initialize error), M still joins |
| lock timeout, deadlock victim | n/a | the change takes no lock; the lookup it removed took the class locks M already holds |
| conditional latch failure | n/a | no page latch in the mapped code |
| OOM | yes | the `W_get` error branch (clone unpack allocates) |
| crash / kill -9 | n/a | nothing durable; the cache and the query entries are volatile |
| spurious wakeup | n/a | `wait_workers ()` spins on the atomic, no condition wait |
| concurrent DML | n/a | the clone source does not depend on data |
| vacuum | n/a | no MVCC version read in the mapped code |
| checkpoint, page flush, page replacement | n/a | no page in the mapped code |
| HA log apply | n/a | no replicated state |
| nested statement (SP SQL) | n/a for the model | a nested statement runs its own `qmgr_process_query ()` with its own query entry; on develop it overwrote M's thread pointer (not restored), which C2's mutant `threadptr` covers as a foreign or stale pointer |
| recompile of the same SQL | yes | process R (`xcache_insert ()` recompile path) |
| cache invalidation | yes | process D (`xcache_entry_mark_deleted ()` from `xcache_drop_all ()`), up to two marks, cached queries only (a one-shot query's workers never touch the cache); it skips E1 between R's find and R's TBR CAS, where `xcache_insert ()` asserts on a deleted entry on develop as well |
| partition pruning on M | yes | `M_run` swap/restore/pfree, `MaxPrune` times, one-shot queries only: a cached query's workers never read the thread pointer (develop or head), so a swap there touches no claim |

Fairness: weak fairness on M and on every worker (the worker pool runs every pushed task; `wait_workers ()` spins). R and D are environment processes without fairness; each can stop (R by `goto Done` at `R_find`, D by its exit branch).

## Properties

`NoWrongPlan` (C1), `NoForeignStream` (C2), `NoUseAfterFree`, `NoNullDeref` (C3), `FixBalance`, `AliveWhileFixed` (C4), `NoLeakAtEnd` (C5), `NoAssert` (C6), `MainFinishes` (C7, liveness cfg), `MainUnfixLast` (C8). `IndInv` holds all of them as conjuncts.

## Mutants

| cfg | Mutant | Removes | Kills | Claim |
|---|---|---|---|---|
| `mutant-lookup` | `lookup` | develop: the worker looks the entry up by XASL_ID (`xcache_find_xasl_id_for_execute ()`) | `NoWrongPlan` | C1 |
| `mutant-threadptr` | `threadptr` | develop: the worker reads `main_thread_p->xasl_unpack_info_ptr` | `NoForeignStream` | C2 |
| `mutant-count-at-start` | `count_at_start` | `push_task ()` counts at push: the join waits only for started tasks | `NoUseAfterFree` | C3 |
| `mutant-no-join` | `no_join` | the wait for workers before the free and the unfix | `MainUnfixLast` | C8 |
| `mutant-null-before-join` | `null_before_join` | the NULL store placed after the join | `NoNullDeref` | C3 |
| `mutant-info-after-push` | `info_after_push` | the store of `xasl_unpack_info` before the scan opens | `NoAssert` | C6 |
| `mutant-no-unfix-on-err` | `no_unfix_on_err` | the unfix in `xcache_clone_fixed_entry ()` on a clone error | `FixBalance` | C4 |
| `mutant-entry-before-clone` | `entry_before_clone` | `m_xasl_cache_entry` assigned only after a successful clone (finalize unfixes again) | `FixBalance` | C4 |
| `mutant-no-worker-fix` | `no_worker_fix` | the CAS fix+1 (finalize's unfix kept) | `FixBalance` | C4 |
| `mutant-leak` | `no_unfix_on_err` | the unfix of a failed clone, seen at the end | `NoLeakAtEnd` | C5 |
| `mutant-lost-pop` | `lost_pop` | the pop of a task whose clone failed (`task::retire ()` always runs) | `MainFinishes` (liveness) | C7 |

Code mutants (P90): the merge-base build `cad1c980b0`, instrumented the same way, is the code mutant of the change's two guards (`lookup`, `threadptr`): its runs are accepted by those model mutants and refused by the head model (trace cfgs below), and they change the result (28655: 180000 for 162000; 28602: abort). The other guards (the NULL store after the join, the unfix of a failed clone, `m_xasl_cache_entry` set after success, the two asserts) change no result of a run without fault injection; they are killed by the model mutants above and by C4 and C8, which come from the PR's own text.

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-recompiled-during-clone` | a worker clones its main thread's entry after R marked it was-recompiled (the CBRD-28655 window) |
| `witness-deleted-during-clone` | a worker clones its main thread's entry after D marked it deleted |
| `witness-read-in-swap` | a one-shot worker reads the query's info while M's pointer names P (the CBRD-28602 window) |
| `witness-main-deletes` | M's unfix is the last and deletes its recompiled or deleted entry |
| `witness-clone-err` | a worker's clone fails and the worker still ends |

## Trace validation

Instrumented scratch worktrees `pr8968-tla-head` (`4cdc9ff553`) and `pr8968-tla-base` (`cad1c980b0`), optdebug, instrumentation adds lines only (`.git_ignored_dir/scratch/pr8968/instr/instrument.py`; 52 / 50 added lines, 0 removed). Events (`TLATRACE`, one global seq): `Fix` (`xcache_compare_key ()` after the CAS), `WFix` (`xcache_clone_fixed_entry ()` after the CAS), `Unfix` (`xcache_unfix ()` after the CAS, `del=`), `Insert`/`TBR`/`Recompiled` (`xcache_insert ()`), `Mark` (`xcache_entry_mark_deleted ()`), `SetInfo`/`Null`/`Free` (`qmgr_process_query ()`), `Push` (before the fetch_add), `Pop` (before the fetch_sub), `Join` (after the `wait_workers ()` loop), `Swap`/`Restore` (`stx_map_stream_to_func_pred ()`), `PFree` (`partition_load_partition_predicate ()`), `WRead`/`WClone`/`WCloneOne` (`task::clone_xasl ()`). Hooks, env-gated and off by default: `CUBRID_TLA_CLONE_DELAY_FILE` holds every worker 5 s at the start of `clone_xasl ()`; `CUBRID_TLA_PRUNE_FILE` makes the workers after the first wait (10 s max) until the px main thread swaps its pointer, and that thread wait (3 s max) until a worker cloned. `norm_trace.py` maps threads to M, w1..w4, R, D and entries to E1 (M's), E2 (R's insert).

| Run | Build | Scenario | Events | Accepted by | Refused by |
|---|---|---|---|---|---|
| `HeadC1Run`..`HeadC3Run` | head | cached, workers held 5 s while R recompiles (28655) | 34 each | Mutant `none` | |
| `HeadD1Run` | head | the same plus `cubrid plandump -d` (D marks E1 and E2) | 36 | Mutant `none` | |
| `HeadP1Run` | head | one-shot, row-by-row gather, unarmed | 26 | Mutant `none` | |
| `HeadP2Run`..`HeadP4Run` | head | one-shot, workers clone while M is swapped (28602) | 26 each | Mutant `none` | |
| `BaseC1Run` | merge-base | 28655 scenario (workers fix E2, COUNT 180000) | 34 | Mutant `lookup` | Mutant `none` |
| `BaseP2Run` | merge-base | 28602 scenario (w2 reads P, server aborts) | 14 | Mutant `threadptr` | Mutant `none` |
| `CorruptOrderRun` | head c1, edited | w4's `WFix` moved ahead of its `Push` | 34 | | Mutant `none` |
| `CorruptDelRun` | head d1, edited | M's last unfix logged `del=0` | 36 | | Mutant `none` |

Covered actions: every action of the map except the fault branches `W_get` error (OOM in the clone; no injection) and `M_run` interrupt (no run interrupted a pushing main thread); both are checked by TLC only. Recorded runs reach `W_clone` with a was-recompiled entry (`witness-recompiled-during-clone`), with a deleted entry (`witness-deleted-during-clone`), a one-shot read during M's swap (`witness-read-in-swap`), and M's unfix deleting its entry (`witness-main-deletes`), as the TLC witnesses do.

## Dead expressions

Lines of the translation TLC never evaluated in the pass cfgs (`PxCloneSource.cfg`, `.scale-3-workers`, `.live`), each explained:

| Line | Expression | Why it never fires |
|---|---|---|
| PxCloneSource.tla:543 | `M_setinfo` keeps `qinfo` | mutant `info_after_push` only |
| PxCloneSource.tla:555 | `M_open` `assertFail' = TRUE` | violation ghost (C6): `qmgr_process_query ()` stores `xasl_unpack_info` before `qexec_execute_query ()` opens any scan |
| PxCloneSource.tla:603 | `M_late` `qinfo' = "I"` | mutant `info_after_push` only |
| PxCloneSource.tla:615 | `M_prejoin` `qinfo' = "none"` | mutant `null_before_join` only |
| PxCloneSource.tla:666, PxCloneSource.tla:667 | `M_unfix` on a freed entry | violation ghost (C3): M's own fix keeps `qent` alive (`AliveWhileFixed`) |
| PxCloneSource.tla:707, PxCloneSource.tla:708, PxCloneSource.tla:709, PxCloneSource.tla:710, PxCloneSource.tla:711, PxCloneSource.tla:712 | `W_clone` lookup by XASL_ID | mutant `lookup` only (develop) |
| PxCloneSource.tla:715, PxCloneSource.tla:717, PxCloneSource.tla:718, PxCloneSource.tla:719, PxCloneSource.tla:720 | `W_clone` without the CAS | mutant `no_worker_fix` only |
| PxCloneSource.tla:723 | `W_clone` CAS on a freed entry | violation ghost (C3, C8): M's fix is held from `M_begin` to `M_unfix`, after the join |
| PxCloneSource.tla:727 | `W_clone` fix count 0 | violation ghost (C6): M's fix (the assert in `xcache_clone_fixed_entry ()`) |
| PxCloneSource.tla:736, PxCloneSource.tla:737, PxCloneSource.tla:739, PxCloneSource.tla:741, PxCloneSource.tla:743, PxCloneSource.tla:744, PxCloneSource.tla:746, PxCloneSource.tla:748, PxCloneSource.tla:749, PxCloneSource.tla:750 | `W_clone` through M's thread pointer | mutant `threadptr` only (develop) |
| PxCloneSource.tla:752, PxCloneSource.tla:753 | `W_clone` NULL `xasl_unpack_info` | violation ghost (C3): set before push, NULLed after the join |
| PxCloneSource.tla:757 | `W_clone` freed I | violation ghost (C3): I is freed after the join |
| PxCloneSource.tla:775 | `W_get` freed entry | violation ghost (C3) |
| PxCloneSource.tla:782, PxCloneSource.tla:783 | `W_get` error without unfix | mutant `no_unfix_on_err` only |
| PxCloneSource.tla:786, PxCloneSource.tla:787, PxCloneSource.tla:789, PxCloneSource.tla:791, PxCloneSource.tla:792, PxCloneSource.tla:793, PxCloneSource.tla:794 | `W_get` error keeping `m_xasl_cache_entry` | mutant `entry_before_clone` only |
| PxCloneSource.tla:796, PxCloneSource.tla:797 | `W_get` error unfix of a freed entry | violation ghost (C3) |
| PxCloneSource.tla:799 | the worker's error unfix deletes the entry | never: M still holds its fix between push and join (C8); the code fact is that `xcache_clone_fixed_entry ()` runs inside `task::initialize ()`, which `wait_workers ()` waits for |
| PxCloneSource.tla:810 | `W_get` no-op branch | cached: mutants `lookup` / `no_worker_fix` only; one-shot: only after a NULL or foreign read, which are violation ghosts |
| PxCloneSource.tla:822, PxCloneSource.tla:837 | `W_run` / `W_retire` on a freed entry | violation ghosts (C3) |
| PxCloneSource.tla:854, PxCloneSource.tla:855 | `W_unfix` of a freed entry | violation ghost (C3) |
| PxCloneSource.tla:857 | the worker's finalize unfix deletes the entry | never: the worker unfixes in `finalize ()` before `task::retire ()` pops it, and M unfixes after `wait_workers ()` sees the pop (C8); every recorded run shows the worker unfixes with `del=0` and M's with `del=1` when flagged |
| PxCloneSource.tla:875 | `W_pop` without the decrement | mutant `lost_pop` only |
| PxCloneSource.tla:902, PxCloneSource.tla:903, PxCloneSource.tla:959, PxCloneSource.tla:960, PxCloneSource.tla:977, PxCloneSource.tla:978, PxCloneSource.tla:1007, PxCloneSource.tla:1008 | R's unfix of a freed entry | violation ghosts (C3): R's own fix keeps the entry alive |

## Bounds

- Main and witness/mutant cfgs: Workers = {w1, w2}, MaxPrune = 1, D up to 2 marks, one recompile by R; both query kinds (Init chooses `kind`).
- Scale: Workers = {w1, w2, w3} (C8 says "every worker"), MaxPrune = 1.
- Liveness (`live`): Workers = {w1, w2}, MaxPrune = 1, PROPERTY `MainFinishes` alone (P68).
- IndInv inductiveness: Apalache, Workers fixed to {w1, w2} by CInit, MaxPrune over every natural.
- Trace cfgs: Workers = {w1..w4} (the runs' four workers), MaxPrune = 2 (the one-shot runs swap twice).
- Not covered: the hash-join exchange worker (`hjoin_exch_worker_task::clone_xasl ()`) runs the same `xcache_clone_fixed_entry ()` and query-entry read as the modeled worker but no recorded run reached it; the p2 hash-join worker ran on the PR build (14 `WFix` events, results equal to develop) without a trace check.

## Result

- 2026-12-08, `tools/tla/tla-check --workers 8 .claude/review/PR-8968/tla/px-clone-source`: `RESULT: OK`, run dir `.git_ignored_dir/scratch/tla/px-clone-source-20261208-181111-1646618`.
- `PxCloneSource` 1,352,881 / 304,710 states, depth 39; `scale-3-workers` 21,672,802 / 4,033,446, depth 47; `live` (MainFinishes) pass; 11 mutant cfgs violated as expected; 5 witnesses reached; Apalache `PxCloneSourceInd.apalache-indinv` pass (303 s; the first draft's one CTI was unreachable, `M_unfix` with I still allocated, and IndInv gained the conjunct); 14 trace cfgs as expected (10 accepted runs, 4 refused).
- TLAPS 요청 없음.
- Spec sha256 (summary.txt): `PxCloneSource.tla` 5ff47a7b518d..., `PxCloneSourceInd.tla` 2f873b55bd3d..., `PxCloneSourceTrace.tla` e1b4ea1385b7..., `PxCloneSourceTraceData.tla` e1a6f3c9f73a....
- Traces ran on instrumented optdebug builds of `4cdc9ff553` (libcubrid.so.11.5 sha256 `c4504d5ef202...`) and `cad1c980b0` (`f5eb3cf1f261...`).
