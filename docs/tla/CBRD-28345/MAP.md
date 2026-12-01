# CBRD-28345 — Streaming Hash Join (`HashJoinPipeline` + `ParallelHashBuild` + `ParallelHashProbe` + `ProbeExchangeQueue`)

Design-phase abstract models for CBRD-28345:
1. **`HashJoinPipeline.tla`**: `HASHBUILD_PROC` (`aptr`) + `scan_ptr` `next()`-state-machine HashProbe (`Scan0 -> HJ1 -> HJ2 -> Consumer`), dynamic Hybrid Hash Join spill (with part-0 eviction on extreme skew), strict per-node memory budget (`C7`) with extreme-skew 2-chunk multi-pass (`p2Matched` bitmap), multi-column blocked Bloom runtime filter over canonicalized common-domain key hashes (`C3`), ADR 0069 permanent page latch safety (`C4`), early stop, cancel/error cleanup, and cached-plan (`xcache`) clone reuse.
2. **`ParallelHashBuild.tla`**: Radix-partitioned 2-Wave lock-free shared-HT parallel build for `HASHBUILD_PROC` (`Q10`): Wave B1 worker-private radix buffers + worker-private Blocked Bloom RTFs + dynamic Hybrid Hash spill / part-0 eviction (0 locks, 0 atomics); leader barrier merging RTFs via bitwise OR, linking spill lists in O(W), and allocating ONE exact-sized shared bucket array; Wave B2 disjoint radix-slice indexing into shared `HT[0]` (0 locks, 0 atomics, 0 false sharing); atomic publish as read-only for probe workers.
3. **`ParallelHashProbe.tla`**: `px_scan` parallel workers executing a 2-stage `scan_ptr` HashProbe chain over shared read-only hash tables with worker-private spill buffers and synchronized stage-by-stage Phase 2 drain (`Q5 = a + b-2`).
4. **`ProbeExchangeQueue.tla`**: Adaptive serial-to-parallel probe exchange queue (`A nl B nl C hj D hj E` where driving scan `A` is serial below `parallel_scan_page_threshold`, while the serial prefix emits real bytes exceeding `parallel_hash_join_page_threshold` at `dist_stage_idx`) over a hardened bounded MPMC buffer-pool queue (`free_q <-> work_q` in `px_thread_safe_queue`): actual-byte promotion gate, bounded buffer-pool backpressure, boundary rollover and single-row oversize transport over ADR 0016 MinimalTuple format, `push_last()` EOF signaling, `abort()` full-queue wakeup, and spill/Phase 2 integration (ADR 0073).

Grounded against CUBRID develop `d8ba77aa36` (`src/query/query_hash_join.c`, `src/query/query_executor.c`, `src/optimizer/plan_generation.c`, `src/optimizer/query_planner.c`, `src/query/scan_manager.c`, `src/query/expr_batch.c`, `src/query/qfile_tuple_layout.h`, `src/query/domain_rules.c`, `src/base/memory_hash.c`, `src/base/language_support.c`, `src/object/object_primitive.c`, `src/query/parallel/px_thread_safe_queue.hpp`, `src/query/parallel/px_thread_safe_queue.cpp`, `src/query/parallel/px_scan/px_scan_task.cpp`, `src/query/parallel/px_scan/px_scan_checker.cpp`, `src/query/xasl.h`).

Literature basis: Hybrid Hash Join (Shapiro, ACM TODS 1986; Zeller & Gray, VLDB 1990), Exchange operator (Graefe, *"Encapsulation of Parallelism in the Volcano Query Processing System"*, Proc. ACM SIGMOD 1990, pp. 102–111), Volcano/iterator pipelines (Graefe, ACM CSUR 1993), "Morsel-Driven Parallelism: A NUMA-Aware Query Evaluation Framework for the Many-Core Age" (Leis et al., SIGMOD 2014), PostgreSQL 20devel `nodeHashjoin.c` / `nodeHash.c` (per-node `work_mem`, U-curve batching, extreme-skew handling, shared read-only hash tables across parallel workers). The 64-bit word 2-bit runtime filter layout (`word_idx = (h >> 6) & word_mask`, `mask = (1ULL << ((h >> 26) & 63)) | (1ULL << (h & 63))`) is specified directly by this design (single 64-bit word access, 2 probe bits per key).

Trace validation: recorded runs of an instrumented build of engine commit `dcecfd40e1` are checked against all four models (`## Trace validation`).

## Design Decisions & Grilling Frontier

| Item | Decision / Options | Status |
|---|---|---|
| Pipeline architecture (`Mode = "scan_ptr"`) | `HASHBUILD_PROC` (`aptr`) + `scan_ptr` `next()` HashProbe (`func_vector[level] = qexec_execute_hash_probe`); retire legacy `HASHJOIN_PROC` (preserve `HASH_METH_HYBRID` in `scan_manager.c` for `HASH_LIST_SCAN` only) | Locked Round 2–3 (`Q2`, `Q8`) |
| Build streaming & side choice | Stream directly into `HASHBUILD_PROC` (no build temp list); build side chosen at plan time via `qo_hjoin_cost` (`INNER` smaller, `LEFT`/`SEMI`/`ANTI` inner, `RIGHT` outer swapped to `JOIN_LEFT`) | Locked Round 1 (`Q3`) |
| Spill policy | Hybrid Hash Join (part 0 in RAM using ADR 0016 MinimalTuple bump-arena, parts `1..P-1` spilled sequentially to `QFILE_LIST_ID` via raw tuple copy) + extreme-skew chunked multi-pass (`p2Matched` bitmap); forward-only Phase 2 (Phase 2 Role Reversal & `small LEFT JOIN big` outer-build deferred to follow-up tickets) | Locked Round 1–3 (`Q4`, `Q9`) |
| Memory budget (`BudgetPolicy = "per_node"`) | Independent per-node budget `max_hash_list_scan_size` (default 8 MB per join stage), accounting actual resident bytes (buckets + entries + packed tuple payload + spill I/O buffers); shared single HT copy across parallel workers (`htCopies <= 1`) | Locked Round 3 (`Q7`) |
| Parallelism (`Q5 = a + b-2`, `Q10`) | Exclude `HASHBUILD_PROC` itself from `px_query_executor` (`px_query_task.cpp:158-229` preserves only `xasl->list_id` and destroys `build_state` in `qexec_clear_xasl_for_parallel_aptr`), keeping sibling non-hashbuild `aptr` subqueries parallel-eligible + full `px_scan` parallel probe & synchronized Phase 2 (`ParallelHashProbe.tla`) + Radix-Partitioned 2-Wave lock-free parallel build (`ParallelHashBuild.tla`; if perf measurement exposes a bottleneck, evaluate 1-Wave CAS insert, adaptive serial/parallel build threshold, or dynamic radix slice work-stealing) | Locked Round 1 & 4 (`Q5`, `Q10`) |
| Runtime filter (`Q6`, `Q11`) | Unified Blocked Bloom RTF (single 64-bit word / 2 bits, multi-column + all-type, multi-stage pushdown, 4096-row adaptive disable) + ADR 0016 MinimalTuple inline HT payload (`qfile_tuple_layout.h`); **C3 canonical-domain hashing rule**: build, probe, and RTF all hash the post-coercion common-domain key (`domain_decide_hash_join_key`, CBRD-27583) via `qdata_hash_scan_key(..., UINT_MAX)` + 64-bit mix; **`expr_batch` fast raw-record RTF path** covers BOTH `DOMAIN_HASH_KEY_AS_IS` AND compile-time fixed conversions (`DOMAIN_HASH_KEY_CONVERTED`: `SHORT`/`INT`->`BIGINT`, `INT`/`FLOAT`->`DOUBLE`, `INT`/fixed-`NUMERIC`->fixed-`NUMERIC` scale-up, `CHAR`<->`VARCHAR` & same-codeset cross-collation via `common_collation_id` after LZ4 decode + trailing-space trim), falling back to the row path only for charset transcoding, string<->number/date, floating `NUMERIC`, `JSON`, or scratch-exceeding compressed strings | Locked Round 1 & 4 (`Q6`, `Q11`) |
| Serial-to-parallel probe exchange queue & `px_thread_safe_queue` | When the driving scan is serial, track actual packed bytes at `dist_stage_idx` (fixed to immediately before the first `TARGET_HASH_PROBE`); once actual bytes cross `parallel_hash_join_page_threshold`, reserve workers via `compute_parallel_degree` + `try_reserve_workers` once (on failure stay serial) and switch subsequent rows onto a single shared bounded MPMC buffer-pool queue (`free_q <-> work_q`, hardened `px_thread_safe_queue` with power-of-2 mask, cache-line padding, Dekker waiter wakeup, draining `push_last()`, dual-condvar `abort()`). Rows use the ADR 0016 Phase 2 probe-spill MinimalTuple format (sharing worker restore code); oversize rows (`> 32 KiB`) flush partial buffer and ride 1 credit buffer token atomically; `px_scan` exclusion rules apply; spilled partitions route to worker-private `w_probe_spill[p]` (ADR 0073) | Locked (ADR 0073) |
| Cost model & trace (`Q12`) | Update `qo_hjoin_cost` (streaming + actual tuple-byte spill + parallel build/probe cost) and `SET TRACE` (`HASH BUILD` / `HASH PROBE` / spill / RTF array / parallel threads / exchange queue); keep `h-join` in `qo_plan_fprint` | Locked Round 3 (`Q12`) |

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | Every successful execution without LIMIT emits the exact relational join result (INNER, LEFT, RIGHT-swapped, SEMI, ANTI, NULL keys, multi-stage spilled partitions, extreme-skew multi-pass chunks, parallel 2-wave build, and parallel `px_scan` workers — zero lost, duplicated, or upstream-corrupted rows); with LIMIT K, it emits `min(K, |FullResult|)` valid rows and never leaks Phase 2 rows after stopping. | CBRD-28345 Acceptance Criteria |
| C2 | On the in-memory streaming path, build, probe, and intermediate join output perform zero temp-list writes (`buildListWrites = 0 /\ probeListWrites = 0 /\ outputListWrites = 0`), and an unspilled build performs zero spill-list writes (`~spill1 => spillListWrites = 0`). | CBRD-28345 Implementation; `cubrid-tla` P83 |
| C3 | A runtime filter (single- or multi-column Blocked Bloom) drops a probe row only when no build row has a matching key: installed only after complete build (and bitwise-OR merge across all Wave B1 workers), never on a preserved side (`LEFT`, `RIGHT`, `ANTI`), and always hashing the exact post-coercion common-domain key (`domain_decide_hash_join_key` + `qdata_hash_scan_key`) so CUBRID `NUMERIC`, `CHAR`/`VARCHAR` (LZ4/padding/empty-string), and non-binary collations never produce false negatives. | CBRD-27361 C2 (`docs/tla/CBRD-27361-runtime-filter/MAP.md`); CBRD-28345 |
| C4 | No nested statement (`dptr` correlated subquery, SP SQL) or downstream permanent-page fix starts while the driving probe scan holds a permanent file page latch (`fixed_scan`, `covered_visit`, `page_batch`). | ADR 0069 C2 (`docs/adr/0069-nested-statement-starts-with-no-permanent-page-held.md`) |
| C5 | On every exit path (normal, LIMIT stop, worker/leader error, user cancel), no permanent page latch, hash table, worker radix buffer, or temp spill file leaks; no worker writes overlapping buckets in Wave B2 (`NoBucketWriteRace`) or reads an unpublished/freed hash table (`BuildBeforeProbePublish`, `NoUseAfterFree`); no stale `probeState` or `rtf` pointer survives into a subsequent execution of the cached XASL clone; and a user cancel or worker error is never swallowed into success. | `cubrid-tla` P70; `docs/tla/parallel-hash-join/MAP.md` C4/C8; `docs/tla/CBRD-27361-runtime-filter/MAP.md` C1 |
| C6 | Every serial, parallel, and adaptive exchange-queue execution sequence terminates cleanly (`AlwaysFinishes`, `BuildFinishes`, `ParallelFinishes`, `ExchangeFinishes`) without deadlock or livelock across normal, spill, full-queue backpressure, early-stop, error, and cancel paths. | Query liveness; ADR 0073 |
| C7 | Live in-memory hash table and exchange-queue buffer usage strictly obey their bounds (`MemWithinBudget`, `BuildMemBounded`, `ParallelMemBounded`, `PoolBounded`): actual resident tuple+bucket+spill-buffer bytes trigger dynamic mid-build Hybrid Hash spill (including part-0 eviction on extreme skew), extreme single-key skew falls back to bounded chunked multi-pass, parallel workers share ONE read-only HT copy (`htCopies <= 1`, never `W` copies), stage 1's HT is freed before stage 2 Phase 2 loads, and exchange-queue in-flight buffers never exceed the fixed pool size `NB`. | User Round 1–3 memory/spill requirements (`Q1`/`Q7`); CBRD-28345; ADR 0073 |

