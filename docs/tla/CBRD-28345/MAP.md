# CBRD-28345 — Streaming Hash Join (`HashJoinPipeline` + `ParallelHashBuild` + `ParallelHashProbe` + `ProbeExchangeQueue`)

Design-phase abstract models for CBRD-28345:
1. **`HashJoinPipeline.tla`**: `HASHBUILD_PROC` (`aptr`) + `scan_ptr` `next()`-state-machine HashProbe (`Scan0 -> HJ1 -> HJ2 -> Consumer`), dynamic Hybrid Hash Join spill (with part-0 eviction on extreme skew), strict per-node memory budget (`C7`) with extreme-skew 2-chunk multi-pass (`p2Matched` bitmap), multi-column blocked Bloom runtime filter over canonicalized common-domain key hashes (`C3`), ADR 0069 permanent page latch safety (`C4`), early stop, cancel/error cleanup, and cached-plan (`xcache`) clone reuse.
2. **`ParallelHashBuild.tla`**: Radix-partitioned 2-Wave lock-free shared-HT parallel build for `HASHBUILD_PROC` (`Q10`): Wave B1 worker-private radix buffers + worker-private Blocked Bloom RTFs + dynamic Hybrid Hash spill / part-0 eviction (0 locks, 0 atomics); leader barrier merging RTFs via bitwise OR, linking spill lists in O(W), and allocating ONE exact-sized shared bucket array; Wave B2 disjoint radix-slice indexing into shared `HT[0]` (0 locks, 0 atomics, 0 false sharing); atomic publish as read-only for probe workers.
3. **`ParallelHashProbe.tla`**: `px_scan` parallel workers executing a 2-stage `scan_ptr` HashProbe chain over shared read-only hash tables with worker-private spill buffers and synchronized stage-by-stage Phase 2 drain (`Q5 = a + b-2`).
4. **`ProbeExchangeQueue.tla`**: Adaptive serial-to-parallel probe exchange queue (`A nl B nl C hj D hj E` where driving scan `A` is serial below `parallel_scan_page_threshold`, while the serial prefix emits real bytes exceeding `parallel_hash_join_page_threshold` at `dist_stage_idx`) over a hardened bounded MPMC buffer-pool queue (`free_q <-> work_q` in `px_thread_safe_queue`): actual-byte promotion gate, bounded buffer-pool backpressure, boundary rollover and single-row oversize transport over ADR 0016 MinimalTuple format, `push_last()` EOF signaling, `abort()` full-queue wakeup, and spill/Phase 2 integration (ADR 0073).

Grounded against CUBRID develop `d8ba77aa36` (`src/query/query_hash_join.c`, `src/query/query_executor.c`, `src/optimizer/plan_generation.c`, `src/optimizer/query_planner.c`, `src/query/scan_manager.c`, `src/query/expr_batch.c`, `src/query/qfile_tuple_layout.h`, `src/query/domain_rules.c`, `src/base/memory_hash.c`, `src/base/language_support.c`, `src/object/object_primitive.c`, `src/query/parallel/px_thread_safe_queue.hpp`, `src/query/parallel/px_thread_safe_queue.cpp`, `src/query/parallel/px_scan/px_scan_task.cpp`, `src/query/parallel/px_scan/px_scan_checker.cpp`, `src/query/xasl.h`).

Literature basis: Hybrid Hash Join (Shapiro, ACM TODS 1986; Zeller & Gray, VLDB 1990), Exchange operator (Graefe, *"Encapsulation of Parallelism in the Volcano Query Processing System"*, Proc. ACM SIGMOD 1990, pp. 102–111), Volcano/iterator pipelines (Graefe, ACM CSUR 1993), "Morsel-Driven Parallelism: A NUMA-Aware Query Evaluation Framework for the Many-Core Age" (Leis et al., SIGMOD 2014), PostgreSQL 20devel `nodeHashjoin.c` / `nodeHash.c` (per-node `work_mem`, U-curve batching, extreme-skew handling, shared read-only hash tables across parallel workers). The 64-bit word 2-bit runtime filter layout (`word_idx = (h >> 6) & word_mask`, `mask = (1ULL << ((h >> 26) & 63)) | (1ULL << (h & 63))`) is specified directly by this design (single 64-bit word access, 2 probe bits per key).

