# ADR 0099: Runtime Memory Allocator and Decoupled Work Memory Manager (CBRD-28848)

- Status: Accepted (2026-12-17, CBRD-28848 grill-with-tla Q1–Q13 confirmed)
- Formal spec: `docs/tla/CBRD-28848/` (`RESULT: OK`, run `.git_ignored_dir/scratch/tla/CBRD-28848-20261217-173431-3249742`, 30/30 TLC + Apalache checks)

## Context

`cub_server` splits query-execution dynamic memory between per-thread `hl_lea` private heaps (`db_private_alloc`, `heap_id != 0`) and global `malloc`. `hl_lea` clears internal state on request end (`db_clear_private_heap`) without returning freed memory to the OS, and operators (`external_sort`, `query_hash_join`, hash GROUP BY, hash list scan, `memoize`, `subquery_cache`) enforce independent ceilings without a server-wide runtime memory budget. Under concurrent workloads, server RSS grows monotonically and triggers OOM kills.

An earlier attempt (closed PR #9229) combined an `AllocSet`-style bump allocator with an embedded budget tracker, leaving 8 blocking defects (cross-thread owner UAF, stale frees on merged buckets, non-atomic globals, release overflow, double counting, small-container ceiling blowup, unreserved concurrent grant stampede, and missing RSS/OLTP gains).

## Decisions

1. **Scope & Naming (Q1, Q5)**: Exclude shared server buffers and caches (page buffer, log buffer, XASL/filter/list caches). Manage all per-thread, per-request, and per-query dynamic execution memory under the name **runtime memory** (`runtime_memory` / `rtmem_*`).
2. **Decoupled Architecture (Q2=A)**: Separate the **runtime memory allocator** (`src/base/runtime_memory.*`) from the **work memory manager** (`src/base/work_memory.*`). Both land together in CBRD-28848.
3. **Full `hl_lea` Replacement & Query-Owned `malloc` Migration (Q3=B+A, Q11=A)**:
   - Replace `hl_lea` 100% with the thread-local `rtmem` allocator (`heap_id != 0` = thread-local runtime heap, zero locks; `heap_id == 0` = global `malloc`).
   - Migrate query-owned server raw `malloc` sites into the thread-local runtime heap (~125 single-request sites + C++ allocator adapter) or `query_ctx` (~10 cross-RPC and parallel handoff sites). Retain global `malloc` strictly for shared caches/boot tables/daemons (`xasl_cache`, `filter_pred_cache`, `list_query_cache`, `partition`, `domain_rules`, `tran_entries_p`, `modified_classes_p`, `vacuum`, `dblink_2pc_daemon`, `serial`) and client-only code (`cursor.c`, `CS_ONLY`).
4. **Pure Extent/Segment Allocator (Q4=A, Q10=A)**:
   - No `AllocSet` hybrid. Use segregated freelists, chunk splitting, 16B inline boundary-tag adjacent coalescing, 2% incremental extents (`32 KiB → 1 MiB`), hierarchical subheap trees, a separate LIFO scratch stack, incremental thread-local `mmap` segments (`512 KiB → 256 MiB`), `> 1 MiB` dedicated `DIRECT_MMAP` extents with immediate `munmap`, and an out-of-band 2-level address side table (`64 KiB` granularity).
   - Return empty segments via `munmap` and partial runs via `madvise(MADV_DONTNEED)` / `MAP_NORESERVE` in `>= 256 KiB` batches. Minimize the reusable pool on worker-pool idle return; `munmap` all segments on thread exit.
5. **Adaptive Freeable Pool & Two-Stage Hard Limit (Q6=C, Q7=A, Q8=A)**:
   - Parameters: `runtime_memory_target` (default `0` = 50% of cgroup-aware available RAM), `runtime_memory_limit` (default `0` = `max(2 GiB, 80% available RAM)`, floored at `target`, decoupled from `2*target`), `work_memory_policy` (`AUTO` default / `MANUAL`). Existing operator params act as per-operator ceilings in `AUTO` and fixed limits in `MANUAL`.
   - Per-thread freeable pool cap: `max(1 MiB, min(5 MiB, target / (4 * max_threads)))`, drained to `0` under hard-limit pressure. Total runtime memory = `untunable + tunable + freeable` (no double count, no omitted pool).
   - Pre-reservation prevents concurrent `N × OpMax` grant stampedes (`C2_GrantBounded`). Atomic `global_bound` pull triggers cooperative operator shrink/spill.
   - Hard-limit enforcement runs in 2 stages: Stage 1 sets atomic reclaim flags so each thread self-drains its freeable pool to `0` (and spills release directly to OS under pressure); Stage 2 aborts only the largest combined (coordinator + parallel workers) untunable query and immediately cancels pending aborts if total drops back `<= limit`.
6. **Parallel Workers & `query_ctx` Lock-Free Synchronization (Q9=A, Q11=A, Q12=A/(a), Q12-3=1)**:
   - `THREAD_LOCAL` runtime heap pointers never cross threads (`optdebug` asserts `owner_tid == current_tid`).
   - `query_ctx` (attached to `QMGR_QUERY_ENTRY`, unified single atomic refcount + deferred destroy) uses **per-thread shards** (0 locks, 0 atomics on local alloc/free), **O(1) shard ownership transfer** (`rtmem_qctx_adopt_shard`: CAS `DETACHED -> self_tid` + `remote_free` drain, 0 side-table rewrites), and a **lock-free MPSC `remote_free` stack** (1 CAS) for pre-barrier streaming cross-thread frees (`query_hash_join.c` 16 KiB `HJOIN_EXCH_BATCH` build/probe exchanges).
   - **Intentional exception to `cpp-perf-rules` `ALLOC-08` / `A64`** ("memory freed cross-thread must live on the global heap"): `query_ctx` objects intentionally cross threads (cross-RPC fetch handoffs and parallel worker↔coordinator streaming exchanges) without falling back to the global `malloc` heap, because (a) putting them on `malloc` would lose query-lifetime accounting, Stage 2 hard-limit tracking, and deterministic RSS return via `munmap`; (b) a remote thread **never** touches the owner shard's non-atomic freelist or boundary tags—it only executes one `CAS` push onto the shard's cache-line-isolated (`alignas(64)`) MPSC `remote_free` stack, and the owning thread (or the post-barrier adopter after `CAS owner_tid: 0 -> self_tid`) drains it exclusively; and (c) `THREAD_LOCAL` `rtmem_heap` still strictly enforces `ALLOC-08` (`assert(meta->owner_tid == current_tid)`).
   - `px_scan_result_handler.cpp` `BUILDVALUE_OPT` moves aggregate merge after the worker barrier (each worker holds its partial aggregate in its own shard; coordinator adopts shards and merges locally), removing `writer_results_mutex` contention and `rehome_agg_list` `BORROW`/`RESTORE` deep copies.
   - `db_private_free(NULL, ptr)` (`heap_id != 0`) ALWAYS consults the 2-level side table before touching `ptr - 16`: `NULL` (non-`rtmem` / `malloc` pointer) asserts in `optdebug` and safely falls back to `free(ptr)` + diagnostic counter in `release`.
7. **Primary Free Path vs Safety-Net Bulk Reclaim (Q13=A)**:
   - Explicit individual free (local free after shard adopt, or `remote_free` for streaming exchanges) is the primary path.
   - Bulk reclaim at `query_ctx` refcount-0 and request end (`db_clear_private_heap`) is a **safety net** guaranteeing zero permanent server RSS leaks even if a caller misses a free.
   - To prevent hiding leaks: `query_ctx` normal-exit leftover chunks trigger an immediate `optdebug` `assert` (error/abort exits log warning + counter), and `release` reclaims unconditionally while incrementing `rtmem_qctx_safety_reclaimed_{bytes,chunks}` and logging warnings. Request-lifetime `db_clear_private_heap` keeps compatibility with existing `develop` callers via safety-net reclaim + `rtmem_req_safety_reclaimed_{bytes,chunks}` counters + `optdebug` threshold warning log.

## Consequences

- Zero lock contention on single-request and post-barrier parallel hot paths (host microbench: `3.37–5.79 ns/op` vs `1,166–2,894 ns/op` for a shared mutex at 4–8 threads; O(1) shard adopt `20.07 ns/shard`).
- All 35 TLA+ safety, mutant, witness, scale, and Apalache inductive invariant checks (`C1–C10`, including unified `ctxRefs`, refcounted `workmem_query_account_t`, and dynamic `work_memory_policy` toggle) pass.
- Implementation must register `runtime_memory` and `work_memory` in both `cubrid` and `sa` CMake targets, pass `optdebug`/`release` builds, containerized CTP, `MALLOC_CHECK_=3`, and local RSS/OLTP/TPC-H A/B gates against `develop`.