## Refinement map (model -> code)

The four tables below were written at design time against the base commit; `## Trace validation` names, for every logged action, the function of engine commit `dcecfd40e1` that performs it.

### `HashJoinPipeline.tla`

| Model | Code (`d8ba77aa36` + planned hooks) | One step because |
|---|---|---|
| `StartExec` | `qexec_execute_mainblock_internal` (`query_executor.c:25923`), cached clone re-entry (`execNum`) | single query thread entering block |
| `Build1Ok`, `Build1Err`, `Build2Ok` | `HASHBUILD_PROC` `aptr` nodes run before `qexec_open_scan`, inserting ADR 0016 MinimalTuple bytes via `qexec_end_one_iteration` (`:1469`) with dynamic mid-build spill and empty-build short-circuit (`:26376`) | leader executes `aptr_list` before driving scan opens |
| `InstallRtf` | `hjoin_rtf_build` (`query_hash_join.c:4675`) extended to multi-column 64-bit word 2-bit Bloom RTF over `qdata_hash_scan_key(..., UINT_MAX)` attached to driving scan | leader-only before probe scan opens |
| `OpenScan0` | `qexec_execute_mainblock_internal` `fixed_scan` gate (`query_executor.c:26642-26733`) + `qexec_open_scan` | leader-only scan open |
| `ScanNextRow`, `ScanRowErr`, `ScanEnd` | `qexec_intprt_fnc` (`:18287`) + `func_vector[level] = qexec_execute_hash_probe` (`:26921`) | single thread driving `scan_ptr` chain |
| `CloseScan0` | `qexec_end_scan` / `qexec_close_scan` (`:26972`) + EOF-drain transition (cf. `qexec_next_root_row` `:16289`) | single thread closing driving scan before Phase 2 |
| `Phase2Step` | `qexec_execute_hash_probe` EOF-drain loop over spilled partitions `1..P-1` and skew multi-pass chunks (`p2Matched` bitmap) | single thread draining spilled partition |
| `Teardown` | `hjoin_rtf_release` (`query_hash_join.c:4994`), hash table & spill list cleanup in `qexec_clear_xasl` (`query_executor.c:2797`) | single thread cleanup on all exits |
| `UserCancel` | `xlogtb_set_interrupt` -> `tdes->interrupt` | atomic flag write |

### `ParallelHashBuild.tla`

| Model | Code (`d8ba77aa36` + planned hooks) | One step because |
|---|---|---|
| `StartBuild` | Leader launches `px_scan` Wave B1 on a parallel-eligible `HASHBUILD_PROC` `aptr` | leader-only barrier before Wave B1 |
| `WorkerWave1Row(w)` | `px_scan::task` worker claims build row, computes canonical key hash, sets bit in worker-local `wRtf[w]`, appends MinimalTuple into worker-local radix buffer `wLocalBuf[w][r]` or spills to `wSpillBuf[w]` (and evicts part 0 if extreme skew exceeds `MemBudget`) | worker-private buffers (0 locks, 0 atomics) |
| `WorkerWave1Finish(w)` | Worker exits Wave B1 loop on scan EOF or shared `interrupt` | worker-local exit |
| `WorkerBuildError(w)` | Worker sets `m_interrupt->set_code(ERROR_INTERRUPTED_FROM_WORKER_THREAD)` | atomic interrupt store |
| `LeaderBuildMerge` | Leader joins Wave B1 (`wait()`), checks interrupt, OR-merges `wRtf[*]`, links `wSpillBuf[*]` in O(W), allocates ONE exact-sized shared `HT[0]` bucket array, partitions radix slices disjointly across workers | leader-only barrier between Wave B1 and Wave B2 |
| `WorkerWave2Slice(w)` | Worker `w` indexes owned disjoint radix slice `s` from all `wLocalBuf[*][s]` into shared `HT[0]` disjoint bucket range | disjoint slice ownership (0 locks, 0 atomics, 0 false sharing) |
| `WorkerWave2Finish(w)` | Worker exits Wave B2 loop once its owned slices finish or `interrupt` is set | worker-local exit |
| `LeaderPublish` / `LeaderAbort` | Leader joins Wave B2 (`wait()`), frees `wLocalBuf[*]`, publishes immutable `HT[0]` + `buildSpill` + `mergedRtf` (or releases everything cleanly on error) | leader-only final barrier |

### `ParallelHashProbe.tla`

