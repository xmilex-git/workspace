# CBRD-28848 Runtime Memory Manager — Formal Design Spec

trace-exempt: design before implementation (abstract spec built during grill-with-tla; implementation trace validation will follow coding)

## Claim and sources

| Claim | Kind | Statement | Source |
|---|---|---|---|
| C1 | safety | `C1_AccountingExact`: Global runtime memory counters (`gUntunable`, `gTunable`, `gFreeable`, `gGranted`) equal exact per-thread sums, and reported total runtime memory includes per-thread retained freeable memory (no double count, no omitted cache). | CBRD-28848 Q2=A, Q5=A (confirmed) + PR #9229 review #5/#13 |
| C2 | safety | `C2_GrantBounded`: Every thread's active tunable work memory stays within its grant, and total pre-reserved grants stay bounded by `max(SoftTarget + (NumActive - 1) * Floor, NumActive * Floor)` (no N×OpMax concurrent stampede). | CBRD-28848 Q2=A, Q5=A (confirmed) + PR #9229 review #8 |
| C3 | safety | `C3_IdleClean`: An idle thread holds zero query memory (`untunable=0`, `tunable=0`, `grant=0`) and retains at most `RetainCap` in its per-thread freeable pool. | CBRD-28848 Q2, Q6=C (confirmed) |
| C4 | safety | `C4_ReclaimBeforeAbort`: Hard-limit enforcement (`runtime_memory_limit`) never initiates Stage 2 query abort while active non-freeable memory is at or below the limit (`gUntunable + gTunable <= HardLimit`, i.e. `total - freeable <= HardLimit`); Stage 1 reclaim request drains active pools first and idle threads' un-drained `freeable` pools never trigger an under-limit abort. | CBRD-28848 Q7=A (confirmed) + C4 code/model sync |
| C5 | safety | `C5_ParallelAccountingExact`: Coordinator + attached parallel workers' combined query runtime memory and global counters match exact per-thread sums (no omitted worker accounting). | CBRD-28848 Q9=A (confirmed) |
| C6 | safety | `C6_NoOrphanWorker`: When coordinator finishes a query (`coordPhase = "idle"`), all attached parallel workers have already returned to the pool with zero active memory. | CBRD-28848 Q9=A (confirmed) |
| C7 | safety | `C7_WorkerPoolClean`: An idle worker in the pool holds zero active memory and at most `WorkerIdleCap` in its reusable pool (`0` when under pressure). | CBRD-28848 Q10=A (confirmed) |
| C8 | safety | `C8_RefcountNoUaf`: A query-lifetime context (`query_ctx`) never frees while any RPC or parallel worker thread is attached (`ActiveCount > 0`); concurrent `KILL`/end sets `destroyPending` so the last detaching thread destroys it cleanly (zero UAF). | CBRD-28848 Q11=A (confirmed) |
| C9 | safety | `C9_QueryMemExact`: Global query-lifetime runtime memory counter matches `ctxMem` and the exact sum of shard live memory, returning to `0` on immediate or deferred safety-net destruction (zero leak). | CBRD-28848 Q11=A, Q13=A (confirmed) |
| C10 | safety | `C10_ShardOwnershipExclusive`: Each `query_ctx` shard has at most one active owner thread at a time (`Threads ∪ {"detached", "none"}`), live owners must be attached, `AdoptShard` transitions exclusively from `"detached"` (no double-adopt or use-after-transfer), and `shardRemote[s] <= shardLive[s]`. | CBRD-28848 Q12=A/(a), Q12-3=1 (confirmed) |
| C11 | safety | `C11_CacheNoAba`: Per-heap `last_qctx`/`last_shard` cache is tagged with a monotonically increasing unique `qctx->gen` (`lastCtxGen[t] <= ctxGen`), so recycling a parked `spare_qctx` at the same address never lets an undetached parallel worker bypass the `inline_shard` CAS (`inlineUsed`) or dereference a freed heap shard; residual `inlineStaleOwner` is cleared when parked. | CBRD-28848 `d0bc4b3f8b` (`cbrd_27594.sql` fix) |
| C12 | safety | `C6_AbortOnlyBound`: Hard-limit Stage 2 never selects an account with `bound_threads == 0` (e.g. an idle open cursor whose execution RPC unbound its thread heap), and skips `bound_threads == 0` before checking `abort_req != 0` so a late-unbound account carrying a stale `abort_req` never stalls Stage 2 via `already_aborting`. | CBRD-28848 PR #9330 review `6424760390` (`hornetmj`) |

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
| `WorkerAttach(w)` / `WorkerAlloc(w)` / `WorkerReturnToPool(w)` | parallel worker task bracket (`px_worker_manager_global.cpp`) | worker-owned task subheap + atomic coordinator `query_account` |
| `CreateAndAttach` / `ParallelWorkerAttach` / `AttachForFetch` | `QMGR_QUERY_ENTRY` `query_ctx` attach (`query_manager.c`, `px_scan`) | atomic refcount + per-thread shard open |
| `ShardLocalAlloc` / `ShardLocalFree` | `rtmem_qctx_alloc` / `rtmem_free` (`owner_tid == self_tid`) | thread-exclusive shard freelist (0 locks, 0 atomics) |
| `RemoteFreePush` / `OwnerDrainRemote` | `rtmem_free` cross-thread (`query_hash_join.c` `HJOIN_EXCH_BATCH`) | lock-free MPSC CAS push + owner `atomic_exchange(NULL)` drain |
| `AdoptShard` | `rtmem_qctx_adopt_shard` (`BUILDVALUE_OPT` barrier, RPC attach) | O(1) CAS `DETACHED -> self_tid` + `remote_free` drain |
| `Detach` / `RequestDestroy` | `rtmem_qctx_detach` / `rtmem_qctx_destroy` (`QMGR_QUERY_ENTRY`) | atomic refcount + `destroyPending` safety-net bulk reclaim + park into `spare_qctx` (clears caller's `last_qctx` and `inline_shard.owner_tid`/`qctx`) |
| `UndetachedWorkerTouch` / `HeapClear` | `rtmem_qctx_get_or_create_shard` (e.g. `px_query_task`) / `rtmem_heap_clear_internal` | generation-checked `last_qctx` cache hit/miss, `inline_shard_used` CAS `0 -> 1`, and request-end cache drop |

## Fault table

| Fault | Modeled / N/A | Reason |
|---|---|---|
| OOM / HardLimit pressure | modeled (`MonitorRequestReclaim`, `MonitorAbortLargest`) | Core design requirement |
| Query abort / interrupt / KILL TRANSACTION | modeled (`abortReq`, `WorkerSeeAbort`, `RequestDestroy` while busy) | Hard-limit Stage 2 & concurrent kill |
| Concurrent workarea entry | modeled (interleaved `AcquireWorkarea(t)`) | Eliminates PR #9229 unreserved stampede |
| Cross-RPC & parallel worker handoff | modeled (`CreateAndAttach`, `ParallelWorkerAttach`, `AttachForFetch`, `AdoptShard`) | Worker-pool RPC switching and parallel scan/hash join |
| Streaming cross-thread free + shard transfer races | modeled (`RemoteFreePush`, `AdoptShard`, `mutant-use-after-transfer`, `mutant-double-adopt`) | Prevents freelist data races and double-adopt |
| Crash / `kill -9` / WAL / MVCC / HA | N/A | In-memory server runtime memory only; no durable pages or catalog state |

## Mutants and witnesses

| Cfg | Kills / Reaches | Reason |
|---|---|---|
| `RuntimeMemManager.mutant-double-count.cfg` | C1 | Double-counts tunable growth into `gTunable` |
| `RuntimeMemManager.mutant-omit-freeable.cfg` | C1 | Omits `gFreeable` from `ReportedTotal` |
| `RuntimeMemManager.mutant-no-prereserve.cfg` | C2 | Skips pre-reservation against `gGranted` (N×OpMax stampede) |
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
| `ParallelRuntimeMem.mutant-omit-worker.cfg` | C5 | Omits worker allocations from coordinator's combined `qParallelTotal` |
| `ParallelRuntimeMem.mutant-orphan-worker.cfg` | C6 | Lets coordinator finish while a parallel worker is still busy |
| `ParallelRuntimeMem.mutant-leak-pool.cfg` | C7 | Skips trimming worker's `wFreeable` down to `WorkerIdleCap` on pool return |
| `ParallelRuntimeMem.witness-abort-prop.cfg` | `WorkerSeeAbort` | Proves hard-limit abort propagates from coordinator to attached worker |
| `ParallelRuntimeMem.witness-abort-cancel.cfg` | `MonitorCancelAbort` | Proves pending abort is cancelled cleanly if pressure subsides |
| `QueryCtxHandoff.mutant-destroy-while-attached.cfg` | C8 | Destroys `query_ctx` while another RPC/worker thread is still attached (UAF) |
| `QueryCtxHandoff.mutant-storeload-split.cfg` | C8 | Models pre-fix x86-64 TSO StoreLoad reordering between `store(destroy_pending)` and `load(active_users)` (leaks live `query_ctx`) |
| `QueryCtxHandoff.mutant-account-free-on-destroy.cfg` | C8 | Frees `workmem_query_account_t` on `query_ctx` destroy while an external operator still holds a pointer (UAF on `ReleaseAccountRef`) |
| `QueryCtxHandoff.mutant-park-account-with-ext.cfg` | C8 | Parks `workmem_query_account_t` into `spare_acc` while an external holder still holds a ref (`accRefs > 1`) |
| `QueryCtxHandoff.mutant-leak-deferred.cfg` | C9 | Forgets to subtract `ctxMem` from `gQueryMem` on deferred destroy |
| `QueryCtxHandoff.mutant-use-after-transfer.cfg` | C10 | Former owner writes locally to a detached/transferred shard |
| `QueryCtxHandoff.mutant-double-adopt.cfg` | C10 | Second thread steals an actively owned shard without CAS on `"detached"` |
| `QueryCtxHandoff.mutant-last-qctx-aba.cfg` | C8, C11 | Models pre-fix `last_qctx` cache without `qctx->gen` or `HeapClear` drop; catches UAF of freed non-inline heap shard `"s2"` after `spare_qctx` reuse |
| `QueryCtxHandoff.mutant-inline-shard-aba.cfg` | C10, C11 | Same `last_qctx_aba` mutant without clearing `inline_shard.owner_tid` on `spare_qctx` park; catches ABA double-use bypassing `inline_shard_used` CAS on `"s1"` |
| `QueryCtxHandoff.witness-handoff.cfg` | `AttachForFetch` | Proves cross-RPC thread handoff (T1 -> T2) is reachable |
| `QueryCtxHandoff.witness-concurrent-px.cfg` | `ParallelWorkerAttach` | Proves concurrent coordinator+worker attach (`ActiveCount >= 2`) is reachable |
| `QueryCtxHandoff.witness-deferred-kill.cfg` | `RequestDestroy` (busy) | Proves concurrent kill defers destroy until last active thread detaches |
| `QueryCtxHandoff.witness-adopt-and-remote.cfg` | `AdoptShard` + `RemoteFreePush` | Proves O(1) shard transfer and streaming MPSC `remote_free` coexist cleanly |
| `QueryCtxHandoff.witness-account-outlives-ctx.cfg` | `ReleaseAccountRef` | Proves `workmem_query_account_t` safely outlives `query_ctx` destroy (`unlinked -> absent`) while referenced externally |
| `QueryCtxHandoff.witness-spare-recycle.cfg` | `CreateAndAttach` (recycled) | Proves `spare_qctx` address recycling across generations (`spareParked -> live`) is reachable |

## Why the initial model missed the `cbrd_28247` / policy-toggle bugs

- **`workmem_query_account_t` UAF**: the initial `QueryCtxHandoff.tla` omitted external operators (e.g. `memoize::storage` on a cached XASL clone) and bound thread heaps holding a pointer to `qctx->account` beyond `query_ctx` destroy; now modeled via `accState`/`accRefs`/`extHolders` and `mutant-account-free-on-destroy.cfg`.
- **`rtmem_qctx` StoreLoad race**: the initial `QueryCtxHandoff.tla` modeled `Detach` (decrement + read `destroyPending`) and `RequestDestroy` (write `destroyPending` + read `ActiveCount`) as single sequentially-consistent transitions, hiding x86-64 TSO StoreLoad reordering; fixed by unifying into a single atomic `ctxRefs` (owner ref 1 dropped once via `atomic_exchange(destroy_pending, 1) == 0`) and pinned by `mutant-storeload-split.cfg`.
- **`work_memory_policy` toggle drift**: the initial `RuntimeMemManager.tla` had no dynamic `TogglePolicy` transition; added `policy`, `countedInAuto`, `gActiveAuto`, idle-zero invariant in `C3_IdleClean`, and `mutant-policy-toggle-drift.cfg`.
- **C4 idle-pool abort & C1/C2/C10 code↔model sync**: `MonitorAbortLargest` previously guarded on `gFreeable = 0`, which matched neither idle client-waiting threads (which self-drain only on next activity) nor the fixed `total - freeable > limit` (`gUntunable + gTunable > HardLimit`) guard in `runtime_memory.c`. Updated `MonitorAbortLargest` and `badAbortWithFreeable` accordingly (`mutant-skip-reclaim` still killed). In code, `C1` (double-count) was fixed via `workmem_area_t::backed_by_heap` + `rtmem_workbuf_alloc`, `C2` uses lock-free CAS pre-reservation on `g_wm_grant.granted_bytes` (linearized at the successful CAS, matching `AcquireWorkarea`), and `C10` (worker attach) is enforced uniformly by `rtmem_worker_guard` (including hash-join workers).
- **`last_qctx`/`last_shard` ABA & `inline_shard` race (`cbrd_27594.sql`)**: `QueryCtxHandoff.tla` did not previously model the per-heap `last_qctx`/`last_shard` fast-path cache, `spare_qctx` address recycling, or `inline_shard_used` CAS acquisition (`0 -> 1`). An undetached parallel worker (such as `px_query_task` inside its parent barrier) kept `last_qctx`/`last_shard` pointing at a recycled `spare_qctx` whose residual `inline_shard.owner_tid` still matched the worker, letting it bypass the `inline_shard_used` CAS and collide concurrently with another thread on `&qctx->inline_shard` (or dereference a freed heap shard). Added `ctxGen`, `spareParked`, `inlineUsed`, `inlineStaleOwner`, `lastCtxGen`, `lastShard`, `UndetachedWorkerTouch`, `HeapClear`, `C11_CacheNoAba`, and `mutant-last-qctx-aba.cfg`.
- **Unbound open cursor stalling Stage 2 (`PR #9330` review `6424760390`)**: `RuntimeMemManager.tla` previously had only `"idle"` (0 bytes) and `"running"` (bound) phases, so it could not represent a non-holdable open cursor whose execution RPC unbound its thread heap (`bound_threads == 0`) while keeping `qctx` untunable bytes alive. Added `"cursor_open"`, `ParkCursor(t)`, `CloseCursor(t)`, `MonitorCancelAbort`, `C6_AbortOnlyBound`, `CursorWellFormed`, `mutant-abort-unbound.cfg` (depth 7), `mutant-stall-on-unbound-abort.cfg` (depth 9), and `witness-cursor-bypass.cfg` (depth 8).

## Result

- Date: 2026-12-20 (`--final --workers 8` full check, updated after packing `ref_and_bound` and skipping `bound_threads == 0` before `abort_req != 0` in `8c1218dae4`)
- Verdict: **`RESULT: OK` (`43/43` cfgs passed)** (TLAPS 요청 없음):
  - Run ID: `CBRD-28848-20261220-015653-3169599` (`.git_ignored_dir/scratch/tla/CBRD-28848-20261220-015653-3169599`, full `--final`, 0 failed; cached hits from `CBRD-28848-20261220-011931-3026481` and `CBRD-28848-20261220-012149-3074079`)
- Spec SHA-256:
  - `RuntimeMemManager.tla`: `432065208d081d3c578a40c685f7f9cc368fb0b18467c295b46b08046cbe7adc`
  - `ParallelRuntimeMem.tla`: `27bd3a40aa4de5970ffb33be92bc169f032c64e27aab787a3b18a3ce23464bf4`
  - `QueryCtxHandoff.tla`: `c2b152c27ebefd7b86610433aa944bb60df67e12dffbdf6362e131679bd2e202`
- Summary per module:
  - `RuntimeMemManager` (17/17 PASS): main PASS (`3,793,571/573,194`, depth 52, 73s), `scale-1` PASS (`176,782,579/19,095,285`, depth 50, 1,372s), **9/9 mutants killed** (incl. `mutant-abort-parked` → `C3_IdleClean` depth 8, `mutant-abort-unbound` → `C6_AbortOnlyBound` depth 7, `mutant-stall-on-unbound-abort` → `C6_AbortOnlyBound` depth 9), **5/5 witnesses reached** (incl. `witness-cursor-bypass` depth 8), **`apalache-indinv` PASS (25s)**.
  - `ParallelRuntimeMem` (8/8 PASS): main PASS (`21,681/3,876`, depth 24, 2s), `scale-1` PASS (`177,603/24,876`, depth 27, 6s), 3/3 mutants killed, 2/2 witnesses reached, **`apalache-indinv` PASS (11s)**.
  - `QueryCtxHandoff` (18/18 PASS): main PASS (`6,068,469/778,485`, depth 23, 67s), `scale-1` PASS (`12,179,165/1,492,615`, depth 27, 155s), **9/9 mutants killed** (incl. `mutant-park-account-with-ext` → `C8_RefcountNoUaf` depth 5, `mutant-last-qctx-aba` → `C8_RefcountNoUaf` depth 8, `mutant-inline-shard-aba` → `C10_ShardOwnershipExclusive` depth 8), **6/6 witnesses reached** (incl. `witness-spare-recycle` depth 6), **`apalache-indinv` PASS (19s)**.
