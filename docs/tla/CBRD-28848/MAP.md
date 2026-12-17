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

## Refinement map (Design — pre-implementation)

| Model action / var | Planned code site | One step because |
|---|---|---|
| `StartQuery(t)` / `FinishQuery(t)` | `rtmem_request_begin` / `rtmem_request_end` (`net_server_request`) | single-thread state transition + atomic global counter update |
| `AllocUntunable(t)` | thread runtime heap extent alloc (`rtmem_alloc`) | thread-owned heap + atomic global counter |
| `AcquireWorkarea(t)` | work memory manager grant (`workmem_acquire`) | global work memory lock / atomic pre-reservation |
| `GrowTunable(t)` / `PullShrink(t)` | operator growth / atomic pull of `gBound` + spill | thread-owned operator + atomic load of `gBound` |
| `MonitorRequestReclaim` / `ThreadDrainFreeable(t)` | hard-limit Stage 1 flag / thread self-drain | atomic flag only (no cross-thread heap deref) |
| `MonitorAbortLargest` / `MonitorCancelAbort` | hard-limit Stage 2 victim selection / cancellation | atomic abort flag on largest combined untunable query |
| `WorkerAttach(w)` / `WorkerAlloc(w)` / `WorkerReturnToPool(w)` | parallel worker task bracket (`px_worker_manager_global.cpp`) | worker-owned task subheap + atomic coordinator `query_account` |
| `CreateAndAttach` / `ParallelWorkerAttach` / `AttachForFetch` | `QMGR_QUERY_ENTRY` `query_ctx` attach (`query_manager.c`, `px_scan`) | atomic refcount + per-thread shard open |
| `ShardLocalAlloc` / `ShardLocalFree` | `rtmem_qctx_alloc` / `rtmem_free` (`owner_tid == self_tid`) | thread-exclusive shard freelist (0 locks, 0 atomics) |
| `RemoteFreePush` / `OwnerDrainRemote` | `rtmem_free` cross-thread (`query_hash_join.c` `HJOIN_EXCH_BATCH`) | lock-free MPSC CAS push + owner `atomic_exchange(NULL)` drain |
| `AdoptShard` | `rtmem_qctx_adopt_shard` (`BUILDVALUE_OPT` barrier, RPC attach) | O(1) CAS `DETACHED -> self_tid` + `remote_free` drain |
| `Detach` / `RequestDestroy` | `rtmem_qctx_detach` / `rtmem_qctx_destroy` (`QMGR_QUERY_ENTRY`) | atomic refcount + `destroyPending` safety-net bulk reclaim |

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
| `ParallelRuntimeMem.mutant-omit-worker.cfg` | C5 | Omits worker allocations from coordinator's combined `qParallelTotal` |
| `ParallelRuntimeMem.mutant-orphan-worker.cfg` | C6 | Lets coordinator finish while a parallel worker is still busy |
| `ParallelRuntimeMem.mutant-leak-pool.cfg` | C7 | Skips trimming worker's `wFreeable` down to `WorkerIdleCap` on pool return |
| `ParallelRuntimeMem.witness-abort-prop.cfg` | `WorkerSeeAbort` | Proves hard-limit abort propagates from coordinator to attached worker |
| `ParallelRuntimeMem.witness-abort-cancel.cfg` | `MonitorCancelAbort` | Proves pending abort is cancelled cleanly if pressure subsides |
| `QueryCtxHandoff.mutant-destroy-while-attached.cfg` | C8 | Destroys `query_ctx` while another RPC/worker thread is still attached (UAF) |
| `QueryCtxHandoff.mutant-storeload-split.cfg` | C8 | Models pre-fix x86-64 TSO StoreLoad reordering between `store(destroy_pending)` and `load(active_users)` (leaks live `query_ctx`) |
| `QueryCtxHandoff.mutant-account-free-on-destroy.cfg` | C8 | Frees `workmem_query_account_t` on `query_ctx` destroy while an external operator still holds a pointer (UAF on `ReleaseAccountRef`) |
| `QueryCtxHandoff.mutant-leak-deferred.cfg` | C9 | Forgets to subtract `ctxMem` from `gQueryMem` on deferred destroy |
| `QueryCtxHandoff.mutant-use-after-transfer.cfg` | C10 | Former owner writes locally to a detached/transferred shard |
| `QueryCtxHandoff.mutant-double-adopt.cfg` | C10 | Second thread steals an actively owned shard without CAS on `"detached"` |
| `QueryCtxHandoff.witness-handoff.cfg` | `AttachForFetch` | Proves cross-RPC thread handoff (T1 -> T2) is reachable |
| `QueryCtxHandoff.witness-concurrent-px.cfg` | `ParallelWorkerAttach` | Proves concurrent coordinator+worker attach (`ActiveCount >= 2`) is reachable |
| `QueryCtxHandoff.witness-deferred-kill.cfg` | `RequestDestroy` (busy) | Proves concurrent kill defers destroy until last active thread detaches |
| `QueryCtxHandoff.witness-adopt-and-remote.cfg` | `AdoptShard` + `RemoteFreePush` | Proves O(1) shard transfer and streaming MPSC `remote_free` coexist cleanly |
| `QueryCtxHandoff.witness-account-outlives-ctx.cfg` | `ReleaseAccountRef` | Proves `workmem_query_account_t` safely outlives `query_ctx` destroy (`unlinked -> absent`) while referenced externally |