trace-exempt: design-phase verification before implementation (grill-with-tla); trace validation replaces this line after the engine commit.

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
| `HashJoinPipeline.tla:291`, `HashJoinPipeline.tla:292`, `HashJoinPipeline.tla:293`, `HashJoinPipeline.tla:294` | mutant-only: `Build1Err` `Mutant = "rtf_partial_build"` branch |
| `HashJoinPipeline.tla:525`, `HashJoinPipeline.tla:526` | defensive guard in `Phase2Step`: `CloseScan0` already routes `stopped = TRUE` directly to `Teardown` when `Mutant # "stop_ignores_spill"` |
| `HashJoinPipeline.tla:561` | mutant-only: `Phase2Step` `Mutant = "drop_phase2_done"` stall branch |
| `ParallelHashBuild.tla:249`, `ParallelHashBuild.tla:250`, `ParallelHashBuild.tla:251`, `ParallelHashBuild.tla:252` | mutant-only: `LeaderBuildMerge` `Mutant = "build_error_leaks_buf"` error-leak branch |
| `ParallelHashBuild.tla:273`, `ParallelHashBuild.tla:274`, `ParallelHashBuild.tla:275`, `ParallelHashBuild.tla:276`, `ParallelHashBuild.tla:277` | mutant-only: `LeaderBuildMerge` `Mutant = "publish_before_wave2"` premature-publish branch |
| `ParallelHashProbe.tla:180`, `ParallelHashProbe.tla:181` | mutant-only: `WorkerPhase1Finish` `Mutant = "worker_frees_ht0"` premature free branch |
| `ParallelHashProbe.tla:197`, `ParallelHashProbe.tla:198` | mutant-only: `WorkerError` `Mutant = "skip_worker_error"` silent-abort branch |
| `ParallelHashProbe.tla:248` | mutant-only: `WorkerStage1P2Row` `Mutant = "drop_stage1_to_stage2_spill"` drop branch |
| `ProbeExchangeQueue.tla:300` | bound-specific (`BufCap = 2`): any row carried in `pendingRow` overflowed a non-empty buffer (`curB >= 1`), so `pendingSize \in {2, 3}` always satisfies `isOver \/ sz = BufCap`; the `ELSE` branch applies for `BufCap >= 3` |
| `ProbeExchangeQueue.tla:315`, `ProbeExchangeQueue.tla:324`, `ProbeExchangeQueue.tla:325`, `ProbeExchangeQueue.tla:352` | mutant-only: `LeaderPackRow` `Mutant = "drop_spanning_row"` drop branches |
| `ProbeExchangeQueue.tla:384` | mutant-only: `LeaderFinishEOF` `Mutant = "lost_eof"` branch |
| `ProbeExchangeQueue.tla:454`, `ProbeExchangeQueue.tla:455`, `ProbeExchangeQueue.tla:456`, `ProbeExchangeQueue.tla:457` | mutant-only: `WorkerPopBuf` `Mutant = "dup_buffer_consume"` duplicate-claim branch |
| `ProbeExchangeQueue.tla:552`, `ProbeExchangeQueue.tla:553` | mutant-only: `WorkerError` `Mutant = "worker_error_swallowed"` silent-exit branch |
| `ProbeExchangeQueue.tla:591`, `ProbeExchangeQueue.tla:592` | mutant-only: `LeaderJoinAndMerge` `Mutant = "leak_on_abort"` resource-leak branch |
| `ProbeExchangeQueue.tla:627`, `ProbeExchangeQueue.tla:628` | defensive guard in `LeaderPhase2Drain`: `LeaderJoinAndMerge` only enters `"Phase2"` when `interrupt = "NONE" /\ leaderSpill # {}`, and `LeaderPhase2Drain` exits directly to `"Teardown"` on `hasLimit1` or emptying `leaderSpill` |

## Bounds and limits

