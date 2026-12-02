# MAP: ScanLatchRelease (PR #8782 / CBRD-28426)

Target commit: `6b77862c9d336dfcb352c53f2b57392e5cefb696` (base `435b0b70059a3fb650fc18f148db4930a345ba04`; Round 1 baseline was `dd810a0e9a6a5edc8a4d2885ebdf3abb38c1a90e`).

## Claims

| ID | Invariant / Property | Source | Plain Meaning |
| --- | --- | --- | --- |
| C1 | `NoLatchAtEval` | `src/query/fetch.c:818`, `src/query/expr_compile.c:1623`, `src/query/scan_manager.c:8485`, `src/transaction/locator_sr.c:16590` | No heap or B-tree page latch is held when evaluating a waiting operator (`ESTIMATED_*`, `INDEX_CARDINALITY`, serials) or stored function. (Commit `8b3b00e3d0` intentionally removed `SLEEP` from waiting operators.) |
| C2 | `NoLatchAtNested` | `src/query/fetch.c:1784`, `src/query/xasl.h:649`, `src/parser/xasl_generation.c:19068` | No heap or B-tree page latch is held when executing a regu-linked subquery (`EXECUTE_REGU_VARIABLE_XASL`). |
| C3 | `SubqAtMostOnce` | `src/query/query_executor.c:25026-25061`, `src/query/parallel/px_scan/px_scan_task.cpp:133-193` | An uncorrelated scalar subquery runs at most once per outer query block (precomputed on leader and injected into workers). |
| C4 | `NoReverseWait` | `CBRD-28426/design.md`, `src/storage/page_buffer.c:16009` | No waiting or nested scan evaluation under a held page collides with a concurrent writer waiting for a WRITE latch (`LATCH TIMEDOUT` / dead-latch). |
| C5 | `LatchConsistent` | `src/storage/page_buffer.c`, `src/query/parallel/px_scan/index/px_scan_index_leaf_slot_walker.cpp:114-189` | Concurrent writer WRITE latch and reader READ latches are mutually exclusive; terminal actors hold no page latch. |

## Code Mapping

| Model Element | Code Location (`6b77862c9d`) |
| --- | --- |
| `LeaderDecideSeq` | `src/query/query_executor.c:25178-25204` (`qexec_execute_mainblock_internal`, `qexec_block_waits_per_row`) |
| `LeaderSeqEval` | `src/query/scan_manager.c:6204` (`scan_next_heap_scan` -> `eval_data_filter`) + `src/query/fetch.c:818` / `src/query/expr_compile.c:1623` |
| `LeaderBmSetCache` | `src/query/scan_manager.c:8384` + `8485-8490` (`scan_next_index_lookup_heap` unfixes `page_watcher` before `eval_data_filter` when `!scan_id->fixed && !isidp->bitmap_keep_page`; parallel mirror `px_scan_index_leaf_slot_walker.cpp:532`) |
| `LeaderBmEvalFilter` | `src/query/scan_manager.c:8493` (`scan_next_index_lookup_heap` -> `eval_data_filter`) + `src/query/fetch.c:818` / `src/query/expr_compile.c:1623` |
| `LeaderBmUnfixAfter` | `src/query/scan_manager.c:8387-8391` (`pgbuf_ordered_unfix` cleanup) |
| `LeaderReevalCopy` | `src/transaction/locator_sr.c:16590-16595` (`locator_mvcc_reeval_scan_filters`: `local_scan_cache.cache_last_fix_page = false`) |
| `LeaderReevalEval` | `src/transaction/locator_sr.c:16616-16650` (`eval_data_filter` on copied record) |
| `LeaderPxPrecomp` | `src/query/query_executor.c:25026-25061` (`qexec_precompute_subquery` / `qexec_precompute_output_subqueries`); `src/parser/xasl_generation.c:10043` (`px_idx_where`) and `:19068-19069` (`px_idx_outlist`, sets `precomp_owner_regu` + `REGU_VARIABLE_OUTPUT_SUBQUERY`) |
| `WorkerInject` | `src/query/parallel/px_scan/px_scan_task.cpp:136-193` (`task::initialize` injects precomp value for `precomp_owner_regu != nullptr`) |
| `WorkerLatchLeaf` | `src/query/parallel/px_scan/index/px_scan_index_leaf_slot_walker.cpp:144-189` (`leaf_slot_walker::set_page`) |
| `WorkerEvalUnderLeaf` | `src/query/parallel/px_scan/index/px_scan_index_leaf_slot_walker.cpp` + `src/query/fetch.c:1784` (`EXECUTE_REGU_VARIABLE_XASL`) |
| `WorkerUnfixLeaf` | `src/query/parallel/px_scan/index/px_scan_index_leaf_slot_walker.cpp:114-128` (`leaf_slot_walker::release_leaf`) |

## Code Holes Resolved (`dd810a0e9a` -> `6b77862c9d`)