| Model | Code (`d8ba77aa36` + planned hooks) | One step because |
|---|---|---|
| `StartRun` | Leader finishes `HASHBUILD_PROC` `aptr`s (HT1[0], HT2[0] immutable) and starts `px_scan` workers (`px_scan_task.cpp:51`) | leader publishes read-only HT pointers before worker launch |
| `WorkerPhase1Claim(w)` | `px_scan::task::loop` (`px_scan_task.cpp:1204`) `get_next_vpid_with_fix` claiming driving page/row | atomic page/row claim |
| `WorkerPhase1Probe(w)` | `px_scan::task::row_body` -> `join_rows` -> `qexec_execute_scan_ptr` (`:1017-1051`) probing shared HT1[0] -> HT2[0], writing worker-private `wSpill1[w]`/`wSpill2[w]` or `result_handler` | per-worker read-only HT access + private spill list |
| `WorkerPhase1Finish(w)` | `px_scan::task::loop` `S_END` exit without freeing shared HT | worker-local exit |
| `WorkerError(w)` | `px_scan::task::loop` sets `m_interrupt->set_code(ERROR_INTERRUPTED_FROM_WORKER_THREAD)` (`:1043,1328`) | atomic interrupt store |
| `LeaderMerge1`, `LeaderMerge2` | Leader joins workers (`wait()`), merges `wSpill*[w]` (`O(W)` `QFILE_LIST_ID` link), frees previous HT, loads ONE shared `HT_k[1]`, launches `px_scan` (`SCAN_TYPE::LIST`) over `mergedSpill_k` | leader-only barrier between worker waves |
| `WorkerStage1P2Row(w)`, `WorkerStage2P2Row(w)` | `px_scan` `SCAN_TYPE::LIST` workers restoring upstream `val_list`s and probing shared `HT_k[1]` | per-worker read-only HT access |
| `LeaderTeardown` | Leader joins final wave and frees all HTs and spill lists on normal / `LIMIT` / `ERROR` exit | leader-only teardown |

### `ProbeExchangeQueue.tla`

| Model | Code (`d8ba77aa36` + planned hooks) | One step because |
|---|---|---|
| `StartRun` | `qexec_execute_mainblock_internal` entering serial `qexec_intprt_fnc` with `qexec_execute_hash_probe_exchange` installed at `dist_stage_idx` | single leader thread before first row |
| `LeaderSerialRow` | Leader tracks actual cumulative packed bytes `serial_bytes`; below `parallel_hash_join_page_threshold` delegates serially to `qexec_execute_hash_probe` | single leader thread before promotion |
| `LeaderPromoteSuccess`, `LeaderPromoteFail` | On first crossing `serial_bytes >= threshold`, leader calls `compute_parallel_degree(HASH_JOIN, ...)` + `worker_manager::try_reserve_workers()` once; allocates fixed pool `K = min(4*W, 64)` buffers into `free_q` and spawns `W` exchange workers (or stays serial on reservation failure) | single leader thread transition |
| `LeaderAcquireFreeBuf`, `LeaderBlockOnFullQ` | `free_q.pop()` on hardened `px_thread_safe_queue` (fast path lock-free CAS, slow path sleeps on `m_not_full` / `m_not_empty` under Dekker waiter protocol) | single bounded MPMC pop / sleep |
| `LeaderPackRow` | Leader packs ADR 0016 MinimalTuple (including upstream `val_list` values) into `cur_buf`; boundary overflow flushes `cur_buf` to `work_q` and holds row for next buffer; oversize row (`> 32 KiB`) flushes partial `cur_buf` and attaches single-row `oversize_data` onto 1 credit buffer token | single leader thread packing into owned buffer |
| `LeaderFinishEOF` | Leader flushes any non-empty `cur_buf` and calls `work_q.push_last()` waking all waiting workers | single leader EOF signal |
| `LeaderObserveAbort`, `LeaderErrorOrCancel` | Leader observes `interrupt` / `qAborted`, or raises leader error / `tdes->interrupt` cancel, setting `interrupt` + calling `work_q.abort()` and `free_q.abort()` (waking both waiting workers and a leader blocked on full queue) | atomic interrupt + dual-condvar `abort()` |
| `WorkerPopBuf(w)`, `WorkerBlockOnEmptyQ(w)` | Worker calls `work_q.pop()` on hardened `px_thread_safe_queue` (single-sequence CAS prevents duplicate consume; sleeps on `m_not_empty` when empty and neither EOF nor aborted) | atomic MPMC pop / sleep |
| `WorkerProcessBuf(w)` | Worker unpacks rows via shared Phase 2 restore helper (`hjoin_restore_upstream_tuple`), probes read-only `HT_k[0]`, emits (checking `atomic_instnum` for `LIMIT`) or appends to worker-private `w_probe_spill[p]`, frees `oversize_data`, and pushes empty buffer back to `free_q` (waking blocked leader) | worker-exclusive buffer ownership |
| `WorkerError(w)` | Worker records `ERROR_INTERRUPTED_FROM_WORKER_THREAD` on shared `m_interrupt`, calls `work_q.abort()` + `free_q.abort()`, and exits | atomic interrupt + dual-condvar `abort()` |
| `WorkerExit(w)` | Worker exits cleanly when `work_q.pop()` returns `false` (EOF drained or aborted) | worker-local exit |
| `LeaderJoinAndMerge`, `LeaderPhase2Drain`, `LeaderTeardown` | Leader joins all workers, merges worker results and `w_probe_spill[p]` into `extra_probe_spill[p]`, frees all `K` pool buffers and any unconsumed `oversize_data`, releases reserved workers, and runs Phase 2 drain if no interrupt/LIMIT occurred | leader-only barrier + teardown |

## Trace validation

Engine commit `dcecfd40e1` (branch `CBRD-28345`), optdebug build of a scratch worktree with an additive instrumentation diff (0 deleted lines; the script that applies it and both patches are kept with the run evidence). An event is one line `TLATRACE seq=<n> a=<Action> p=<L | worker> m=<exch | build | probe | pipe> ...`; `seq` is drawn under one process-wide lock, and an interrupt is raised and a radix slice is claimed under that same lock, so the file order is the order of the steps. `tools/tla/trace2tla` turns each run into an operator of `<Module>TraceData.tla`; `<Module>Trace.tla` advances the model only by the action each event names, with the logged outcome.

| Module | Instrumentation diff (sha256 of `git diff`) | Server library (sha256) | Recorded with |
|---|---|---|---|
| `ProbeExchangeQueue` | `72ca8031a7662368…` (643 inserted lines) | not kept (the install was rebuilt) | `parallelism=2`, `parallel_hash_join_page_threshold=2` |
| `ParallelHashBuild`, `ParallelHashProbe` | `8fd38c4dd5a1439e…` (676 inserted lines) | `libcubrid.so.11.5` `4bdfb8fbeebc35b2…` | `parallelism=2`, `parallel_scan_page_threshold=4`, `parallel_hash_join_page_threshold=2` |
| `HashJoinPipeline` | same as above | same as above | `parallelism=1` |

The second diff differs from the first in 46 inserted lines: the block events of the pipeline are logged only for the block that owns the hash probes, a build that fails logs `BuildErr` and `Teardown`, and a Wave B2 slice claim is taken together with its event. The events of the exchange queue are the same lines in both.

### Logged actions and where the engine performs them

| Module | Event (`a=`) | Function at `dcecfd40e1` |
|---|---|---|
| `ProbeExchangeQueue` | `StartRun` | `hjoin_px_exchange_maybe_setup` |
| | `LeaderSerialRow` | `qexec_execute_hash_probe_exchange` |
| | `LeaderPromoteSuccess`, `LeaderPromoteFail` | `hjoin_px_exchange_promote` |
| | `LeaderAcquireFreeBuf`, `LeaderPackRow` | `hjoin_px_exchange_enqueue_row` |
| | `LeaderFinishEOF`, `LeaderObserveAbort`, `LeaderErrorOrCancel`, `LeaderJoinAndMerge` | `hjoin_px_exchange_finish`; an interrupt the leader raises is logged where `interrupt::set_code` stores it |
| | `LeaderTeardown` | end of the block in `qexec_execute_mainblock_internal` |
| | `WorkerPopBuf`, `WorkerProcessBuf` | the exchange worker task's loop |
| | `WorkerError`; `WorkerProcessBuf` with `lim=1` | where the worker stores the interrupt (`interrupt::set_code`, the row-limit compare-and-swap of the result handler) |
| `ParallelHashBuild` | `StartBuild` | start of the parallel scan of the build input (`result_handler::read_initialize`) |
| | `WorkerWave1Finish` | `hjoin_px_build_worker_finish` |
| | `WorkerBuildError` | where the worker stores the interrupt |
| | `LeaderBuildMerge`, `LeaderWave2Slice`, `LeaderPublish` | `hjoin_px_build_leader_finalize` |
| | `WorkerWave2Slice`, `WorkerWave2Finish` | `hjoin_wave_b2_task::execute` |
| | `LeaderBuildMerge out=abort`, `LeaderAbort` | `result_handler::read_finalize` on the error path |
| `ParallelHashProbe` | `StartRun` | before the first scan function of the block that owns the probes, when its driving scan is a parallel scan |
| | `WorkerPhase1Finish`, `WorkerStage1P2Finish`, `WorkerStage2P2Finish` | `hjoin_probe_unbind_worker_chain` |
| | `WorkerError` | where the worker stores the interrupt |
| | `LeaderMerge1`, `LeaderMerge2` | `hjoin_p2_drain_stage` after `hjoin_p2_px_try_start`; the outcomes that start no stage are logged at the end of the block |
| | `LeaderTeardown` | end of the block in `qexec_execute_mainblock_internal` |
| `HashJoinPipeline` | `StartExec` | `hjoin_prepare_chain_before_aptrs` |
| | `BuildOk` (`ord=1`: `Build1Ok`, `ord=2`: `Build2Ok`) | `hjoin_build_end` |
| | `BuildErr` (`ord=1`: `Build1Err`, `ord=2`: `Build2Err`) | error exit of `qexec_execute_mainblock_internal` before the scan opens |
| | `InstallRtf` | after `hjoin_prepare_chain_after_aptrs` |
| | `OpenScan0`, `ScanRowErr`, `ScanEnd`, `CloseScan0`, `Teardown` | `qexec_execute_mainblock_internal`: before the first scan function, after it returns, after the scans are closed, after the probe states are cleared |