- `HashJoinPipeline`: main `NR=2, NK=2, MaxExec=2, MemBudget=2`; scale `NR=3, NK=2, MaxExec=2, MemBudget=2`; Apalache `IndInv` checks unbounded `MaxExec >= 1`.
- `ParallelHashBuild`: main `Workers={1, 2}, NB=2, NK=2, MemBudget=1`; scale `Workers={1, 2, 3}, NB=3, NK=2, MemBudget=2`; Apalache `BuildIndInv` checks inductive preservation for `Workers={1, 2}, NB=2, NK=2, MemBudget=1`.
- `ParallelHashProbe`: main `Workers={1, 2}, NR=2`; scale `Workers={1, 2, 3}, NR=3`; Apalache `ParallelIndInv` checks inductive preservation for `Workers={1, 2}, NR=2`.
- `ProbeExchangeQueue`: main `Workers={1, 2}, NR=4, NB=2, BufCap=2, Threshold=1`; scale `Workers={1, 2, 3}, NR=4, NB=2, BufCap=2, Threshold=1`; Apalache `ExchangeIndInv` checks inductive preservation for `Workers={1, 2}, NR=4, NB=2, BufCap=2, Threshold=1`.

## Counterexamples

| cfg | Classification |
|---|---|
| `HashJoinPipeline.apalache-indinv` (Round 1 draft) | unreachable pre-state (`pc = "ScanLoop"`, `hasLimit1 = TRUE`, `emitted = {1}`, `stopped = FALSE`): strengthened `IndInv` (`cubrid-tla` P6) |
| `HashJoinPipeline.apalache-indinv` (Round 2 draft) | unreachable pre-state (`joinType = "SEMI"`, `p2Chunk = 2`, `p2Matched = {1}`, `emitted = {}`): strengthened `InvResultSync` with `joinType \in {"INNER", "SEMI", "LEFT"} => p2Matched \subseteq emitted` (`cubrid-tla` P6) |
| `ProbeExchangeQueue.apalache-indinv` (draft 1) | unreachable pre-state (`phase = "Teardown"`, `interrupt = "NONE"`, `leaderSpill = {1}`): strengthened `InvPhaseMode` with `(phase = "Teardown" /\ interrupt = "NONE") => leaderSpill = {}` |
| `ProbeExchangeQueue.apalache-indinv` (draft 2) | unreachable pre-state (`mode = "Parallel"`, `interrupt = "NONE"`, `wState[w] = "Done"` while `~pushCompleted`): strengthened `InvPhaseMode` with `wState[w] = "Done" => (pushCompleted /\ ~HasWorkBuf)` and `(phase \in {"Running","Draining"} /\ interrupt = "NONE") => bufOwner[b] # "Freed"` |

No counterexample from a correct-variant cfg remains.

## Result

2026-11-30 (Round 3/4 + ProbeExchangeQueue):
- `tools/tla/tla-check docs/tla/CBRD-28345` (modules 1–3, 40/40 cfgs): `RESULT: OK` (run dir `.git_ignored_dir/scratch/tla/CBRD-28345-20261130-143842-1781445`).
- `tools/tla/tla-check --only 'ProbeExchangeQueue*' docs/tla/CBRD-28345` (module 4, 15/15 cfgs, 0 failed): run dir `.git_ignored_dir/scratch/tla/CBRD-28345-20261130-171539-2182091` (total **55/55 cfgs**: 4 modules × main/scale-1/liveness/Apalache IndInv + 27 mutants + 12 witnesses; TLC 1.8.0, Apalache 0.62.4, TLAPS 요청 없음).