Both Round 1 P9 exact-code failures on `dd810a0e9a` are now fixed in `6b77862c9d` and retained as regression mutants:
1. `ScanLatchRelease.mutant-bitmap-bug.cfg` (`CodeBitmapBug = TRUE`, `expect: violation NoLatchAtEval`): fixed in `cfd7d777e0` (`scan_manager.c:8485`, `px_scan_index_leaf_slot_walker.cpp:532`, `px_scan_slot_iterator_index.cpp:207`).
2. `ScanLatchRelease.mutant-outlist-bug.cfg` (`CodeOutlistBug = TRUE`, `expect: violation NoLatchAtNested`): fixed in `6b77862c9d` (`xasl_generation.c:19068-19069`, `query_executor.c:24314-24354, 25026-25061`, `regu_var.hpp:238`).
3. `ScanLatchRelease.code-healthy.cfg` now checks exact HEAD `6b77862c9d` across all 5 modes (`CodeBitmapBug = FALSE`, `CodeOutlistBug = FALSE`) with zero dead expressions.

## Mutants

| Mutant cfg | Claim(s) Killed | Mutation |
| --- | --- | --- |
| `ScanLatchRelease.mutant-bitmap-bug.cfg` | C1, C4 | Round 1 bug (pre-`cfd7d777e0`): bitmap heap scan keeps heap latch through `eval_data_filter` (`CodeBitmapBug = TRUE`). |
| `ScanLatchRelease.mutant-outlist-bug.cfg` | C2, C3, C4 | Round 1 bug (pre-`6b77862c9d`): `pt_to_outlist` omits `precomp_owner_regu` so parallel index workers run subquery under leaf latch (`CodeOutlistBug = TRUE`). |
| `ScanLatchRelease.mutant-keep-fixed.cfg` | C1 | Pre-PR `435b0b700`: `serial_seq` keeps heap page fixed despite waiting op (`Mutant = "keep_fixed"`). |
| `ScanLatchRelease.mutant-reeval-keep.cfg` | C1 | Pre-`dd810a0e9a`: `locator_mvcc_reeval_scan_filters` leaves `cache_last_fix_page = true` (`Mutant = "reeval_keep"`). |
| `ScanLatchRelease.mutant-skip-precomp.cfg` | C2 | Pre-PR `435b0b700`: leader skips precomp on `px_idx_where`, workers run subquery under leaf latch (`Mutant = "skip_precomp"`). |
| `ScanLatchRelease.mutant-rerun-subq.cfg` | C3 | Worker re-executes precomputed subquery instead of reading injected value (`Mutant = "rerun_subq"`). |
| `ScanLatchRelease.mutant-deadlatch-wait.cfg` | C4 | Concurrent writer collides with waiting op under held heap latch (`Mutant = "keep_fixed"`). |
| `ScanLatchRelease.mutant-writer-race.cfg` | C5 | Writer enters `writing` while a worker holds a B-tree leaf READ latch (`Mutant = "writer_race"`). |

## Dead Expressions Explained

- None. All exact-code, base, live, and scale configurations (`ScanLatchRelease.cfg`, `ScanLatchRelease.code-healthy.cfg`, `ScanLatchRelease.live.cfg`, `ScanLatchRelease.scale-3-workers.cfg`) exercise all 5 modes with zero dead expressions.

## Verification Record

- **Target commit**: `6b77862c9d336dfcb352c53f2b57392e5cefb696` (merge-base `435b0b70059a3fb650fc18f148db4930a345ba04`).
- **Round 1 instrumented optdebug binary (`dd810a0e9a`)**: `libcubrid.so.11.5` sha256 `d170836f585c7526f7b4341fdeb1f39000f4def47138805e752ba269421d08a0` (addition-only `TLATRACE` hooks, P78).
- **Round 2 optdebug binary (`6b77862c9d`)**: `libcubrid.so.11.5` sha256 `c2954ef98f05cc8154fc58f82961bd3fed1a9c0059ebed1ab1e71e79b13c514b` (live-verified Round 1 fixes + real 4-worker parallel index/bitmap/groupby_skip/ALL/SOME/batched NL join/MVCC reeval/CONNECT BY).
- **Trace validation (7/7 PASS)**:
  - Accepted real `dd810a0e9a` traces: `TraceHealthySeq`, `TraceHealthyPx`, `TraceBugBitmap` (under `CodeBitmapBug=TRUE`), `TraceBugOutlist` (under `CodeOutlistBug=TRUE`).
  - Rejected traces: `TraceRejectCorrupt`, `TraceBugBitmap` rejected against fixed `6b77862c9d` model (`CodeBitmapBug=FALSE`), `TraceBugOutlist` rejected against fixed `6b77862c9d` model (`CodeOutlistBug=FALSE`).
- **Inductive check**: `ScanLatchReleaseInd.apalache-indinv` (`--cinit=CInit --length=1`, `IndInv` contains all safety claims C1-C5) PASS (5s, Apalache).
- **TLAPS**: not requested (P48).
- **Summary**: 22/22 cfgs PASS, `RESULT: OK`.