### Actions not logged (`Hidden`)

| Module | Action | Why it is left to the model |
|---|---|---|
| `ProbeExchangeQueue` | `LeaderBlockOnFullQ`, `WorkerBlockOnEmptyQ(w)`, `WorkerExit(w)` | a thread going to sleep on a queue or leaving its loop changes no shared state the events do not already show |
| | `LeaderPhase2Drain` | the drain of the spilled rows runs on the leader after the workers are joined |
| `ParallelHashBuild` | `WorkerWave1Row(w)` | one step per build row |
| `ParallelHashProbe` | `WorkerPhase1Claim(w)`, `WorkerPhase1Probe(w)`, `WorkerStage1P2Row(w)`, `WorkerStage2P2Row(w)` | one step per probe row |
| `HashJoinPipeline` | `ScanNextRow`, `Phase2Step` | one step per row |
| | `UserCancel` | the environment; also how an error raised inside the Phase 2 drain is read (`witness-trace-scan-err-spill`) |

### Accepted runs and refused corruptions

| cfg | Run | What it shows |
|---|---|---|
| `ProbeExchangeQueueTrace.witness-trace-serial-only` | the join stays under the threshold | serial rows, end of input, teardown |
| `ProbeExchangeQueueTrace.witness-trace-promote-ok` | 12 rows of mixed sizes after promotion | buffers filled, carried and oversize rows, two workers |
| `ProbeExchangeQueueTrace.witness-trace-worker-error` | a worker fails on a row | abort seen by the leader, every buffer returned |
| `ProbeExchangeQueueTrace.witness-trace-leader-error` | the leader fails while it packs | workers drop their buffers |
| `ProbeExchangeQueueTrace.witness-trace-serial-limit`, `…par-limit` | `LIMIT 1` before and after promotion | the limit is raised by the first row beyond the quota |
| `ProbeExchangeQueueTrace.reject-pop-before-send` | a worker takes a buffer the leader has not sent | refused |
| `ProbeExchangeQueueTrace.reject-join-with-buffer-held` | the leader joins while a worker holds a buffer | refused |
| `ParallelHashBuildTrace.witness-trace-par` | 20 000 rows, resident | Wave B2 on two workers and the leader (45 slices claimed by workers, 19 by the leader) |
| `ParallelHashBuildTrace.witness-trace-leader-only` | 2 000 rows | Wave B2 on the leader alone |
| `ParallelHashBuildTrace.witness-trace-spill` | 20 000 rows over a 256K budget | a spilled build still indexes its resident part in Wave B2 |
| `ParallelHashBuildTrace.witness-trace-error` | a worker fails in Wave B1 | abort without publishing |
| `ParallelHashBuildTrace.witness-trace-empty` | an empty build input | published without Wave B2 |
| `ParallelHashBuildTrace.reject-slice-claimed-twice` | the leader claims a slice a worker holds | refused |
| `ParallelHashBuildTrace.reject-publish-before-join` | the table is published before the last worker left Wave B2 | refused |
| `ParallelHashProbeTrace.witness-trace-resident` | two stages, nothing spilled | Phase 1 only |
| `ParallelHashProbeTrace.witness-trace-spill1`, `…spill2` | stage 1 spilled; both stages spilled | one or both Phase 2 stages on the workers |
| `ParallelHashProbeTrace.witness-trace-error`, `…error-stage2` | a worker fails in Phase 1; in the Phase 2 of stage 2 | teardown from either |
| `ParallelHashProbeTrace.witness-trace-limit`, `…limit-spill` | `ROWNUM <= 1`, resident and spilled | the Phase 2 of stage 1 still starts after a limit met in Phase 1 (see below) |
| `ParallelHashProbeTrace.reject-merge-before-join` | the leader merges while a worker still probes | refused |
| `ParallelHashProbeTrace.reject-stage2-before-stage1-join` | stage 2 is loaded while stage 1 still drains | refused |
| `HashJoinPipelineTrace.witness-trace-ok`, `…spill` | serial two-stage join, resident and with stage 1 spilled | full result |
| `HashJoinPipelineTrace.witness-trace-build1-err`, `…build2-err` | the build of stage 1, of stage 2 fails | teardown without opening the scan |
| `HashJoinPipelineTrace.witness-trace-scan-err`, `…scan-err-spill` | a probe row fails in the scan; in the Phase 2 drain | error teardown |
| `HashJoinPipelineTrace.witness-trace-limit`, `…limit-spill` | `ROWNUM <= 1` | early stop, no drain |
| `HashJoinPipelineTrace.witness-trace-empty1`, `…empty2` | the build of stage 1, of stage 2 is empty | both builds run, the scan opens and ends at once |
| `HashJoinPipelineTrace.witness-trace-twice` | the cached plan executed twice | second execution on the same clone |
| `HashJoinPipelineTrace.reject-scan-before-build2` | the scan opens with stage 2 not built | refused |
| `HashJoinPipelineTrace.reject-ok-after-stop` | an early stop reported as a full result | refused |

### What the recorded runs changed in the models

| Model | Before | After (what the engine does) |
|---|---|---|
| `ProbeExchangeQueue` | a buffer is sent as soon as a row fills it exactly | it is sent when the next row does not fit, or at once for an oversize row |
| `ProbeExchangeQueue` | the leader takes the lowest free buffer | it takes any free buffer |
| `ProbeExchangeQueue`, `ParallelHashProbe` | the row that fills `LIMIT 1` raises the limit | the first row beyond the quota raises it; a run whose quota is filled by its last row ends without the interrupt |
| `ParallelHashBuild` | every radix slice has a fixed owner among the workers | a slice goes to whoever claims it first, the leader included; a build under 4 096 resident rows indexes all 64 slices on the leader |
| `ParallelHashProbe` | a limit raised in Phase 1 sends the leader to teardown | the limit of Phase 1 lives in the driving scan and the leader does not read it: the Phase 2 of the next spilled stage starts with the quota already drawn, and its first row raises the limit again |
| `HashJoinPipeline` | an empty build of an INNER/SEMI stage 1 skips the build of stage 2 | every build runs, then the short-circuit is decided and the scan opens so that it ends at once |
| `HashJoinPipeline` | only the build of stage 1 can fail | `Build2Err` added |

The `ParallelHashProbe` row is a cost the model now states and the engine pays: with a row limit already met in Phase 1 of a parallel scan, a spilled stage still loads one spilled partition and starts its workers before the first row stops it (trace `probe-limit_spill`; the result is the limited row count in every recorded run).

### Not reached by a recorded run

| Module | Action or branch | Why |
|---|---|---|
| `ProbeExchangeQueue` | `LeaderPromoteFail` | with the workers capped the exchange is not set up at all, so the failed reservation was not produced |
| `ProbeExchangeQueue` | `LeaderErrorOrCancel` with a user cancel | no cancel was injected; the error kind was recorded |
| `ParallelHashBuild` | `WorkerBuildError` in Wave B2, `LeaderPublish` on an interrupt | Wave B2 evaluates no expression of the statement; no fault was injected there |
| `ParallelHashProbe` | a Phase 2 stage run by the leader alone (`LeaderMerge1 out=serial1` in the logs) | the model has the parallel Phase 2 only; those runs were recorded (row counts correct under `LIMIT`) but are not behaviors of this model |
| `ParallelHashProbe` | a Phase 2 stage whose rows feed the build of another hash join (engine `5fa02e7204`) | the wave protocol of the stage is the modeled one; what the model does not have is the sink: each worker writes its rows to partition files of its own, and after the last wave the leader alone adds them to the build (files of partitions kept on disk are handed over, other rows are stored one by one). No run of this head was recorded; it is covered by SQL results only (11 hash-vs-nested-loop pairs on optdebug, with the memory check, serially, and on release) |
| `HashJoinPipeline` | `UserCancel` as a cancel; skew multi-pass; `BudgetPolicy = "pipeline_cap"`; a spilled stage 2 | no cancel injected; the model's two-chunk reload and the eviction of stage 1 for stage 2 are not what the recorded builds did (`per_node`, one pass) |