## Why the initial model missed the `cbrd_28247` / policy-toggle bugs

- **`workmem_query_account_t` UAF**: the initial `QueryCtxHandoff.tla` omitted external operators (e.g. `memoize::storage` on a cached XASL clone) and bound thread heaps holding a pointer to `qctx->account` beyond `query_ctx` destroy; now modeled via `accState`/`accRefs`/`extHolders` and `mutant-account-free-on-destroy.cfg`.
- **`rtmem_qctx` StoreLoad race**: the initial `QueryCtxHandoff.tla` modeled `Detach` (decrement + read `destroyPending`) and `RequestDestroy` (write `destroyPending` + read `ActiveCount`) as single sequentially-consistent transitions, hiding x86-64 TSO StoreLoad reordering; fixed by unifying into a single atomic `ctxRefs` (owner ref 1 dropped once via `atomic_exchange(destroy_pending, 1) == 0`) and pinned by `mutant-storeload-split.cfg`.
- **`work_memory_policy` toggle drift**: the initial `RuntimeMemManager.tla` had no dynamic `TogglePolicy` transition; added `policy`, `countedInAuto`, `gActiveAuto`, idle-zero invariant in `C3_IdleClean`, and `mutant-policy-toggle-drift.cfg`.
- **C4 idle-pool abort & C1/C2/C10 code↔model sync**: `MonitorAbortLargest` previously guarded on `gFreeable = 0`, which matched neither idle client-waiting threads (which self-drain only on next activity) nor the fixed `total - freeable > limit` (`gUntunable + gTunable > HardLimit`) guard in `runtime_memory.c`. Updated `MonitorAbortLargest` and `badAbortWithFreeable` accordingly (`mutant-skip-reclaim` still killed). In code, `C1` (double-count) was fixed via `workmem_area_t::backed_by_heap` + `rtmem_workbuf_alloc`, `C2` uses lock-free CAS pre-reservation on `g_wm_grant.granted_bytes` (linearized at the successful CAS, matching `AcquireWorkarea`), and `C10` (worker attach) is enforced uniformly by `rtmem_worker_guard` (including hash-join workers).

## Result

- Date: 2026-12-18 (`--final` full check, updated after C4 `total - freeable > limit` sync)
- Verdict: **`RESULT: OK`** (35/35 cfgs passed; TLAPS 요청 없음)
- Run dir: `.git_ignored_dir/scratch/tla/CBRD-28848-20261218-043643-1988591`
- Spec SHA-256:
  - `RuntimeMemManager.tla`: `e9328b66e2570a1b3bea9513b08e35d3d4c126aa150b961613e00b531c2459c8`
  - `ParallelRuntimeMem.tla`: `27bd3a40aa4de5970ffb33be92bc169f032c64e27aab787a3b18a3ce23464bf4`
  - `QueryCtxHandoff.tla`: `b03df4e2c6a9ad24e51a249d061997d1ce110eb326cc37cc2938d610bc696cea`
- Summary per module:
  - `RuntimeMemManager`: main PASS (`2,161,633/328,344`, depth 47, 26s), `scale-1` PASS (`89,881,467/9,898,157`, depth 45, 998s), 6/6 mutants killed, 4/4 witnesses reached, **`apalache-indinv` PASS (11s)**.
  - `ParallelRuntimeMem`: main PASS (`21,681/3,876`, depth 24, 2s), `scale-1` PASS (`177,603/24,876`, depth 27, 3s), 3/3 mutants killed, 2/2 witnesses reached, **`apalache-indinv` PASS (6s)**.
  - `QueryCtxHandoff`: main PASS (`197,193/29,620`, depth 20, 4s), `scale-1` PASS (`420,609/58,876`, depth 22, 7s), 6/6 mutants killed, 5/5 witnesses reached, **`apalache-indinv` PASS (8s)**.
