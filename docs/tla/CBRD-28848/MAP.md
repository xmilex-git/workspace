# CBRD-28848 Runtime Memory Manager — Formal Design Spec

trace-exempt: design before implementation (abstract spec built during grill-with-tla; implementation trace validation will follow coding)

## Claim and sources

| Claim | Kind | Statement | Source |
|---|---|---|---|
| C1 | safety | `C1_AccountingExact`: Global runtime memory counters (`gUntunable`, `gTunable`, `gFreeable`, `gGranted`) equal exact per-thread sums, and reported total runtime memory includes per-thread retained freeable memory (no double count, no omitted cache). | CBRD-28848 Q2=A, Q5=A (confirmed) + PR #9229 review #5/#13 |
| C2 | safety | `C2_GrantBounded`: Every thread's active tunable work memory stays within its grant, and total pre-reserved grants stay bounded by `max(SoftTarget + (NumActive - 1) * Floor, NumActive * Floor)` (no N×OpMax concurrent stampede). The manual policy reserves nothing and is outside of the claim. In the code a manual area reserves again after a switch to auto; the model leaves it out (it keeps its size). | CBRD-28848 Q2=A, Q5=A (confirmed) + PR #9229 review #8 |
| C3 | safety | `C3_IdleClean`: An idle thread holds zero query memory (`untunable=0`, `tunable=0`, `grant=0`) and retains at most `RetainCap` in its per-thread freeable pool. | CBRD-28848 Q2, Q6=C (confirmed) |
| C4 | safety | `C4_ReclaimBeforeAbort`: Hard-limit enforcement (`runtime_memory_limit`) never initiates Stage 2 query abort while active non-freeable memory is at or below the limit (`gUntunable + gTunable <= HardLimit`, i.e. `total - freeable <= HardLimit`); Stage 1 reclaim request drains active pools first and idle threads' un-drained `freeable` pools never trigger an under-limit abort. | CBRD-28848 Q7=A (confirmed) + C4 code/model sync |
| C5 | safety | `C5_ParallelAccountingExact`: Coordinator + attached parallel workers' combined query runtime memory and global counters match exact per-thread sums (no omitted worker accounting; account captured at task creation, immune to coordinator `private_heap_id == 0` windows). | CBRD-28848 Q9=A (confirmed) + PR #9330 review `4997300237` |
| C6 | safety | `C6_NoOrphanWorker`: When coordinator finishes a query (`coordPhase = "idle"`), all attached parallel workers have already returned to the pool with zero active memory. | CBRD-28848 Q9=A (confirmed) |
| C7 | safety | `C7_WorkerPoolClean`: An idle worker in the pool holds zero active memory and at most `WorkerIdleCap` in its reusable pool (`0` when under pressure). | CBRD-28848 Q10=A (confirmed) |
| C8 | safety | `C8_RefcountNoUaf`: A query-lifetime context (`query_ctx`) never frees while any RPC or parallel worker thread is attached (`ActiveCount > 0`); concurrent `KILL`/end sets `destroyPending` so the last detaching thread destroys it cleanly (zero UAF). | CBRD-28848 Q11=A (confirmed) |
| C9 | safety | `C9_QueryMemExact`: Global query-lifetime runtime memory counter matches `ctxMem` and the exact sum of shard live memory, returning to `0` on immediate or deferred safety-net destruction (zero leak). | CBRD-28848 Q11=A, Q13=A (confirmed) |
| C10 | safety | `C10_ShardOwnershipExclusive`: Each `query_ctx` shard has at most one active owner thread at a time (`Threads ∪ {"detached", "none"}`), live owners must be attached, `AdoptShard` transitions exclusively from `"detached"` (no double-adopt or use-after-transfer), and `shardRemote[s] <= shardLive[s]`. | CBRD-28848 Q12=A/(a), Q12-3=1 (confirmed) |
| C11 | safety | `C11_CacheNoAba`: Per-heap `last_qctx`/`last_shard` cache is tagged with a monotonically increasing unique `qctx->gen` (`lastCtxGen[t] <= ctxGen`), so recycling a parked `spare_qctx` at the same address never lets an undetached parallel worker bypass the `inline_shard` CAS (`inlineUsed`) or dereference a freed heap shard; residual `inlineStaleOwner` is cleared when parked. | CBRD-28848 `d0bc4b3f8b` (`cbrd_27594.sql` fix) |
| C12 | safety | `C6_AbortOnlyBound`: Hard-limit Stage 2 never selects an account with `bound_threads == 0` (e.g. an idle open cursor whose execution RPC unbound its thread heap), and skips `bound_threads == 0` before checking `abort_req != 0` so a late-unbound account carrying a stale `abort_req` never stalls Stage 2 via `already_aborting`. | CBRD-28848 PR #9330 review `6424760390` (`hornetmj`) |
| C13 | safety | `C7_BoundFresh`: `global_bound` reflects non-workarea untunable growth/shrink even below `runtime_memory_limit`, and pending aborts cancel whenever active consumption (`gUntunable + gTunable`) drops at or below `HardLimit` (even if idle `gFreeable > 0`); concurrent `PullShrink` on a shared workarea subtracts `deltaG` from `gGranted` once. | CBRD-28848 PR #9330 Greptile review `6421528699` (`4986165099`, `4986165103`, `4986165105`) |
| C14 | safety | `C8_OptionCSessionLimit`: Session-level persistent untunable memory (session variables, holdable temp files) is accounted per session (`sess_hold`) so Stage 2 targets large idle holders rather than small running bystanders; ineligible sessions (`LOG_SYSTEM_TRAN_INDEX`, non-normal client types) are never aborted or killed; grace escalates to session kill which frees all session memory before returning to `idle`. | CBRD-28848 Option C decision (`ade47bccc8`) |
| C15 | safety | `C9_DeferredKillSafe`: Detaching a session clears its account's `tran_tag` via generation-tagged CAS so a later daemon-executed kill never hits an unrelated session reusing that `tran_index` and a delayed detach never clobbers a re-attached `tran_index`; Stage 2 enqueues kills into a lock-free queue drained by `session_control_daemon` outside alloc/free hooks (no inline `session_state_uninit` or session-mutex self-deadlock); `css_shutdown_conn_for_rtmem_limit` interrupts before shutting down under `ACTIVE_CONN_ANCHOR`; disabling `runtime_memory_limit=0` clears `pressureMode`, marks/aborts, `RTMEM_ACC_FLAG_KILLED`, and queued kills so nothing fires after disable. | CBRD-28848 PR #9330 reviews (`4996231784`, `6433936862`, `4996250629`, `4996250631`, `4998432752`, `4998432763`, `4998432773`) |
| C16 | safety | `C10_DetachedFirst`: Stage 2 reclaims a session no connection holds before any connected one and counts its memory in full: (a) a connected session is selected only when the detached ones do not cover the excess, and only when the order by size alone would have selected it too; (b) nobody waits: when the detached ones do not cover the excess, connected ones are selected in the same scan, and an eligible session is left out only when what is being reclaimed or outranks it covers the excess; (c) a session whose client came back after it was queued as detached is not killed. | PR #9330 review comment `5012210032` (`shparkcubrid`), orchestrator decision 2026-12-22 |
| C17 | safety | `C11_MarkedDoesNotGrow`: a session marked for reclaim is not let to make a session variable larger (`ER_OUT_OF_VIRTUAL_MEMORY`); at most the value admitted before the mark is still added. | PR #9330, found while checking comment `5012210032` (orchestrator, 2026-12-22) |
| C18 | safety | `C18_UnitHasOneHolder`: a unit of the plan pool is held by one arena at a time, and by none while the pool shows it free. | CBRD-28848, plans keep their memory in a shared pool (user 2026-12-22) |
| C19 | safety | `C19_HeldMemoryIsMapped`: the memory an arena holds is mapped, belongs to the segment its slot number names, and is known to the side table, while other threads give segments back to the system. | same |
| C20 | safety | `C20_PoolCountersExact`: the counters `rtmem_get_pool_bytes ()` reads match the segments and the free units, so the limit of the plan cache is applied to what is held. | same |
| C21 | safety | `C21_NoReadAfterFree`: nobody reads the texts, the related objects or the stream of a cached plan after they were freed, and none is freed twice; a thread that walks the hash reads the texts of entries it has not fixed. | CBRD-28848, a deleted plan is freed at once (user 2026-12-22) |
| C22 | safety | `C22_FreedAtOnce`: when no other thread reads the hash, `reclaim ()` leaves nothing of what its thread deleted. | same |
| C23 | safety | `C23_LiveChunkIsMapped`: a shard gives its memory back only when no chunk of it is live; a chunk on `remote_free` is live. The leader of a parallel hash join adopts the shards of workers that detached and frees their chunks as the owner. | CBRD-28848 `rtmem_free`, `hjoin_build_finalize_ht0` spill mode |
| C24 | safety | `C24_NoShardAfterDetach`: a thread that detached from a query context owns none of its shards, so the receiver can adopt them all. | `rtmem_qctx_detach`, `rtmem_tid_from_heap` (2026-12-23) |