Limits of what a trace shows: rows are not logged in three of the four models, so the row-level claims (result parity, spill conservation, runtime filter) rest on the model checks and on the SQL results of the gate, not on the traces. In `witness-trace-par-limit` the worker that wrote the quota-filling row logs the end of its buffer after another worker raised the limit, so the model attributes the output row to the raising worker's buffer.

## Properties

| Name | Module | Kind | Statement | Claim |
|---|---|---|---|---|
| `ResultValid` | `HashJoinPipeline` | invariant | `~wrongResult` | C1 |
| `BuildResultExact` | `ParallelHashBuild` | invariant | clean publish partitions non-null rows exactly into `ht0Rows` and `buildSpill` | C1 |
| `ParallelResultParity`, `ParallelLimitExact`, `NoDupOrCorrupt` | `ParallelHashProbe` | invariant | exact join result, exact `LIMIT 1`, zero duplicates/corrupted upstream values | C1 |
| `ExchangeResultExact`, `NoDupBufferConsume` | `ProbeExchangeQueue` | invariant | exact join result across serial/promoted/boundary-rollover/oversize/spill paths, exact `LIMIT 1`, zero duplicate buffer consumption or row emission | C1 |
| `ZeroIntermediateLists` | `HashJoinPipeline` | invariant | `buildListWrites = 0 /\ probeListWrites = 0 /\ outputListWrites = 0 /\ (~spill1 => spillListWrites = 0)` | C2 |
| `NoRtfFalseNegative`, `BuildRtfComplete` | `HashJoinPipeline`, `ParallelHashBuild` | invariant | `~badRtfDrop`, `published => ExpectedRtfKeys \subseteq mergedRtf` | C3 |
| `NoLatchViolation` | `HashJoinPipeline` | invariant | `~latchViolation` | C4 |
| `CleanTeardown`, `NoStaleState`, `CancelHonored` | `HashJoinPipeline` | invariant | zero leaks, clean `xcache` re-entry, cancel never swallowed | C5 |
| `NoBucketWriteRace`, `BuildBeforeProbePublish`, `BuildCleanTeardown` | `ParallelHashBuild` | invariant | disjoint Wave B2 writes, no premature publish, clean buffer teardown | C5 |
| `NoUseAfterFree`, `ParallelNoOrphan` | `ParallelHashProbe` | invariant | no worker reads freed HT, zero leaked HT/spill on exit | C5 |
| `CleanPoolTeardown`, `ErrorHonored` | `ProbeExchangeQueue` | invariant | zero leaked pool buffers / oversize payloads / worker spills on all exits; worker/leader error or abort never swallowed into clean completion | C5 |
| `AlwaysFinishes`, `BuildFinishes`, `ParallelFinishes`, `ExchangeFinishes` | all 4 | liveness | `<>(pc = "Done")`, `<>(phase = "Done")` | C6 |
| `MemWithinBudget`, `BuildMemBounded`, `ParallelMemBounded`, `PoolBounded` | all 4 | invariant | `~memExceeded`, `htCopies <= 1`, `HT1` freed before `Stage2P2`, pool buffer count bounded by `NB` and non-oversize bytes `<= BufCap` | C7 |
| `IndInv`, `BuildIndInv`, `ParallelIndInv`, `ExchangeIndInv` | all 4 | inductive invariant (Apalache) | implies all safety claims (unbounded `MaxExec >= 1` for `HashJoinPipeline`) | C1–C5, C7 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `Build1Err`, `ScanRowErr`, `WorkerBuildError(w)`, `WorkerError(w)`, `LeaderErrorOrCancel` |
| interrupt / query cancel | `UserCancel` (`HashJoinPipeline`), `WorkerBuildError(w)` (`ParallelHashBuild`), `WorkerError(w)` (`ParallelHashProbe`, `ProbeExchangeQueue`), `LeaderErrorOrCancel` (`ProbeExchangeQueue`) |
| lock timeout, deadlock victim | subsumed by `Build1Err` / `ScanRowErr` / `WorkerBuildError` / `WorkerError` / `LeaderErrorOrCancel` |
| conditional latch failure | not applicable |
| OOM | `Build1Err`, `ScanRowErr`, `WorkerBuildError`, `WorkerError`, `LeaderErrorOrCancel`, `LeaderPromoteFail` |
| crash / `kill -9` | temp spill lists are query-private temp files reclaimed on crash/restart |
| spurious wakeup | modeled in `px_thread_safe_queue` `*_slow` loop re-checking condition under `m_mutex` (`Woken` state in `ProbeExchangeQueue.tla` re-checks `HasFreeBuf` / `HasWorkBuf` / `pushCompleted` / `qAborted`); threadpool join waves have no condvar loop inside scan |
| concurrent DML | not applicable to join pipeline semantics (snapshot isolation at scan layer) |
| vacuum | not applicable (query-private temp lists and scan snapshot) |
| checkpoint, page flush, page replacement | temp list pages fixed per access; permanent page latch tracked by `permLatchHeld` |
| HA log apply | not applicable |
| nested statement (SP SQL, correlated subquery) | `waitsPerRow = TRUE` during `ScanNextRow` (ADR 0069 C4); excluded from parallel exchange queue by `px_scan` checker rules |
| fairness | WF on all progress actions in all four modules; no fairness on fault actions |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `HashJoinPipeline.mutant-stop-ignores-spill` | `Phase2Step` drains spill even after `LIMIT` set `stopped = TRUE` | violation `ResultValid` | C1 |
| `HashJoinPipeline.mutant-multipass-left-early-null` | skew multi-pass emits `LEFT`/`ANTI` NULL row after chunk 1 before checking chunk 2 | violation `ResultValid` | C1 |
| `ParallelHashProbe.mutant-drop-stage1-to-stage2-spill` | `Stage1P2` drops `p2 = 1` rows instead of spilling to `wSpill2[w]` | violation `ParallelResultParity` | C1 |
| `ParallelHashProbe.mutant-forget-upstream-val` | `wSpill2` omits upstream `V0` values on stage-2 spill | violation `NoDupOrCorrupt` | C1 |
| `ParallelHashProbe.mutant-skip-worker-error` | worker aborts silently without setting shared `interrupt = "ERROR"` | violation `ParallelResultParity` | C1, C5 |
| `HashJoinPipeline.mutant-current-materialized` | baseline CUBRID behavior (`Mode = "materialized"`) writes probe & output temp lists | violation `ZeroIntermediateLists` | C2 |
| `HashJoinPipeline.mutant-rtf-on-preserved` | installs RTF on preserved side (`LEFT` / `ANTI`) | violation `NoRtfFalseNegative` | C3 |
| `HashJoinPipeline.mutant-rtf-partial-build` | installs partial RTF despite build error | violation `NoRtfFalseNegative` | C3 |
| `ParallelHashBuild.mutant-drop-worker-rtf` | `LeaderBuildMerge` omits worker 2's `wRtf` from bitwise-OR merge | violation `BuildRtfComplete` | C3 |
| `HashJoinPipeline.mutant-latch-unchecked` | keeps `fixed_scan` permanent page latch when `waitsPerRow = TRUE` | violation `NoLatchViolation` | C4 |
| `HashJoinPipeline.mutant-no-disarm-xcache` | error/stop exit leaves `probeStateArmed` / `rtfArmed` set into Exec 2 | violation `NoStaleState` | C5 |
| `HashJoinPipeline.mutant-swallow-cancel` | clears cancel on teardown and reports `"ok"` | violation `CancelHonored` | C5 |
| `HashJoinPipeline.mutant-skip-teardown` | error exit leaks `permLatchHeld` or `tempFilesOpen` | violation `CleanTeardown` | C5 |
| `ParallelHashBuild.mutant-overlapping-radix-slice` | two workers write the same radix slice in Wave B2 | violation `NoBucketWriteRace` | C1, C5 |
| `ParallelHashBuild.mutant-publish-before-wave2` | publishes `HT[0]` before Wave B2 indexes rows into it | violation `BuildBeforeProbePublish` | C1, C5 |
| `ParallelHashBuild.mutant-build-error-leaks-buf` | error path skips freeing `wLocalBuf` and publishes partial RTF | violation `BuildCleanTeardown` | C3, C5 |
| `ParallelHashProbe.mutant-worker-frees-ht0` | fast worker frees `HT1[0]` on its own Phase 1 EOF while peer holds claimed row | violation `NoUseAfterFree` | C5 |
| `HashJoinPipeline.mutant-drop-phase2-done` | stalls at end of `Phase2Spill` | `liveness` (`AlwaysFinishes`) | C6 |
| `HashJoinPipeline.mutant-no-spill-on-mem-exceed` | ignores `MemBudget` during build and skew reload without spilling/chunking | violation `MemWithinBudget` | C7 |
| `ParallelHashBuild.mutant-build-mem-exceed` | ignores `MemBudget` in Wave B1 without spilling/evicting | violation `BuildMemBounded` | C7 |
| `ParallelHashProbe.mutant-per-worker-ht-copy` | each worker loads its own private copy of `HT_k[1]` (`htCopies = |Workers|`) | violation `ParallelMemBounded` | C7 |
| `ProbeExchangeQueue.mutant-lost-eof` | `LeaderFinishEOF` omits `push_last()` and worker wakeup | `liveness` (`ExchangeFinishes`) | C6 |
| `ProbeExchangeQueue.mutant-dup-buffer-consume` | second worker claims a buffer already owned by another worker | violation `NoDupBufferConsume` | C1, C5 |
| `ProbeExchangeQueue.mutant-full-queue-abort-no-wake` | worker `LIMIT`/`ERROR` aborts without waking leader blocked in `WaitFreeQ` on full queue | `liveness` (`ExchangeFinishes`) | C6 |
| `ProbeExchangeQueue.mutant-drop-spanning-row` | row overflowing buffer boundary or `BufCap` (oversize) is dropped instead of carried/sent | violation `ExchangeResultExact` | C1 |
| `ProbeExchangeQueue.mutant-worker-error-swallowed` | worker exits silently on error without setting shared `interrupt` / `qAborted` | violation `ExchangeResultExact` | C1, C5 |
| `ProbeExchangeQueue.mutant-leak-on-abort` | abort teardown skips freeing pool buffers / oversize payload | violation `CleanPoolTeardown` | C5 |