| cfg | Result | States (distinct) | Depth |
|---|---|---|---|
| `HashJoinPipeline` (main: `scan_ptr`, `per_node`, `MemBudget=2`) | pass | 230 073 (157 100) | 32 |
| `HashJoinPipeline.scale-1` (`NR=3, NK=2, MaxExec=2`) | pass | 591 529 (410 734) | 36 |
| `HashJoinPipeline.liveness` (`AlwaysFinishes`) | pass | 230 073 (157 100) | 32 |
| `HashJoinPipeline.apalache-indinv` (`IndInv`, `MaxExec >= 1`) | pass (Apalache 12s) | — | 1 |
| `HashJoinPipeline.mutant-current-materialized` | violation `ZeroIntermediateLists` | 1 898 (1 220) | 7 |
| `HashJoinPipeline.mutant-stop-ignores-spill` | violation `ResultValid` | 17 492 (12 660) | 14 |
| `HashJoinPipeline.mutant-multipass-left-early-null` | violation `ResultValid` | 18 631 (13 132) | 15 |
| `HashJoinPipeline.mutant-no-spill-on-mem-exceed` | violation `MemWithinBudget` | 959 (537) | 5 |
| `HashJoinPipeline.mutant-rtf-on-preserved` | violation `NoRtfFalseNegative` | 2 137 (1 403) | 7 |
| `HashJoinPipeline.mutant-rtf-partial-build` | violation `NoRtfFalseNegative` | 1 674 (1 168) | 7 |
| `HashJoinPipeline.mutant-latch-unchecked` | violation `NoLatchViolation` | 7 202 (5 143) | 11 |
| `HashJoinPipeline.mutant-no-disarm-xcache` | violation `NoStaleState` | 2 239 (1 482) | 7 |
| `HashJoinPipeline.mutant-swallow-cancel` | violation `CancelHonored` | 1 307 (813) | 5 |
| `HashJoinPipeline.mutant-skip-teardown` | violation `CleanTeardown` | 2 644 (1 796) | 8 |
| `HashJoinPipeline.mutant-drop-phase2-done` | `liveness` | 7 958 (5 595) | 10 |
| `HashJoinPipeline.witness-hybrid-streamed` | violation `NotHybridStreamed` (reached) | 3 030 (2 136) | 8 |
| `HashJoinPipeline.witness-limit-stopped` | violation `NotLimitStopped` (reached) | 5 747 (3 982) | 10 |
| `HashJoinPipeline.witness-error-cleanup` | violation `NotErrorCleanup` (reached) | 2 050 (1 361) | 6 |
| `HashJoinPipeline.witness-second-exec` | violation `NotSecondExecOk` (reached) | 5 417 (4 155) | 7 |
| `HashJoinPipeline.witness-skew-multipass` | violation `NotSkewMultiPass` (reached) | 16 546 (12 007) | 13 |
| `ParallelHashBuild` (main: `Workers={1,2}, NB=2, NK=2, MemBudget=1`) | pass | 1 153 (657) | 12 |
| `ParallelHashBuild.scale-1` (`Workers={1,2,3}, NB=3, NK=2, MemBudget=2`) | pass | 41 497 (15 857) | 15 |
| `ParallelHashBuild.liveness` (`BuildFinishes`) | pass | 1 153 (657) | 12 |
| `ParallelHashBuild.apalache-indinv` (`BuildIndInv`) | pass (Apalache 18s) | — | 1 |
| `ParallelHashBuild.mutant-drop-worker-rtf` | violation `BuildRtfComplete` | 865 (566) | 10 |
| `ParallelHashBuild.mutant-overlapping-radix-slice` | violation `NoBucketWriteRace` | 629 (409) | 9 |
| `ParallelHashBuild.mutant-publish-before-wave2` | violation `BuildBeforeProbePublish` | 389 (279) | 7 |
| `ParallelHashBuild.mutant-build-mem-exceed` | violation `BuildMemBounded` | 96 (84) | 5 |
| `ParallelHashBuild.mutant-build-error-leaks-buf` | violation `BuildCleanTeardown` | 93 (78) | 6 |
| `ParallelHashBuild.witness-parallel-build-spill-rtf` | violation `NotParallelSpillRtf` (reached) | 1 151 (657) | 12 |
| `ParallelHashProbe` (main: `Workers={1,2}, NR=2`) | pass | 6 714 (3 746) | 19 |
| `ParallelHashProbe.scale-1` (`Workers={1,2,3}, NR=3`) | pass | 485 133 (178 892) | 26 |
| `ParallelHashProbe.liveness` (`ParallelFinishes`) | pass | 6 714 (3 746) | 19 |
| `ParallelHashProbe.apalache-indinv` (`ParallelIndInv`) | pass (Apalache 14s) | — | 1 |
| `ParallelHashProbe.mutant-worker-frees-ht0` | violation `NoUseAfterFree` | 1 570 (1 280) | 7 |
| `ParallelHashProbe.mutant-drop-stage1-to-stage2-spill` | violation `ParallelResultParity` | 6 058 (3 405) | 15 |
| `ParallelHashProbe.mutant-per-worker-ht-copy` | violation `ParallelMemBounded` | 3 444 (2 260) | 10 |
| `ParallelHashProbe.mutant-forget-upstream-val` | violation `NoDupOrCorrupt` | 334 (294) | 7 |
| `ParallelHashProbe.mutant-skip-worker-error` | violation `ParallelResultParity` | 1 359 (806) | 8 |
| `ParallelHashProbe.witness-two-stage-parallel-spill` | violation `NotTwoStageParallelSpill` (reached) | 6 668 (3 732) | 18 |
| `ProbeExchangeQueue` (main: `Workers={1,2}, NR=4, NB=2, BufCap=2, Threshold=1`) | pass | 1 325 881 (373 781) | 20 |
| `ProbeExchangeQueue.scale-1` (`Workers={1,2,3}, NR=4, NB=2, BufCap=2, Threshold=1`) | pass | 9 594 104 (2 016 646) | 21 |
| `ProbeExchangeQueue.liveness` (`ExchangeFinishes`) | pass | 1 325 881 (373 781) | 20 |
| `ProbeExchangeQueue.apalache-indinv` (`ExchangeIndInv`) | pass (Apalache 32s) | — | 1 |
| `ProbeExchangeQueue.mutant-lost-eof` | `liveness` (`ExchangeFinishes`) | 1 294 768 (359 141) | 20 |
| `ProbeExchangeQueue.mutant-dup-buffer-consume` | violation `NoDupBufferConsume` | 741 (543) | 8 |
| `ProbeExchangeQueue.mutant-full-queue-abort-no-wake` | `liveness` (`ExchangeFinishes`) | 1 322 050 (374 249) | 20 |
| `ProbeExchangeQueue.mutant-drop-spanning-row` | violation `ExchangeResultExact` | 110 323 (46 787) | 13 |
| `ProbeExchangeQueue.mutant-worker-error-swallowed` | violation `ExchangeResultExact` | 632 668 (232 077) | 16 |
| `ProbeExchangeQueue.mutant-leak-on-abort` | violation `CleanPoolTeardown` | 3 009 (2 043) | 9 |
| `ProbeExchangeQueue.witness-boundary-rollover` | violation `NotBoundaryRollover` (reached) | 263 (217) | 7 |
| `ProbeExchangeQueue.witness-full-queue-wake` | violation `NotFullQueueWake` (reached) | 7 246 (4 464) | 10 |
| `ProbeExchangeQueue.witness-oversize-sent` | violation `NotOversizeSent` (reached) | 186 (155) | 7 |
| `ProbeExchangeQueue.witness-parallel-spill` | violation `NotParallelSpill` (reached) | 1 168 (822) | 8 |
| `ProbeExchangeQueue.witness-reserve-failed` | violation `NotReserveFailed` (reached) | 65 (56) | 6 |