## Refinement map (Design — pre-implementation)

| Model action / var | Planned code site | One step because |
|---|---|---|
| `StartQuery(t)` / `FinishQuery(t)` | `rtmem_request_begin` / `rtmem_request_end` (`net_server_request`) | single-thread state transition + atomic global counter update |
| `AllocUntunable(t)` | thread runtime heap extent alloc (`rtmem_alloc`) | thread-owned heap + atomic global counter |
| `AcquireWorkarea(t)` | work memory manager grant (`workmem_acquire`) | global work memory lock / atomic pre-reservation |
| `GrowTunable(t)` / `PullShrink(t)` | operator growth / atomic pull of `gBound` + spill | thread-owned operator + atomic load of `gBound` |
| `MonitorRequestReclaim` / `ThreadDrainFreeable(t)` | hard-limit Stage 1 flag / thread self-drain | atomic flag only (no cross-thread heap deref) |
| `MonitorAbortLargest` / `MonitorCancelAbort` | hard-limit Stage 2 victim selection / cancellation (`runtime_memory.c`) | atomic `ref_and_bound` (`SEQ_CST`) skip before `abort_req` check + atomic abort flag on largest bound untunable query |
| `ParkCursor(t)` / `CloseCursor(t)` | `xqmgr_execute_query` RPC unbind with open cursor (`query_manager.c:2011`) / `qmgr_free_query_entry` (`query_manager.c:438`) | execution RPC unbinds thread heap (`bound_threads` `1->0`) while `qctx` untunable bytes remain in `acc` until cursor close |
| `HoldSessionMem(t)` / `DropSessionHold(t)` | `session_get_or_create_rtmem_account` (`session.c`, `query_manager.c`) | persistent session account (`RTMEM_ACC_FLAG_SESSION`) accumulates session variables and holdable temp files across idle periods |
| `MonitorEscalateKill(t)` / `DaemonExecuteKill(t)` / `CompleteSessionKill(t)` | `rtmem_stage2_enforce` -> `g_rtmem_kill_queue` -> `session_drain_rtmem_kills` / `session_kill_for_rtmem_limit` / `session_remove_expired_sessions` (`runtime_memory.c`, `session.c`) | 30s monotonic grace enqueues kill without invoking session teardown inside alloc/free hooks; daemon marks `force_destroy`, shuts down only matching `session_id` (or sessionless `tran_index`), and sweeps detached entries |
| `Selected(t)` / `MonitorAbortLargest` (mark, unmark) | `rtmem_stage2_enforce`: `rtmem_session_beats`, the `covered` loop, the second bucket pass (`runtime_memory.c`) | one scan under all 32 bucket locks computes the order, marks every selected session and clears the marks of the others; `detached[t]` is the session account's `tran_tag` with no tran_index and no bound call, read under those locks, never `ref_count` |
| `DaemonExecuteKill(t)` taking a kill back (`queued_detached`) | `session_kill_for_rtmem_limit` -> `rtmem_session_account_cancel_kill` (`session.c`, `runtime_memory.c`) | the test of `ref_count` and `force_destroy = true` are under `session_p->mutex`, which `session_check_session` holds while it attaches; the KILLED flag and `abort_since_sec` are cleared under the account's bucket lock, taken after the session mutex as the allocation hooks do |
| `AdmitGrowth(t)` / `AddGrowth(t)` | `db_value_alloc_and_copy` -> `rtmem_session_account_is_chosen`; then `rtmem_account_add_external_untunable` (`session.c`, `runtime_memory.c`) | the mark (`abort_since_sec`) is read under the account's bucket lock after a scan; the bytes are added by one atomic after the lock is let go. Lock order: the request holds no session mutex (`session_get_session_state` returns the pointer kept in the connection); where a session mutex is held (`session_state_uninit`, `cancel_kill`) it is taken before the bucket locks, and the scan takes no session or hash lock under them (`logtb_find_client_type` only reads the tdes) |
| `DetachSession(t)` / `ReattachSession(t)` | `session_state_decrease_ref_count` / `session_check_session` (`session.c`, `runtime_memory.c`) | pins `rtmem_account` across atomic `ref_count` decrement, captures `prev_tran_tag` before decrement, and clears via generation-tagged CAS `rtmem_session_account_clear_tran_if` when `ref_count` reaches `0`; re-attach bumps generation via `rtmem_session_account_set_tran` |
| `DisableLimit` / `ReenableLimit` | `rtmem_set_limit_bytes` / `rtmem_periodic_check` / `rtmem_drain_pending_kills` (`runtime_memory.c`, `session.c`) | `SEQ_CST` store of `g_rtmem_limit_bytes.v = 0` paired with `Stage 1` `SEQ_CST` re-read, bucket-locked `rtmem_cancel_all_aborts_locked(true)` + `rtmem_discard_pending_kills()` + `g_rtmem_pressure = 0`, plus daemon-side `rtmem_is_limit_enabled()` re-checks |
| `WorkerAttach(w)` / `WorkerAlloc(w)` / `WorkerReturnToPool(w)` | parallel worker task bracket (`px_worker_manager_global.cpp`) | worker-owned task subheap + atomic coordinator `query_account` |
| `CreateAndAttach` / `ParallelWorkerAttach` / `AttachForFetch` | `QMGR_QUERY_ENTRY` `query_ctx` attach (`query_manager.c`, `px_scan`) | atomic refcount + per-thread shard open |
| `ShardLocalAlloc` / `ShardLocalFree` | `rtmem_qctx_alloc` / `rtmem_free` (`owner_tid == self_tid`) | thread-exclusive shard freelist (0 locks, 0 atomics) |
| `RemoteFreePush` / `OwnerDrainRemote` | `rtmem_free` cross-thread (`query_hash_join.c` `HJOIN_EXCH_BATCH`) | lock-free MPSC CAS push + owner `atomic_exchange(NULL)` drain |
| a thread | `rtmem_tid_from_heap`: the number of `THREAD_ENTRY::own_heap_id`, whatever `private_heap_id` names | one name in the model has to be one number in the code (C24) |
| `AdoptShard` | `rtmem_qctx_adopt_detached_shards` (`BUILDVALUE_OPT` barrier, spilled hash join) | O(1) CAS `DETACHED -> self_tid` + `remote_free` drain |
| `Detach` / `RequestDestroy` | `rtmem_qctx_detach` / `rtmem_qctx_destroy` (`QMGR_QUERY_ENTRY`) | atomic refcount + `destroyPending` safety-net bulk reclaim + park into `spare_qctx` (clears caller's `last_qctx` and `inline_shard.owner_tid`/`qctx`) |
| `UndetachedWorkerTouch` / `HeapClear` | `rtmem_qctx_get_or_create_shard` (e.g. `px_query_task`) / `rtmem_heap_clear_internal` | generation-checked `last_qctx` cache hit/miss, `inline_shard_used` CAS `0 -> 1`, and request-end cache drop |
| `Take(t)` / `Insert(t)` / `Put(t)` | `rtmem_pool_take` / `rtmem_pool_put` (`runtime_memory.c`) | the bodies run under `g_pool.mutex` |
| `Map(t)` / `SetSide(t)` / `Clear(t)` / `Munmap(t)` | `rtmem_arena_map` / `rtmem_arena_unmap` (`runtime_memory.c`) | run without the mutex: the mapping, each side table change and the unmapping are steps of their own |
| `Read(t)` / `Unfix(t)` / `FreeStream(t)` | `xcache_entry_mark_deleted`, `xcache_unfix`, `xcache_free_deleted_stream` (`xasl_cache.c`) | one CAS on `cache_flag` decides who deletes |
| `ELoad(t)` .. `EAppend(t)` | `hashmap::list_delete`, `freelist::retire` (`lockfree_hashmap.hpp`, `lockfree_freelist.hpp`) | load and publication of an id, the unlink CAS and the draw of the retire id are single atomics |
| `ScanStep(t)` / `List(t)` / `RDraw(t)` .. `REnd(t)` | `table::compute_min_active_tranid`, `descriptor::reclaim_retired_list`, `hashmap::reclaim` | the ids of the threads are read one after another; the list of retired nodes belongs to its thread |

## Fault table

| Fault | Modeled / N/A | Reason |
|---|---|---|
| OOM / HardLimit pressure | modeled (`MonitorRequestReclaim`, `MonitorAbortLargest`) | Core design requirement |
| Query abort / interrupt / KILL TRANSACTION | modeled (`abortReq`, `WorkerSeeAbort`, `RequestDestroy` while busy) | Hard-limit Stage 2 & concurrent kill |
| Concurrent workarea entry | modeled (interleaved `AcquireWorkarea(t)`) | Eliminates PR #9229 unreserved stampede |
| Client comes back (reconnect of a kept session) | modeled (`ReattachSession` at every kill state before `force_destroy`) | `session_check_session` refuses a session with `force_destroy` |
| Length of the grace period (30 s) | N/A | the model has no clock: `MonitorEscalateKill` may fire at any time after the mark; the length is checked at runtime |
| Cross-RPC & parallel worker handoff | modeled (`CreateAndAttach`, `ParallelWorkerAttach`, `AttachForFetch`, `AdoptShard`) | Worker-pool RPC switching and parallel scan/hash join |
| Streaming cross-thread free + shard transfer races | modeled (`RemoteFreePush`, `AdoptShard`, `mutant-use-after-transfer`, `mutant-double-adopt`) | Prevents freelist data races and double-adopt |
| Crash / `kill -9` / WAL / MVCC / HA | N/A | In-memory server runtime memory only; no durable pages or catalog state |
| Out of memory while the pool maps a segment | N/A | `mmap` fails before any shared state changes |

## Mutants and witnesses

| Cfg | Kills / Reaches | Reason |
|---|---|---|
| `RuntimeMemManager.mutant-double-count.cfg` | C1 | Double-counts tunable growth into `gTunable` |
| `RuntimeMemManager.mutant-omit-freeable.cfg` | C1 | Omits `gFreeable` from `ReportedTotal` |
| `RuntimeMemManager.mutant-no-prereserve.cfg` | C2 | Skips pre-reservation against `gGranted` (N×OpMax stampede) |
| `RuntimeMemManager.witness-manual-full.cfg` | `AcquireWorkarea` (manual) | Proves that a manual operator gets its configured size while the server is at its limit (user, 2026-12-28: no bound for manual, on purpose) |
| `RuntimeMemManager.mutant-no-trim-on-end.cfg` | C3 | Leaves full freed memory in thread pool at query end without trimming to `RetainCap` |
| `RuntimeMemManager.mutant-policy-toggle-drift.cfg` | C3 | Releases against current `policy` instead of latched `countedInAuto` (leaks `gActiveAuto`/`gGranted` after idle) |
| `RuntimeMemManager.mutant-skip-reclaim.cfg` | C4 | Initiates Stage 2 abort while `gFreeable > 0` |
| `RuntimeMemManager.witness-shrink.cfg` | `PullShrink` | Proves dynamic pull-based work memory shrink is reachable |
| `RuntimeMemManager.witness-reclaim.cfg` | `ThreadDrainFreeable` | Proves Stage 1 freeable reclaim under hard-limit pressure is reachable |
| `RuntimeMemManager.witness-abort.cfg` | `MonitorAbortLargest` | Proves Stage 2 abort of largest untunable query is reachable |
| `RuntimeMemManager.witness-policy-toggle.cfg` | `TogglePolicy` | Proves dynamic `auto <-> manual` toggle is reachable |
| `RuntimeMemManager.mutant-abort-parked.cfg` | C3, C5 | Allows Stage 2 to abort a parked (`refcount == 0`, `accParked = TRUE`) account without Dekker `SEQ_CST` pressure/refcount guard |
| `RuntimeMemManager.mutant-abort-unbound.cfg` | C12 | Allows Stage 2 to pick an unbound open-cursor account (`refcount > 0`, `bound_threads == 0`) as victim (pre-fix PR #9330 `cc7751cbd7`) |
| `RuntimeMemManager.mutant-stall-on-unbound-abort.cfg` | C12 | Checks `abort_req != 0` before skipping `bound_threads == 0`, stalling Stage 2 when a victim unbinds right after `abort_req` is set |
| `RuntimeMemManager.witness-cursor-bypass.cfg` | `MonitorAbortLargest` (bypass) | Proves Stage 2 skips an idle open cursor holding `>=` untunable bytes and aborts the running query |
| `RuntimeMemManager.mutant-concurrent-shrink-double-sub.cfg` | C1, C2 | Models pre-fix non-atomic `workmem_area_check_grant` shrink double-subtracting `deltaG` from `gGranted` |
| `RuntimeMemManager.mutant-no-cancel-on-confirm.cfg` | C4, C13 | Models pre-fix `rtmem_heap_is_aborted_slow` confirming `abort_req` without re-checking `active <= HardLimit` |
| `RuntimeMemManager.mutant-stale-bound-on-untunable.cfg` | C13 | Models pre-fix `AllocUntunable` skipping `gBound` recompute below `HardLimit` |
| `RuntimeMemManager.mutant-abort-bystander.cfg` | C14 | Models pre-Option-C bug ignoring idle `sess_hold` and aborting small running bystander (`untunable < MinVictim`) |
| `RuntimeMemManager.mutant-kill-ineligible.cfg` | C14 | Allows Stage 2 to select an ineligible (system/non-normal) session |
| `RuntimeMemManager.mutant-no-session-cleanup.cfg` | C3 | Leaves `untunable[t]` unfreed when `CompleteSessionKill` marks session `idle` |
| `RuntimeMemManager.witness-session-kill.cfg` | `MonitorEscalateKill` | Proves idle session holder exceeding `HardLimit` escalates from `grace` to `killed` |
| `RuntimeMemManager.mutant-fallback-small.cfg` | C14 | Allows small-session fallback (`<= 4 MiB`) when no large victim exists |
| `RuntimeMemManager.mutant-interrupt-smaller.cfg` | C14 | Skips ineligible top holders before coverage calculation, exposing smaller eligible sessions |
| `RuntimeMemManager.mutant-no-unmark-cancel.cfg` | C4 | Keeps marked session timers active when active memory drops back to or below `HardLimit` |
| `RuntimeMemManager.witness-ineligible-shield.cfg` | `MonitorAbortLargest` (shield) | Proves an ineligible top holder covering the excess shields smaller normal sessions |
| `RuntimeMemManager.witness-multi-victim.cfg` | `MonitorAbortLargest` (multi) | Proves discounted expected reclaim (`call + idle/8`) selects multiple victims when one does not cover excess |
| `RuntimeMemManager.witness-unmark-cancel.cfg` | `MonitorCancelAbort` | Proves dropping back to or below `HardLimit` cancels marked sessions immediately |
| `RuntimeMemManager.mutant-stale-tran-kill.cfg` | C15 | Detached session retains stale `tran_index` and hits an unrelated running session during daemon kill |
| `RuntimeMemManager.mutant-inline-kill-deadlock.cfg` | C15 | Stage 2 executes session kill inline inside alloc/free hooks while `session_p->mutex` may be held |
| `RuntimeMemManager.mutant-no-clear-on-limit-disable.cfg` | C15 | Disabling `runtime_memory_limit=0` leaves `pressureMode`, marks/aborts, or queued kills active |
| `RuntimeMemManager.mutant-interrupt-after-shutdown.cfg` | C15 | Interrupting `tran_index` after shutting down the connection allows hitting a reused `tran_index` |
| `RuntimeMemManager.mutant-detach-clobbers-reattach.cfg` | C15 | Delayed detach `tran_index` clear outside `session_p->mutex` overwrites a re-attached `tran_index` |
| `RuntimeMemManager.mutant-connected-by-size.cfg` | C16 | The order before the fix: size alone ranks sessions and all idle memory is discounted |
| `RuntimeMemManager.mutant-detached-discounted.cfg` | C16 | A detached session comes first but counts for a fraction, so a connected one is selected too |
| `RuntimeMemManager.mutant-detached-only.cfg` | C16 | Connected sessions wait until the detached ones are gone, although those do not cover the excess |
| `RuntimeMemManager.mutant-no-take-back.cfg` | C16 | The daemon kills a session whose client came back after it was queued as detached |
| `RuntimeMemManager.mutant-grow-unchecked.cfg` | C17 | `SET` adds to a session variable without a look at the mark |
| `RuntimeMemManager.witness-detached-kill-safe.cfg` | `DaemonExecuteKill` | Proves a detached idle holder is killed safely via the daemon queue while another session runs |
| `RuntimeMemManager.witness-disable-limit-clean.cfg` | `DisableLimit` | Proves disabling `runtime_memory_limit=0` cleanly clears `pressureMode`, marks, and queued kills |
| `RuntimeMemManager.witness-reattach-safe.cfg` | `ReattachSession` | Proves re-attaching a detached session preserves its `tran_index` via generation-tagged CAS |
| `RuntimeMemManager.witness-connected-spared.cfg` | `MonitorAbortLargest` | Proves an idle connected session of the same size is left alone while a detached one is marked |
| `RuntimeMemManager.witness-both-marked.cfg` | `MonitorAbortLargest` | Proves a detached and a connected session are marked together when the detached one does not cover the excess |
| `RuntimeMemManager.witness-reattached-while-queued.cfg` | `ReattachSession` | Proves the client can come back between the choice and the kill |
| `RuntimeMemManager.witness-marked-after-admission.cfg` | `AddGrowth` | Proves a scan can mark the session between the admission and the bytes |
| `ParallelRuntimeMem.mutant-omit-worker.cfg` | C5 | Omits worker allocations from coordinator's combined `qParallelTotal` |
| `ParallelRuntimeMem.mutant-orphan-worker.cfg` | C6 | Lets coordinator finish while a parallel worker is still busy |
| `ParallelRuntimeMem.mutant-leak-pool.cfg` | C7 | Skips trimming worker's `wFreeable` down to `WorkerIdleCap` on pool return |
| `ParallelRuntimeMem.mutant-racy-parent-heap-read.cfg` | C5, C7 | Reads parent thread's live `private_heap_id` at worker attach while coordinator is in a `private_heap_id == 0` window (leaves worker unbound) |
| `ParallelRuntimeMem.witness-abort-prop.cfg` | `WorkerSeeAbort` | Proves hard-limit abort propagates from coordinator to attached worker |
| `ParallelRuntimeMem.witness-abort-cancel.cfg` | `MonitorCancelAbort` | Proves pending abort is cancelled cleanly if pressure subsides |
| `ParallelRuntimeMem.witness-attach-during-heap-zero.cfg` | `WorkerAttach` (during `coordHeapZero`) | Proves a worker still binds its captured account when the coordinator temporarily sets `private_heap_id = 0` |
| `QueryCtxHandoff.mutant-destroy-while-attached.cfg` | C8 | Destroys `query_ctx` while another RPC/worker thread is still attached (UAF) |
| `QueryCtxHandoff.mutant-storeload-split.cfg` | C8 | Models pre-fix x86-64 TSO StoreLoad reordering between `store(destroy_pending)` and `load(active_users)` (leaks live `query_ctx`) |
| `QueryCtxHandoff.mutant-account-free-on-destroy.cfg` | C8 | Frees `workmem_query_account_t` on `query_ctx` destroy while an external operator still holds a pointer (UAF on `ReleaseAccountRef`) |
| `QueryCtxHandoff.mutant-park-account-with-ext.cfg` | C8 | Parks `workmem_query_account_t` into `spare_acc` while an external holder still holds a ref (`accRefs > 1`) |
| `QueryCtxHandoff.mutant-leak-deferred.cfg` | C9 | Forgets to subtract `ctxMem` from `gQueryMem` on deferred destroy |
| `QueryCtxHandoff.mutant-use-after-transfer.cfg` | C10 | Former owner writes locally to a detached/transferred shard |
| `QueryCtxHandoff.mutant-double-adopt.cfg` | C10 | Second thread steals an actively owned shard without CAS on `"detached"` |
| `QueryCtxHandoff.mutant-last-qctx-aba.cfg` | C8, C11 | Models pre-fix `last_qctx` cache without `qctx->gen` or `HeapClear` drop; catches UAF of freed non-inline heap shard `"s2"` after `spare_qctx` reuse |
| `QueryCtxHandoff.mutant-inline-shard-aba.cfg` | C10, C11 | Same `last_qctx_aba` mutant without clearing `inline_shard.owner_tid` on `spare_qctx` park; catches ABA double-use bypassing `inline_shard_used` CAS on `"s1"` |
| `QueryCtxHandoff.mutant-second-number.cfg` | C24 | The code of a2a6ad2539: a shard made while `private_heap_id` named a query context got another number of its thread, and detach did not find it |
| `QueryCtxHandoff.mutant-return-with-remote.cfg` | C23 | The owner gives a shard's memory back although a chunk another thread freed still waits on `remote_free` |
| `QueryCtxHandoff.witness-handoff.cfg` | `AttachForFetch` | Proves cross-RPC thread handoff (T1 -> T2) is reachable |
| `QueryCtxHandoff.witness-concurrent-px.cfg` | `ParallelWorkerAttach` | Proves concurrent coordinator+worker attach (`ActiveCount >= 2`) is reachable |
| `QueryCtxHandoff.witness-deferred-kill.cfg` | `RequestDestroy` (busy) | Proves concurrent kill defers destroy until last active thread detaches |
| `QueryCtxHandoff.witness-adopt-and-remote.cfg` | `AdoptShard` + `RemoteFreePush` | Proves O(1) shard transfer and streaming MPSC `remote_free` coexist cleanly |
| `QueryCtxHandoff.witness-account-outlives-ctx.cfg` | `ReleaseAccountRef` | Proves `workmem_query_account_t` safely outlives `query_ctx` destroy (`unlinked -> absent`) while referenced externally |
| `QueryCtxHandoff.witness-spare-recycle.cfg` | `CreateAndAttach` (recycled) | Proves `spare_qctx` address recycling across generations (`spareParked -> live`) is reachable |
| `QueryCtxHandoff.witness-returned-by-adopter.cfg` | `AdoptShard` + `ShardLocalFree` | Shows that a thread gives back the memory of a shard it adopted before the query ends |
| `PlanPool.mutant-keep-bit.cfg` | C18 | Hands out a unit and leaves it free in the mask |
| `PlanPool.mutant-keep-count.cfg` | C20 | Takes a segment out of the pool and leaves its units in the count of free units |
| `PlanPool.mutant-keep-mask.cfg` | C19 | Unmaps a segment and leaves its free units in the pool |
| `PlanPool.mutant-late-slot-read.cfg` | C19 | Reads the address to unmap from the slot after the lock was let go, when the slot may hold a new segment |
| `PlanPool.mutant-munmap-first.cfg` | C19 | Unmaps before the side table forgets the address, which the system may have given out again |
| `PlanPool.witness-segment-returned.cfg` | `Munmap` | Proves that a segment is given back to the system |
| `PlanPool.witness-slot-reused.cfg` | `Insert` | Proves that a slot gets a new segment while its old one is still mapped |
| `PlanPool.witness-no-slot.cfg` | `Insert` | Proves that a mapped segment can find no slot |
| `PlanReclaim.mutant-id-before-unlink.cfg` | C21 | Draws the retire id before the entry is taken out of the hash |
| `PlanReclaim.mutant-texts-with-stream.cfg` | C21 | Frees the texts with the stream, while a thread that walks the hash may read them |
| `PlanReclaim.mutant-no-refresh.cfg` | C22 | `reclaim ()` uses the shared minimum without computing it again |
| `PlanReclaim.witness-freed.cfg` | `List` | Proves that a deleted plan is freed |
| `PlanReclaim.witness-kept-for-reader.cfg` | `REnd` | Proves that a deleted plan is kept while another thread reads it |
| `PlanReclaim.witness-deleted-by-unfix.cfg` | `Unfix` | Proves that the last user of a marked plan deletes it |

## Why the initial model missed the `cbrd_28247` / policy-toggle bugs

- **`workmem_query_account_t` UAF**: the initial `QueryCtxHandoff.tla` omitted external operators (e.g. `memoize::storage` on a cached XASL clone) and bound thread heaps holding a pointer to `qctx->account` beyond `query_ctx` destroy; now modeled via `accState`/`accRefs`/`extHolders` and `mutant-account-free-on-destroy.cfg`.
- **`rtmem_qctx` StoreLoad race**: the initial `QueryCtxHandoff.tla` modeled `Detach` (decrement + read `destroyPending`) and `RequestDestroy` (write `destroyPending` + read `ActiveCount`) as single sequentially-consistent transitions, hiding x86-64 TSO StoreLoad reordering; fixed by unifying into a single atomic `ctxRefs` (owner ref 1 dropped once via `atomic_exchange(destroy_pending, 1) == 0`) and pinned by `mutant-storeload-split.cfg`.
- **`work_memory_policy` toggle drift**: the initial `RuntimeMemManager.tla` had no dynamic `TogglePolicy` transition; added `policy`, `countedInAuto`, `gActiveAuto`, idle-zero invariant in `C3_IdleClean`, and `mutant-policy-toggle-drift.cfg`.
- **C4 idle-pool abort & C1/C2/C10 code↔model sync**: `MonitorAbortLargest` previously guarded on `gFreeable = 0`, which matched neither idle client-waiting threads (which self-drain only on next activity) nor the fixed `total - freeable > limit` (`gUntunable + gTunable > HardLimit`) guard in `runtime_memory.c`. Updated `MonitorAbortLargest` and `badAbortWithFreeable` accordingly (`mutant-skip-reclaim` still killed). In code, `C1` (double-count) was fixed via `workmem_area_t::backed_by_heap` + `rtmem_workbuf_alloc`, `C2` uses lock-free CAS pre-reservation on `g_wm_grant.granted_bytes` (linearized at the successful CAS, matching `AcquireWorkarea`), and `C10` (worker attach) is enforced uniformly by `rtmem_worker_guard` (including hash-join workers).
- **`last_qctx`/`last_shard` ABA & `inline_shard` race (`cbrd_27594.sql`)**: `QueryCtxHandoff.tla` did not previously model the per-heap `last_qctx`/`last_shard` fast-path cache, `spare_qctx` address recycling, or `inline_shard_used` CAS acquisition (`0 -> 1`). An undetached parallel worker (such as `px_query_task` inside its parent barrier) kept `last_qctx`/`last_shard` pointing at a recycled `spare_qctx` whose residual `inline_shard.owner_tid` still matched the worker, letting it bypass the `inline_shard_used` CAS and collide concurrently with another thread on `&qctx->inline_shard` (or dereference a freed heap shard). Added `ctxGen`, `spareParked`, `inlineUsed`, `inlineStaleOwner`, `lastCtxGen`, `lastShard`, `UndetachedWorkerTouch`, `HeapClear`, `C11_CacheNoAba`, and `mutant-last-qctx-aba.cfg`.
- **Unbound open cursor stalling Stage 2 (`PR #9330` review `6424760390`)**: `RuntimeMemManager.tla` previously had only `"idle"` (0 bytes) and `"running"` (bound) phases, so it could not represent a non-holdable open cursor whose execution RPC unbound its thread heap (`bound_threads == 0`) while keeping `qctx` untunable bytes alive. Added `"cursor_open"`, `ParkCursor(t)`, `CloseCursor(t)`, `MonitorCancelAbort`, `C6_AbortOnlyBound`, `CursorWellFormed`, `mutant-abort-unbound.cfg` (depth 7), `mutant-stall-on-unbound-abort.cfg` (depth 9), and `witness-cursor-bypass.cfg` (depth 8).

## Result

- 2026-12-24, engine 3d9efb336a, `QueryCtxHandoff*`: 0 failed (run dir `CBRD-28848-20261224-204933-3279387`): scale-1 PASS (35,542,994 states, 3,614,927 distinct, depth 27), 11 mutants caught, 7 witnesses reached, inductive invariant PASS (Apalache). Corrected to the code: a thread that is attached itself can destroy the context, and a context that is destroyed there is freed and not parked. One thread with several references is in `ShardOwners` (at the end of this file).

- 2026-12-28, engine 9c3ead4587 (by reading), `RuntimeMemManager.tla` (sha256 431116ee3b1c04b1): the manual policy reserves nothing and has no bound. 0 failed: main PASS (45,344,306 states, 3,825,131 distinct, depth 50; run dir `CBRD-28848-20261228-135211-3492651` or `-135028-3492652`), 45 mutants, witnesses and liveness configurations as expected. Not run again: scale-1 (it ends at 3600 s without a violation) and the inductive invariant.

- Date: 2026-12-23
  - `QueryCtxHandoff.tla` (sha256 be545b686196c0bf): a thread has one number for all its heaps (C24, `mutant-second-number`), and a shard gives its memory back (`mapped`, C23). main PASS (1,327,267 distinct), scale-1 PASS (2,288,519), 11 of 11 mutants caught, 7 of 7 witnesses reached, inductive invariant PASS.
  - `RuntimeMemManager.tla` (sha256 9ee8d577b039a0ee): the victim order, the manual grants under the limit and `FreeUntunable` (a running request gives an empty extent back). All cfgs PASS except scale-1, which did not end in 3600 s and showed no violation. The inductive invariant was checked conjunct by conjunct before `FreeUntunable` was added, not after.
  - `PlanPool.tla`, `PlanReclaim.tla`: all cfgs PASS.
  - The results below are of the earlier versions.

- Date: 2026-12-21 (`--final --workers 8 --only 'RuntimeMemManager*'`, after adding PR #9330 3rd review fixes (16)/(17)/(18-1): `DisableLimit`/`ReenableLimit`, interrupt-before-shutdown, and generation-tagged `ReattachSession` CAS)
- Verdict: **`RESULT: PARTIAL (--only RuntimeMemManager*; 0 failed)`** (`66/66` cfgs total across module; `RuntimeMemManager` `38/38` fresh, `ParallelRuntimeMem` `10/10` unchanged from `CBRD-28848-20261221-143734-3969908`, `QueryCtxHandoff` `18/18` unchanged from 2026-12-20):
  - Run ID (`RuntimeMemManager`): `CBRD-28848-20261221-172332-280066` (`.git_ignored_dir/scratch/tla/CBRD-28848-20261221-172332-280066`)
  - Run ID (`ParallelRuntimeMem`): `CBRD-28848-20261221-143734-3969908` (`.git_ignored_dir/scratch/tla/CBRD-28848-20261221-143734-3969908`)
- Spec SHA-256:
  - `RuntimeMemManager.tla`: `a097ee54dedb49c285ac38691c6631f6ed678ca77b877bf22550f952e2bfe2a9`
  - `ParallelRuntimeMem.tla`: `195f09fcf91e43a85c6c00b309c03aad2c35d17afdbbe052ed226a25d262ad4e`
  - `QueryCtxHandoff.tla`: `c2b152c27ebefd7b86610433aa944bb60df67e12dffbdf6362e131679bd2e202`
- Summary per module:
  - `RuntimeMemManager` (38/38 PASS, `CBRD-28848-20261221-172332-280066`): main PASS (`4,140,665/451,926`, depth 42, 53s, `VIEW StateView`), `scale-1` PASS (`159,958,318/13,327,304`, depth 45, 1,669s, `Ineligible={"t3"}`, `VIEW StateView`), **23/23 mutants killed** (incl. `mutant-no-clear-on-limit-disable` → `C9_DeferredKillSafe` `451/242` depth 6 2s, `mutant-interrupt-after-shutdown` → `C9_DeferredKillSafe` `2,065/843` depth 8 1s, `mutant-detach-clobbers-reattach` → `C9_DeferredKillSafe` `237/152` depth 7 2s, plus all 20 previous mutants), **12/12 witnesses reached** (incl. `witness-disable-limit-clean` → `NotDisableLimitClean` `427/242` depth 7 1s, `witness-reattach-safe` → `NotReattachSafe` `177/118` depth 6 2s), **`apalache-indinv` PASS (45s)**.
  - `ParallelRuntimeMem` (10/10 PASS, `CBRD-28848-20261221-143734-3969908`): main PASS (`101,561/15,368`, depth 26, 3s), `scale-1` PASS (`808,745/99,272`, depth 28, 7s), **4/4 mutants killed** (incl. `mutant-racy-parent-heap-read` → `C7_WorkerPoolClean` `142/64` depth 7, 1s), **3/3 witnesses reached** (incl. `witness-attach-during-heap-zero` → `NotAttachedDuringHeapZero` `131/60` depth 7, 1s), **`apalache-indinv` PASS (7s)**.
  - `QueryCtxHandoff` (18/18 PASS, unchanged from `CBRD-28848-20261220-074347-119630`): main PASS (`6,068,469/778,485`, depth 25, 57s), `scale-1` PASS (`12,179,165/1,492,615`, depth 25, 68s), **9/9 mutants killed**, **6/6 witnesses reached**, **`apalache-indinv` PASS (20s)**.
- Note on `StateView`: `RuntimeMemManager.cfg` and `RuntimeMemManager.scale-1.cfg` use `VIEW StateView` to project out the 12 pure witness-only history booleans (`shrankOnce`, `abortedOnce`, `reclaimedOnce`, `policyToggledOnce`, `cursorBypassedOnce`, `sessionKilledOnce`, `ineligibleShieldedOnce`, `multiVictimSelectedOnce`, `unmarkCancelledOnce`, `detachedKillSafeOnce`, `disableLimitSafeOnce`, `reattachSafeOnce`); no safety invariant or transition guard reads them. All `witness-*.cfg` and `apalache-indinv.cfg` omit `VIEW StateView`.

# ShardOwners: who may touch a shard, with nested references

Engine 3d9efb336a, `runtime_memory.c`. QueryCtxHandoff lets a thread attach one time. The recorded runs show a thread with up to
several references (a cursor fetch, a hash join and its exchange each take one), and a detach that lets every shard of the thread go while the thread
keeps other references. This model has only the references and the owners, and it is checked against recorded runs.

## Claim and sources (ShardOwners)

| Claim | Sentence | Source |
|---|---|---|
| S1 | the count is exact: the last user frees the context, and nobody frees it while a thread holds a reference | `rtmem_qctx_attach ()`, `rtmem_qctx_detach ()`, `rtmem_qctx_destroy ()` |
| S2 | a thread owns a shard only while it holds a reference | `rtmem_qctx_detach ()` |
| S3 | nothing is owned in a context that is freed | the same |
| S4 | no thread takes a shard from the one that uses it | the CAS on `owner_tid` in `rtmem_qctx_get_or_create_shard ()`, `rtmem_qctx_adopt_detached_shards ()` |

## Refinement map (ShardOwners)

| Model | Code | One step because |
|---|---|---|
| `Attach`, `Destroy` | the add and the subtract on `active_users` | one atomic |
| `Claim` | the CAS on `owner_tid` from 0; a new shard is private until it is linked | one CAS |
| `Let` | the store of 0 into `owner_tid` | one store, by the owner |
| `StartDetach`, `Detach` | `rtmem_qctx_detach ()`: its shards one by one, then the subtract; the last one destroys | one atomic |

Assumption: who attaches knows that a reference is held meanwhile (by the query, or by the thread that waits for it). The model states it in `Attach`.

## Mutants and witnesses (ShardOwners)

| cfg | claim | what it shows |
|---|---|---|
| mutant-destroy-now | S1 | the destroy frees the context while others use it |
| mutant-keep-shard | S2, S3 | a detach that lets a shard not go |
| mutant-take-owned | S4 | a claim without the CAS |
| witness-nested, witness-adoptedback, witness-lastfrees | - | a detach of a thread that keeps a reference; a shard adopted after the query gave its reference back; the last user frees |

## Result (ShardOwners)

- 2026-12-24: main (2 threads, 2 shards, 3 references each) and scale-1 (3 threads) PASS, 3 of 3 mutants caught, 3 of 3 witnesses reached, inductive
  invariant PASS (Apalache, 3 threads, 2 shards, 1 to 8 references).
- Traces: three contexts of parallel hash joins of an instrumented optdebug build of 3d9efb336a (252 events, 3 threads, up to 7 shards) are accepted. Three
  corrupted ones are refused: a let that is missing, a claim of an owned shard, a wrong count.
- Not in the model: the memory of the shards, the remote frees and the caches (QueryCtxHandoff), and `use_system_malloc`.