## Witnesses

| cfg | Reached state |
|---|---|
| `HashJoinPipeline.witness-hybrid-streamed` | hybrid spill streams partition 0 matches directly to consumer without writing partition 0 to spill |
| `HashJoinPipeline.witness-limit-stopped` | `LIMIT 1` stops mid-scan or mid-Phase2 and cleans up with zero leaks |
| `HashJoinPipeline.witness-error-cleanup` | error exit cleans permanent latch and temp spill files with zero leaks |
| `HashJoinPipeline.witness-second-exec` | second execution on the same cached clone runs cleanly to `"ok"` |
| `HashJoinPipeline.witness-skew-multipass` | extreme-skew spilled partition runs 2-chunk multi-pass within `MemBudget` to exact parity |
| `ParallelHashBuild.witness-parallel-build-spill-rtf` | 2-worker radix build spills part 1 while keeping part 0 in shared `HT[0]` and merging per-worker RTFs with >= 2 keys |
| `ParallelHashProbe.witness-two-stage-parallel-spill` | 2-worker parallel probe spills a row through BOTH Stage 1 Phase 2 and Stage 2 Phase 2 to exact parity |
| `ProbeExchangeQueue.witness-full-queue-wake` | leader blocks in `WaitFreeQ` on full pool and is cleanly woken (via buffer return or `abort()`) |
| `ProbeExchangeQueue.witness-oversize-sent` | oversize row (`sz > BufCap`) rides 1 pool credit buffer atomically to worker |
| `ProbeExchangeQueue.witness-boundary-rollover` | row overflowing partial buffer flushes current buffer and carries into next buffer via `pendingRow` |
| `ProbeExchangeQueue.witness-parallel-spill` | promoted worker routes spilled partition row into worker-private `wSpill[w]` for Phase 2 drain |
| `ProbeExchangeQueue.witness-reserve-failed` | worker reservation failure falls back cleanly to serial mode for remaining rows |

## Dead expressions (pass cfgs)

| Line | Why never evaluated |
|---|---|
| `HashJoinPipeline.tla:288`, `HashJoinPipeline.tla:289`, `HashJoinPipeline.tla:290`, `HashJoinPipeline.tla:291` | mutant-only: `Build1Err` `Mutant = "rtf_partial_build"` branch |
| `HashJoinPipeline.tla:534`, `HashJoinPipeline.tla:535` | defensive guard in `Phase2Step`: `CloseScan0` already routes `stopped = TRUE` directly to `Teardown` when `Mutant # "stop_ignores_spill"` |
| `HashJoinPipeline.tla:570` | mutant-only: `Phase2Step` `Mutant = "drop_phase2_done"` stall branch |
| `ParallelHashBuild.tla:254`, `ParallelHashBuild.tla:255`, `ParallelHashBuild.tla:256`, `ParallelHashBuild.tla:257` | mutant-only: `LeaderBuildMerge` `Mutant = "build_error_leaks_buf"` error-leak branch |
| `ParallelHashBuild.tla:278`, `ParallelHashBuild.tla:279`, `ParallelHashBuild.tla:280`, `ParallelHashBuild.tla:281`, `ParallelHashBuild.tla:282` | mutant-only: `LeaderBuildMerge` `Mutant = "publish_before_wave2"` premature-publish branch |
| `ParallelHashProbe.tla:183`, `ParallelHashProbe.tla:184` | mutant-only: `WorkerPhase1Finish` `Mutant = "worker_frees_ht0"` premature free branch |
| `ParallelHashProbe.tla:200`, `ParallelHashProbe.tla:201` | mutant-only: `WorkerError` `Mutant = "skip_worker_error"` silent-abort branch |
| `ParallelHashProbe.tla:254` | mutant-only: `WorkerStage1P2Row` `Mutant = "drop_stage1_to_stage2_spill"` drop branch |
| `ProbeExchangeQueue.tla:315`, `ProbeExchangeQueue.tla:324`, `ProbeExchangeQueue.tla:347` | mutant-only: `LeaderPackRow` `Mutant = "drop_spanning_row"` drop branches |
| `ProbeExchangeQueue.tla:379` | mutant-only: `LeaderFinishEOF` `Mutant = "lost_eof"` branch |
| `ProbeExchangeQueue.tla:449`, `ProbeExchangeQueue.tla:450`, `ProbeExchangeQueue.tla:451`, `ProbeExchangeQueue.tla:452` | mutant-only: `WorkerPopBuf` `Mutant = "dup_buffer_consume"` duplicate-claim branch |
| `ProbeExchangeQueue.tla:550`, `ProbeExchangeQueue.tla:551` | mutant-only: `WorkerError` `Mutant = "worker_error_swallowed"` silent-exit branch |
| `ProbeExchangeQueue.tla:589`, `ProbeExchangeQueue.tla:590` | mutant-only: `LeaderJoinAndMerge` `Mutant = "leak_on_abort"` resource-leak branch |
| `ProbeExchangeQueue.tla:625`, `ProbeExchangeQueue.tla:626` | defensive guard in `LeaderPhase2Drain`: `LeaderJoinAndMerge` only enters `"Phase2"` when `interrupt = "NONE" /\ leaderSpill # {}`, and `LeaderPhase2Drain` exits directly to `"Teardown"` on `hasLimit1` or emptying `leaderSpill` |

## Bounds and limits

- `HashJoinPipeline`: main `NR=2, NK=2, MaxExec=2, MemBudget=2`; scale `NR=3, NK=2, MaxExec=2, MemBudget=2`; Apalache `IndInv` checks unbounded `MaxExec >= 1`.
- `ParallelHashBuild`: main `Workers={1, 2}, NB=2, NK=2, MemBudget=1`; scale `Workers={1, 2, 3}, NB=3, NK=2, MemBudget=2`; Apalache `BuildIndInv` checks inductive preservation for `Workers={1, 2}, NB=2, NK=2, MemBudget=1`.
- `ParallelHashProbe`: main `Workers={1, 2}, NR=2`; scale `Workers={1, 2, 3}, NR=3`; Apalache `ParallelIndInv` checks inductive preservation for `Workers={1, 2}, NR=2`.
- `ProbeExchangeQueue`: main `Workers={1, 2}, NR=4, NB=2, BufCap=2, Threshold=1`; scale `Workers={1, 2, 3}, NR=4, NB=2, BufCap=2, Threshold=1`; Apalache `ExchangeIndInv` checks inductive preservation for `Workers={1, 2}, NR=4, NB=2, BufCap=2, Threshold=1`.

- Trace cfgs: `ProbeExchangeQueueTrace` `Workers={1, 2}, NB=8, BufCap=2, NR=12` (2 for the serial-only run), `Threshold` 2, 3 or 0 by run; `ParallelHashBuildTrace` `Workers={1, 2}, NK=64, NB=2, MemBudget=1`; `ParallelHashProbeTrace` `Workers={1, 2}, NR=3`; `HashJoinPipelineTrace` `NR=2, NK=2, MemBudget=2, per_node`, `MaxExec=1` (2 for the run executed twice).