```
a9563cecd42a43b7eb910f53393f87d30e2709cb49cc6676f7a105afcadcf56d  HashJoinPipeline.tla
b85df038af569540a135ea218405f9a4c255e04f3aab7cad7875044e1a64bdcc  ParallelHashBuild.tla
f002a3f8f39229f86d77cb8e61d0f9bd761359b4331c1cabbb463617f506c72e  ParallelHashProbe.tla
836672fb6dd700b235f24399632c23b3027e5f70e5dbc92ec2709168e6cd2dfe  ProbeExchangeQueue.tla
c125b833db849703bad4a87e5bc559c44349d966bfcf8a9439802e30d0bc967b  HashJoinPipeline.apalache-indinv.cfg
466b79eff1480a9da9a91a4438838ad4482d55e47d510b9c6665e4c974b6829f  ParallelHashBuild.apalache-indinv.cfg
3ec5d95ac8f8ea05e44879d73b9370358693d737c07204cd8da97ef7c78c5027  ParallelHashProbe.apalache-indinv.cfg
75eda9614f803ff2b82eab16dd167b2228680961d4fc697ae411e3e41ca76490  ProbeExchangeQueue.apalache-indinv.cfg
```

Engine: develop `d8ba77aa36`, read only (design-phase model, `trace-exempt`).
