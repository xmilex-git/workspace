# PR #8863 Review — `NestedHashBuildPhase2` (Parallel Phase 2 Feeding Nested `HASHBUILD_PROC`)

Review-phase TLA+ model and trace validation closing the unmodeled/untraced HEAD `5fa02e7204` gap documented in `docs/tla/CBRD-28345/MAP.md:208`: parallel Phase 2 (`hjoin_p2_px_*`) feeding a nested `HASHBUILD_PROC` sink (`set_hashbuild_append`, `hjoin_px_build_worker_create/insert/finish`, `hjoin_px_build_leader_append`, `hjoin_build_shrink_resident`, `hjoin_build_end`, `hjoin_p2_px_finish/destroy`).

Grounded against PR #8863 HEAD `5fa02e7204a29b7ec47898a691629aefa4b9df12` (`src/query/query_hash_join.c`, `src/query/parallel/px_scan/px_scan_result_handler.cpp`, `src/query/query_executor.c`).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | On clean completion (`outcome = "ok"`), the nested `HASHBUILD_PROC` stores the exact union `p1Rows \cup P2Pool` with zero lost or duplicated rows and exact partition placement (`ht0` holds `Part(r) < resParts`; `buildSpill[p] \cup extraBuildSpill[p]` hold `Part(r) = p >= resParts`). | CBRD-28345 C1; HEAD `5fa02e7204` |
| C2 | Whenever `bs->rtf` is active on completion (`bsRtfOn = TRUE`), every row in `p1Rows \cup P2Pool` is recorded in `bsRtfKeys` (zero false negatives across OR-merge, worker RTF OOM abort, mid-append `hjoin_build_shrink_resident`, and fast spill-list handover). | CBRD-28345 C3; `query_hash_join.c:3180-3240` |
| C3 | Workers never race with leader mutation of `bs`: leader append and teardown start only after every worker reaches `"Finished"` (`wm->wait_workers()`). | CBRD-28345 C5; `query_hash_join.c:5838` |
| C4 | On every exit path (normal, worker error, leader append error), no worker spill list or worker RTF leaks (`NestedCleanTeardown`), and no error is swallowed into `"ok"` (`NestedErrorHonored`). | CBRD-28345 C5; `query_hash_join.c:2586-2661,5888-5909` |
| C5 | Resident `ht0` stays within `MemBudget` (`NestedMemBounded`, triggering `hjoin_build_shrink_resident` mid-append when needed), and every run terminates (`NestedFinishes`). | CBRD-28345 C6/C7; `query_hash_join.c:1567-1688` |

## Refinement map (model -> code)

| Model | Code (`5fa02e7204`) | One step because |
|---|---|---|
| `StartP2` | `hjoin_p2_px_try_start` (`query_hash_join.c:5704-5708`, `set_hashbuild_append`) + `hjoin_px_build_worker_create(append=true)` (`:2348-2398`) | leader snapshots post-Phase-1 `bs` before spawning workers |
| `WorkerInsert(w)` | `hjoin_p2_worker_task::run_one_wave` -> `hjoin_px_build_worker_insert(append=true)` (`:2401-2583`) | writes exclusively to worker-private `w_build_spill[p]` and `w_rtf` |
| `WorkerError(w)` | `hjoin_p2_worker_task` / `result_handler::write` error setting shared `interrupt` (`:5196,5223`, `px_scan_result_handler.cpp:1110`) | atomic interrupt store |
| `WorkerFinish(w)` | `hjoin_px_build_worker_finish` (`:2586-2617`) from `result_handler::write_finalize` | closes (or on error destroys) worker's own spill lists |
| `LeaderJoinAndMergeRtf` | `hjoin_p2_px_finish` (`wm->wait_workers()`, `:5838`) -> `hjoin_px_build_leader_append` RTF merge/abort block (`:3180-3219`) | leader-only barrier after all workers join |
| `LeaderAppendStep` | `hjoin_px_build_leader_append` loop body (`:3221-3269`): fast handover (`:3233`) vs `hjoin_build_append_list` / `hjoin_build_store_tuple` / `hjoin_build_shrink_resident` | leader-only per `(p, w)` list processing |
| `LeaderAppendError` | `hjoin_px_build_leader_append` OOM / list-file error (`:3247-3252,3263`) | leader-only error branch to abort cleanup |
| `LeaderAppendDone` | end of `hjoin_px_build_leader_append` + `hjoin_px_build_workers_destroy` (`px_scan_result_handler.cpp:865`) | leader-only post-loop worker cleanup |
| `LeaderBuildEnd` | `hjoin_build_end` (`:2102-2201`) | leader-only finalization and unspilled RTF build |
| `LeaderAbortCleanup` | `hjoin_p2_px_destroy` (`:5521-5556`) -> `read_finalize` -> `hjoin_px_build_workers_destroy` + `hjoin_build_clear` | leader-only error teardown |

## Trace validation