## Counterexamples

| cfg | Classification |
|---|---|
| `HashJoinPipeline.apalache-indinv` (Round 1 draft) | unreachable pre-state (`pc = "ScanLoop"`, `hasLimit1 = TRUE`, `emitted = {1}`, `stopped = FALSE`): strengthened `IndInv` (`cubrid-tla` P6) |
| `HashJoinPipeline.apalache-indinv` (Round 2 draft) | unreachable pre-state (`joinType = "SEMI"`, `p2Chunk = 2`, `p2Matched = {1}`, `emitted = {}`): strengthened `InvResultSync` with `joinType \in {"INNER", "SEMI", "LEFT"} => p2Matched \subseteq emitted` (`cubrid-tla` P6) |
| `ProbeExchangeQueue.apalache-indinv` (draft 1) | unreachable pre-state (`phase = "Teardown"`, `interrupt = "NONE"`, `leaderSpill = {1}`): strengthened `InvPhaseMode` with `(phase = "Teardown" /\ interrupt = "NONE") => leaderSpill = {}` |
| `ProbeExchangeQueue.apalache-indinv` (draft 2) | unreachable pre-state (`mode = "Parallel"`, `interrupt = "NONE"`, `wState[w] = "Done"` while `~pushCompleted`): strengthened `InvPhaseMode` with `wState[w] = "Done" => (pushCompleted /\ ~HasWorkBuf)` and `(phase \in {"Running","Draining"} /\ interrupt = "NONE") => bufOwner[b] # "Freed"` |

No counterexample from a correct-variant cfg remains.
| `HashJoinPipeline.apalache-indinv` (2026-12-01, short-circuit moved after the builds) | unreachable pre-state (`pc = "Phase2Spill"`, `b2Keys = {}`, `spillRows = {1}`): a short-circuited scan reads no row, so `InvPhaseBounds` now states `pc = "Phase2Spill" => ~ShortCircuit` and that a short-circuited scan has spilled and emitted nothing |
| `ParallelHashProbe.apalache-indinv` (2026-12-01, limit raised by the first row beyond the quota) | real step the old invariant excluded (`phase = "Phase1"`, `interrupt = "LIMIT"`, `nextScan0 = 2` of `NR = 2` → `"Merge2"`): a limit ends the scan early, so "the scan is exhausted" is claimed only while no row was dropped (`NoRowDropped`) |

## Result