Engine commit `5fa02e7204a29b7ec47898a691629aefa4b9df12` (PR #8863 HEAD), optdebug build of a read-only scratch clone with a strictly additive instrumentation diff (`0` deleted lines, `102` inserted lines in `src/query/query_hash_join.c`, patch sha256 `ebe87ee0cd33c415...`, `libcubrid.so.11.5` sha256 `d3e7db1e827cc7bd...`), recorded in CS mode with `parallelism=2`, `parallel_hash_join_page_threshold=2`, `parallel_scan_page_threshold=2`, `max_hash_list_scan_size=64K`.

### Accepted runs and refused corruptions

| cfg | Run | What it shows |
|---|---|---|
| `NestedHashBuildPhase2Trace.witness-trace-spill-fast` | `trace_spill_fast.sql` (outer `HASHBUILD #1` already spilled in Phase 1) | `StartP2(spilled=1)` -> 2 workers -> RTF OR-merge -> fast handover + row append + shrink -> `LeaderBuildEnd(spilled=1, rtf=1)` |
| `NestedHashBuildPhase2Trace.witness-trace-mid-shrink` | `trace_mid_shrink.sql` (outer `HASHBUILD #1` starts resident, overflows 64K mid-append) | `StartP2(spilled=0)` -> 2 workers -> RTF OR-merge -> mid-append shrink + fast handover -> `LeaderBuildEnd(spilled=1, rtf=1)` |
| `NestedHashBuildPhase2Trace.witness-trace-resident-ok` | `trace_resident_ok.sql` (inner spills, outer stays resident) | `StartP2(spilled=0)` -> 2 workers -> RTF OR-merge -> row append only (`fast=0, shrunk=0`) -> `LeaderBuildEnd(spilled=0, rtf=1)` |
| `NestedHashBuildPhase2Trace.witness-trace-worker-error` | `trace_worker_error.sql` (division by zero in Phase 2 worker) | `StartP2` -> `WorkerError(w2)` -> `WorkerFinish(err=1)` x2 -> `LeaderJoinAndMergeRtf(out=abort)` -> `LeaderAbortCleanup` |
| `NestedHashBuildPhase2Trace.reject-append-before-join` | corrupted trace: `LeaderJoinAndMergeRtf` fires before `WorkerFinish(w1)` | refused |
| `NestedHashBuildPhase2Trace.reject-end-after-abort` | corrupted trace: `LeaderBuildEnd` fires after `WorkerError` + abort | refused |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| Worker execution error / user cancel | `WorkerError(w)` |
| Worker RTF OOM (non-fatal) | `wRtfAlloc[w] = FALSE` in `StartP2` |
| Leader append OOM / list-file error | `LeaderAppendError` |
| Fairness | `WF_vars(Progress)` on progress actions; no fairness on fault actions |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `NestedHashBuildPhase2.mutant-skip-evict-to-spill` | `hjoin_build_shrink_resident` drops evicted rows instead of writing `buildSpill` | violation `NestedBuildExact` | C1 |
| `NestedHashBuildPhase2.mutant-drop-worker-rtf` | `LeaderJoinAndMergeRtf` omits `w2`'s `wRtfKeys` from OR-merge | violation `NestedRtfComplete` | C2 |
| `NestedHashBuildPhase2.mutant-fast-handover-unfiltered` | `LeaderAppendStep` fast-hands-over `p >= resParts` even when `bsRtfOn /\ ~inFilter` (mid-append newly allocated RTF) | violation `NestedRtfComplete` | C2 |
| `NestedHashBuildPhase2.mutant-append-before-join` | `LeaderJoinAndMergeRtf` starts without waiting for all workers to reach `"Finished"` | violation `NestedNoRace` | C3 |
| `NestedHashBuildPhase2.mutant-leak-worker-spill` | append/abort skips releasing `wSpillOpen` | violation `NestedCleanTeardown` | C4 |
| `NestedHashBuildPhase2.mutant-swallow-error` | `WorkerError` drops worker spill and exits without setting `interrupt = "ERROR"` | violation `NestedBuildExact` | C1, C4 |
| `NestedHashBuildPhase2.mutant-no-shrink-budget` | `LeaderAppendStep` skips `hjoin_build_shrink_resident` when `ht0` exceeds `MemBudget` | violation `NestedMemBounded` | C5 |
| `NestedHashBuildPhase2.mutant-stall-append` | `LeaderAppendDone` stutters instead of advancing to `"Appended"` | `liveness` (`NestedFinishes`) | C5 |

## Witnesses

| cfg | Reached state |
|---|---|
| `NestedHashBuildPhase2.witness-fast-handover` | Clean run exercising both fast handover (`didFast`) and row append (`didRows`) with `bsRtfOn = TRUE` |
| `NestedHashBuildPhase2.witness-mid-append-shrink` | Clean run starting resident with `~bsRtfOn`, allocating live RTF during mid-append shrink (`didShrink`, `~inFilter`), and completing with `NestedRtfComplete` |
| `NestedHashBuildPhase2.witness-worker-rtf-oom-abort` | Active worker hits non-fatal RTF OOM -> leader sets `pxRtfAborted = TRUE` and finishes without RTF |
| `NestedHashBuildPhase2.witness-empty-p1-resident` | Empty Phase 1 (`p1Rows = {}`) stays resident after Phase 2 append and builds RTF in `hjoin_build_end` |
| `NestedHashBuildPhase2.witness-error-cleanup` | Error path cleans all worker spills and finishes with `outcome = "error"` |

## Dead expressions (pass cfgs)

| Line | Why never evaluated |
|---|---|
| `NestedHashBuildPhase2.tla:242`, `NestedHashBuildPhase2.tla:243`, `NestedHashBuildPhase2.tla:244`, `NestedHashBuildPhase2.tla:245` | mutant-only: `WorkerError` `Mutant = "swallow_error"` branch |
| `NestedHashBuildPhase2.tla:385` | mutant-only: `LeaderAppendDone` `Mutant = "stall_append"` stutter branch |