2026-12-01 (trace validation on engine commit `dcecfd40e1`; models re-grounded from the recorded runs):
- `tools/tla/tla-check docs/tla/CBRD-28345`: `RESULT: OK`, 92/92 cfgs as expected (run dir `.git_ignored_dir/scratch/tla/CBRD-28345-20261201-034832-1071529`): 4 main, 4 scale, 4 liveness, 4 Apalache inductive invariants, 27 mutants (each violates its claim), 12 witnesses, 29 recorded runs accepted, 8 corrupted runs refused.
- Apalache: `HashJoinPipeline.apalache-indinv`, `ParallelHashBuild.apalache-indinv`, `ParallelHashProbe.apalache-indinv`, `ProbeExchangeQueue.apalache-indinv` pass. TLAPS: not requested.
- The branch was rebased onto develop `752406c1e6` for PR CUBRID/cubrid#8863 (head `5e57498bd7`); the commits named here keep their pre-rebase ids. Two more commits after `b043765de7` (the batched join in Phase 2 with the base hash join cost restored, and the code style formatter) are not covered by a recorded run either.
- Later engine commit `b043765de7` (the batched join stays on across a hash probe stage: the stage's entry arms and drains the batch of the scan after it, the probe keys are read again after held rows were joined, Phase 2 frees the batches of the chain) is not covered: no run was recorded on it, and none of the four models has the batched join. Its evidence is SQL result parity (27 cases x 6 builds/modes) and CTP sql 17,933 + medium 975.
- Engine: commit `dcecfd40e1` (branch `CBRD-28345`, base `d8ba77aa36`), optdebug build of the instrumented scratch worktree; instrumentation diffs and library fingerprint in `## Trace validation`.

| cfg | Result | States (distinct) | Depth |
|---|---|---|---|
| `HashJoinPipeline` | pass | 257 529 (174 668) | 32 |
| `HashJoinPipeline.liveness` | pass | 257 529 (174 668) | 32 |
| `HashJoinPipeline.mutant-current-materialized` | violation ZeroIntermediateLists | 3 176 (2 177) | 9 |
| `HashJoinPipeline.mutant-drop-phase2-done` | liveness | 12 118 (7 906) | 15 |
| `HashJoinPipeline.mutant-latch-unchecked` | violation NoLatchViolation | 8 180 (5 709) | 10 |
| `HashJoinPipeline.mutant-multipass-left-early-null` | violation ResultValid | 21 235 (14 790) | 15 |
| `HashJoinPipeline.mutant-no-disarm-xcache` | violation NoStaleState | 1 512 (994) | 8 |
| `HashJoinPipeline.mutant-no-spill-on-mem-exceed` | violation MemWithinBudget | 1 106 (635) | 9 |
| `HashJoinPipeline.mutant-rtf-on-preserved` | violation NoRtfFalseNegative | 3 279 (2 252) | 9 |
| `HashJoinPipeline.mutant-rtf-partial-build` | violation NoRtfFalseNegative | 1 741 (1 191) | 8 |
| `HashJoinPipeline.mutant-skip-teardown` | violation CleanTeardown | 3 011 (2 090) | 9 |
| `HashJoinPipeline.mutant-stop-ignores-spill` | violation ResultValid | 19 979 (14 295) | 14 |
| `HashJoinPipeline.mutant-swallow-cancel` | violation CancelHonored | 1 367 (816) | 9 |
| `HashJoinPipeline.scale-1` | pass | 618 985 (428 302) | 36 |
| `HashJoinPipeline.witness-error-cleanup` | violation NotErrorCleanup | 2 309 (1 527) | 9 |
| `HashJoinPipeline.witness-hybrid-streamed` | violation NotHybridStreamed | 4 252 (2 894) | 9 |
| `HashJoinPipeline.witness-limit-stopped` | violation NotLimitStopped | 6 899 (4 627) | 9 |
| `HashJoinPipeline.witness-second-exec` | violation NotSecondExecOk | 17 789 (11 951) | 13 |
| `HashJoinPipeline.witness-skew-multipass` | violation NotSkewMultiPass | 18 913 (13 495) | 14 |
| `HashJoinPipelineTrace.reject-ok-after-stop` | pass | 1 313 (1 153) | 10 |
| `HashJoinPipelineTrace.reject-scan-before-build2` | pass | 609 (449) | 4 |
| `HashJoinPipelineTrace.witness-trace-build1-err` | violation TraceNotDone | 903 (557) | 4 |
| `HashJoinPipelineTrace.witness-trace-build2-err` | violation TraceNotDone | 742 (500) | 5 |
| `HashJoinPipelineTrace.witness-trace-empty1` | violation TraceNotDone | 553 (390) | 9 |
| `HashJoinPipelineTrace.witness-trace-empty2` | violation TraceNotDone | 897 (706) | 9 |
| `HashJoinPipelineTrace.witness-trace-limit-spill` | violation TraceNotDone | 1 257 (1 056) | 10 |
| `HashJoinPipelineTrace.witness-trace-limit` | violation TraceNotDone | 1 303 (1 087) | 10 |
| `HashJoinPipelineTrace.witness-trace-ok` | violation TraceNotDone | 2 147 (1 851) | 11 |
| `HashJoinPipelineTrace.witness-trace-scan-err-spill` | violation TraceNotDone | 2 952 (2 668) | 12 |
| `HashJoinPipelineTrace.witness-trace-scan-err` | violation TraceNotDone | 1 431 (1 229) | 10 |
| `HashJoinPipelineTrace.witness-trace-spill` | violation TraceNotDone | 2 264 (2 023) | 11 |
| `HashJoinPipelineTrace.witness-trace-twice` | violation TraceNotDone | 6 145 (5 251) | 21 |
| `ParallelHashBuild` | pass | 3 335 (1 815) | 13 |
| `ParallelHashBuild.liveness` | pass | 3 335 (1 815) | 13 |
| `ParallelHashBuild.mutant-build-error-leaks-buf` | violation BuildCleanTeardown | 120 (106) | 5 |
| `ParallelHashBuild.mutant-build-mem-exceed` | violation BuildMemBounded | 107 (88) | 6 |
| `ParallelHashBuild.mutant-drop-worker-rtf` | violation BuildRtfComplete | 847 (587) | 9 |
| `ParallelHashBuild.mutant-overlapping-radix-slice` | violation NoBucketWriteRace | 629 (417) | 9 |
| `ParallelHashBuild.mutant-publish-before-wave2` | violation BuildBeforeProbePublish | 418 (290) | 7 |
| `ParallelHashBuild.scale-1` | pass | 167 623 (63 773) | 16 |
| `ParallelHashBuild.witness-parallel-build-spill-rtf` | violation NotParallelSpillRtf | 1 883 (1 277) | 11 |
| `ParallelHashBuildTrace.reject-publish-before-join` | pass | 79 624 (79 430) | 72 |
| `ParallelHashBuildTrace.reject-slice-claimed-twice` | pass | 63 496 (63 302) | 9 |
| `ParallelHashBuildTrace.witness-trace-empty` | violation TraceNotDone | 6 000 (5 932) | 7 |
| `ParallelHashBuildTrace.witness-trace-error` | violation TraceNotDone | 4 896 (4 830) | 6 |
| `ParallelHashBuildTrace.witness-trace-leader-only` | violation TraceNotDone | 78 936 (78 740) | 72 |
| `ParallelHashBuildTrace.witness-trace-par` | violation TraceNotDone | 79 435 (79 239) | 74 |
| `ParallelHashBuildTrace.witness-trace-spill` | violation TraceNotDone | 336 623 (332 330) | 74 |
| `ParallelHashProbe` | pass | 7 242 (4 020) | 19 |
| `ParallelHashProbe.liveness` | pass | 7 242 (4 020) | 19 |
| `ParallelHashProbe.mutant-drop-stage1-to-stage2-spill` | violation ParallelResultParity | 6 372 (3 584) | 15 |
| `ParallelHashProbe.mutant-forget-upstream-val` | violation NoDupOrCorrupt | 313 (286) | 5 |
| `ParallelHashProbe.mutant-per-worker-ht-copy` | violation ParallelMemBounded | 2 983 (2 104) | 9 |
| `ParallelHashProbe.mutant-skip-worker-error` | violation ParallelResultParity | 1 859 (1 026) | 7 |
| `ParallelHashProbe.mutant-worker-frees-ht0` | violation NoUseAfterFree | 1 050 (866) | 7 |
| `ParallelHashProbe.scale-1` | pass | 511 088 (188 371) | 26 |
| `ParallelHashProbe.witness-two-stage-parallel-spill` | violation NotTwoStageParallelSpill | 7 172 (3 998) | 18 |
| `ParallelHashProbeTrace.reject-merge-before-join` | pass | 4 560 (3 135) | 9 |
| `ParallelHashProbeTrace.reject-stage2-before-stage1-join` | pass | 6 176 (4 152) | 15 |
| `ParallelHashProbeTrace.witness-trace-error-stage2` | violation TraceNotDone | 6 811 (4 565) | 18 |
| `ParallelHashProbeTrace.witness-trace-error` | violation TraceNotDone | 644 (599) | 6 |
| `ParallelHashProbeTrace.witness-trace-limit-spill` | violation TraceNotDone | 6 446 (4 360) | 16 |
| `ParallelHashProbeTrace.witness-trace-limit` | violation TraceNotDone | 4 290 (3 062) | 11 |
| `ParallelHashProbeTrace.witness-trace-resident` | violation TraceNotDone | 4 932 (3 507) | 13 |
| `ParallelHashProbeTrace.witness-trace-spill1` | violation TraceNotDone | 6 246 (4 229) | 16 |
| `ParallelHashProbeTrace.witness-trace-spill2` | violation TraceNotDone | 6 915 (4 554) | 19 |
| `ProbeExchangeQueue` | pass | 2 872 781 (790 001) | 20 |
| `ProbeExchangeQueue.liveness` | pass | 2 872 781 (790 001) | 20 |
| `ProbeExchangeQueue.mutant-drop-spanning-row` | violation ExchangeResultExact | 87 930 (29 793) | 13 |
| `ProbeExchangeQueue.mutant-dup-buffer-consume` | violation NoDupBufferConsume | 1 331 (1 023) | 8 |
| `ProbeExchangeQueue.mutant-full-queue-abort-no-wake` | liveness | 2 855 833 (790 677) | 20 |
| `ProbeExchangeQueue.mutant-leak-on-abort` | violation CleanPoolTeardown | 9 110 (5 997) | 9 |
| `ProbeExchangeQueue.mutant-lost-eof` | liveness | 2 845 410 (779 299) | 20 |
| `ProbeExchangeQueue.mutant-worker-error-swallowed` | violation ExchangeResultExact | 1 898 837 (648 160) | 16 |
| `ProbeExchangeQueue.scale-1` | pass | 18 677 899 (3 858 235) | 21 |
| `ProbeExchangeQueue.witness-boundary-rollover` | violation NotBoundaryRollover | 241 (207) | 7 |
| `ProbeExchangeQueue.witness-full-queue-wake` | violation NotFullQueueWake | 16 954 (10 587) | 10 |
| `ProbeExchangeQueue.witness-oversize-sent` | violation NotOversizeSent | 116 (109) | 6 |
| `ProbeExchangeQueue.witness-parallel-spill` | violation NotParallelSpill | 1 880 (1 375) | 8 |
| `ProbeExchangeQueue.witness-reserve-failed` | violation NotReserveFailed | 68 (65) | 6 |
| `ProbeExchangeQueueTrace.reject-join-with-buffer-held` | pass | 59 804 (44 456) | 33 |
| `ProbeExchangeQueueTrace.reject-pop-before-send` | pass | 252 (136) | 10 |
| `ProbeExchangeQueueTrace.witness-trace-leader-error` | violation TraceNotDone | 9 568 (4 412) | 26 |
| `ProbeExchangeQueueTrace.witness-trace-par-limit` | violation TraceNotDone | 579 (310) | 21 |
| `ProbeExchangeQueueTrace.witness-trace-promote-ok` | violation TraceNotDone | 289 586 (192 169) | 49 |
| `ProbeExchangeQueueTrace.witness-trace-serial-limit` | violation TraceNotDone | 7 (7) | 6 |
| `ProbeExchangeQueueTrace.witness-trace-serial-only` | violation TraceNotDone | 21 (17) | 7 |
| `ProbeExchangeQueueTrace.witness-trace-worker-error` | violation TraceNotDone | 88 480 (57 004) | 36 |
| `HashJoinPipeline.apalache-indinv` | pass (Apalache 10s) | — | 1 |
| `ParallelHashBuild.apalache-indinv` | pass (Apalache 15s) | — | 1 |
| `ParallelHashProbe.apalache-indinv` | pass (Apalache 11s) | — | 1 |
| `ProbeExchangeQueue.apalache-indinv` | pass (Apalache 25s) | — | 1 |

```
efbe30aa20fb13ee7b0388b3217c0a05018fb62723ed655d1a0a24245731e1ae  HashJoinPipeline.tla
663eb07fe5292194c76df1a3cfeafa03ea560d4c22452113b3e0fca1cbfa5056  HashJoinPipelineTrace.tla
2baf06f37be433215f65977e214d1d39a2ad5022986c955b0f1cef8acbf65376  HashJoinPipelineTraceData.tla
0953d1ff7c821ca539eda4ca72ed084523c0d2abaf99a7bd56924251b22dc1d2  ParallelHashBuild.tla
a6d02ce31aa4bcd12723f421ad1454c1b1eca98aa07e3b541761bd5dbafd1032  ParallelHashBuildTrace.tla
cd73b40365ab64fc757dbe03f2b8970eccce4964c75e01e235779c5cb7ffce12  ParallelHashBuildTraceData.tla
b116bf3319eee207cbaef0c7decedb60b736f7503fb49ef002ea56c148855ee8  ParallelHashProbe.tla
9d0cffecaf79d1a1d3605366127ca4fe1c7a9a808fd6fa13898e6ac98c1d79d2  ParallelHashProbeTrace.tla
ea5a497f587de483cf682b73b6e0a24455c95b2c79c34b032617d265a3ed2e50  ParallelHashProbeTraceData.tla
a0dbb4bbd2a23db02978368488fe3f26afff11195baeb8fbe1a4489e3e3ffe58  ProbeExchangeQueue.tla
454728e28484d73aad02c01d6c201aba67dd985720b15d57f50e68ffd63c96e4  ProbeExchangeQueueTrace.tla
ac34a3c5fb9832a47f91f94a62906a94af994f4d7ea86bf970672519b4b46fc8  ProbeExchangeQueueTraceData.tla
c125b833db849703bad4a87e5bc559c44349d966bfcf8a9439802e30d0bc967b  HashJoinPipeline.apalache-indinv.cfg
466b79eff1480a9da9a91a4438838ad4482d55e47d510b9c6665e4c974b6829f  ParallelHashBuild.apalache-indinv.cfg
3ec5d95ac8f8ea05e44879d73b9370358693d737c07204cd8da97ef7c78c5027  ParallelHashProbe.apalache-indinv.cfg
75eda9614f803ff2b82eab16dd167b2228680961d4fc697ae411e3e41ca76490  ProbeExchangeQueue.apalache-indinv.cfg
```
