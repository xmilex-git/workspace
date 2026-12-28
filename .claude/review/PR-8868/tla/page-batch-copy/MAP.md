# PR #8868 review (CBRD-28429) -- the page batch over a cached scan's page copy

Review model of PR #8868 head `c18bdd3fd77e19e04b4c27b4129d46c8b28bec45` (merge-base develop `1b7415b8ff`).
Two modules: `PageBatchCopy` (the copy, the latch, vacuum, a concurrent writer, a nested statement, two
executions) and `BatchFilterDecision` (the filter plan decided once at build and kept across opens, against
the row path that stops at LIMIT / ROWNUM / EXISTS, and the precomputed subquery constant).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | While a chunk of a cached scan is evaluated (its filter or consumer may start another statement), the scan holds no page latch. | JIRA CBRD-28429 Acceptance Criteria 2 ("스캔이 힙이나 B-tree 페이지를 쥔 채 다른 문장을 시작하지 않음"); PR body Implementation `heap_page_collect_visible ()` |
| C2 | A chunk's rows are read from bytes that stay as they were collected until the chunk is done (the copy is overwritten only when the scan copies its next page). | design.md [1], [4] "복사본의 수명"; PR asserts in `qexec_batch_scan_chain`, `px_scan_task` |
| C3 | Each execution returns exactly the rows its snapshot sees, each once (batch chunks, the row path's takeover, relocated records). | JIRA Specification Changes ("질의 결과는 바뀌지 않습니다"); PR body Remarks "결과 동일성" |
| C4 | Each open's answer and error equal the row path's, also when the row path stops early (LIMIT, ROWNUM, EXISTS) and a term fails only on rows past the stop. | hornetmj review 2026-12-02 and the reply (c18bdd3fd); PR body Implementation `expr_batch.c` |
| C5 | A side-effect term (serial, SP, session variable) runs as many times as on the row path. | PR body Remarks ("시리얼 값이 develop 과 같습니다"); test.md T6 |
| C6 | A page let go after its rows were collected is fixed again only while it cannot have been deallocated (a row this snapshot sees is on it). | PR body Implementation; code comment `heap_page_collect_let_go`, `scan_batch_next_page` |
| C7 | A page's later chunks reuse the copy its first chunk took (one copy per page visit), and a page visit starts on a fresh copy. | PR body Implementation ("같은 페이지의 다음 청크는 그 복사본을 다시 씁니다", "첫 청크는 늘 새로 복사합니다") |
| C8 | No query or storage-reading operator is evaluated by the batch while the scan holds its page; a plan kept across opens is reused only for a scan of the same copy mode. | CBRD-28426 rule kept by `qexec_batch_filter_eligible`; PR body `SCAN_BATCH_KEEP` "복사본 여부도 비교" |
| C9 | The precomputed subquery's value is read at each open (a block run again reads its new value); a value of another type goes to the row path. | PR body `expr_scan_pred_node_raw_info ()` bullet; TC case 13 |

C9 is checked inside `SameAnswer` (C4's invariant) by mutants `cache_at_build` and `no_type_check`.

## Refinement map (model -> code at c18bdd3fd7)

| Model | Code | One step because |
|---|---|---|
| `PageBatchCopy!Open` | `scan_reset_scan_block` (`scan_manager.c:4724` `VPID_SET_NULL (local_cache_vpid)`), `heap_scancache_start` (`heap_file.c` `VPID_SET_NULL`) | single owner (the scan's thread), no shared state |
| `NextPage` | `scan_batch_next_page` (`scan_manager.c:10125`): first page `pgbuf_ordered_fix` of the header page; else re-fix of the let-go page (`OLD_PAGE_PREVENT_DEALLOC`), `heap_vpid_next`, ordered fix of the successor, unfix | the scan holds a latch from the re-fix to the successor's fix; the writer and vacuum need the page unlatched |
| `Collect` | `heap_page_collect_visible` (`heap_file.c:8682`): reuse of the copy (`:8716`) or fix + `pgbuf_copy_page_for_scan` (`:8742`), the slot walk, `heap_page_collect_let_go` (`:8622`) | the walk runs under the page latch (fresh copy) or on the private copy (reuse); the latch is released at the call's end |
| `EvalNested` | a filter term or consumer that starts a statement under the chunk (a subquery scan, a catalog read) inside `expr_chunk_push` | the statement's start is the step that must not happen under a held page |
| `EvalDone` / `EvalFallback` | `qexec_batch_scan_chain` (`query_executor.c:18169`) after `expr_chunk_push`: `NO_ERROR` / `EXPR_BATCH_FALLBACK` (rows read through `EXPR_BATCH_ROW.recdes`, the copy) | the scan's own thread; the copy is private |
| `RowPath` | `scan_batch_page_rowmode` + `scan_next_scan` -> `heap_next_1page` (cached: the copy when `local_cache_vpid` is the page, a re-fix to read a record elsewhere) (`query_executor.c:18244`) | the row path's own walk, as develop's cached scan |
| `EndExec` | the scan's end; the next execution's snapshot | between executions |
| `WriteLatch` / `WriteUnlatch` | a writer's `pgbuf_fix (PGBUF_LATCH_WRITE)` + in-place change (UPDATE's new version, compaction) | the write latch excludes the scan's read latch |
| `Vacuum` | `heap_remove_page_on_vacuum` on a page none of whose records the active snapshot sees, unlatched | vacuum takes the page only when no latch holds it |
| `BatchFilterDecision!Open` | `scan_batch_open_internal` (`scan_manager.c:9663`): `scan_batch_keep_matches` (`:9918`, with `page_is_copy`) reuse, or `expr_batch_plan_build` -> `eb_build_filter` (`expr_batch.c:2178`: side effect `:2236`, held page `:2245`, copy linked query `:2254`), the precomputed leaf in `expr_scan_pred_node_raw_info` (`expr_compile.c:4320`) | one thread, at the open |
| `Load` | `eb_load_leaf_constants` (`expr_batch.c:4043`): NULL -> `k_null`, another type -> `eb_fallback` (`:4148`) | one thread, before the chunk |
| `Run` | `expr_batch_run` + the fallback in `qexec_batch_scan_chain`; the reference is the row path over the chunk (`qexec_intprt_fnc`, stopping at LIMIT / instnum) | one thread |

Callers of the entry points (code-index `callers`): `heap_page_collect_visible` <- `scan_batch_collect_chunk` <- `qexec_batch_scan_chain`, `scan_batch_iter_next` (filter iterator), `scan_batch_rows_consume`, `px_scan_task` (parallel worker). The model is the consumer path (`qexec_batch_scan_chain`); the filter iterator copies the kept rows before they go out (`scan_batch_copy_kept`) and is not modeled; the parallel worker fixes its pages through `heap_page_list_fix_next` into the same `scan_cache->page_watcher` (`px_scan_input_handler_heap.cpp:88`), so the let-go and the copy are the same, and its next page comes from the sector bitmap (no re-fix of the let-go page: `OLD_PAGE_MAYBE_DEALLOCATED` skips a deallocated page).

## Trace validation

Instrumented scratch worktree of `c18bdd3fd7` (`~/dev/cubrid-worktree/pr8868-instr`), additive diff only (0 deleted lines): TLATRACE lines in `heap_page_collect_visible` (`Collect` + TLALAYOUT walk line), `scan_batch_next_page` (`NextPage`), `qexec_batch_scan_chain` (`Open`, `EvalDone`/`EvalFallback`, `RowPath`), `scan_batch_open_internal` (`PlanOpen`), `expr_scan_pred_node_raw_info` (precomputed leaf count). optdebug build, CS mode, one session.

### Accepted runs and refused corruptions

미완. The instrumentation diff (5 files, 106 inserted, 0 deleted lines) and the trace specs `PageBatchCopyTrace.tla`, `BatchFilterDecisionTrace.tla` are written, but the instrumented optdebug build was stopped at step ~320 of 1690 (`ninja: build stopped: interrupted by user`, 2026-12-02, host load ~230) before any run was recorded. No witness-trace or reject cfg exists, so `tla-check` reports the two completeness failures below.

## Fault model and environment assumptions

| Fault | Modeled as / not applicable |
|---|---|
| error return | `EvalFallback` (a chunk's error is cleared and the chunk handed back, `expr_batch_run`); a linked query's failure leaves `XASL_FAILURE` (`Run` sticky); a storage operator's failure is non-sticky |
| interrupt / query cancel | not applicable: the change adds no loop that checks interrupts; an interrupt ends the scan through the existing error path (`S_ERROR`) |
| lock timeout, deadlock victim | not applicable: no lock request in the changed code |
| conditional latch failure | not applicable: the changed code fixes unconditionally (`OLD_PAGE`, `OLD_PAGE_PREVENT_DEALLOC`) |
| OOM | the local copy buffer that could not be allocated: the scan reads in COPY mode, `reads_copy` false; consumers decline (`scan_batch_open_internal:9718`), filter iterators decline query terms (`page_is_copy` false). Modeled as mode `held` in `BatchFilterDecision` |
| crash / kill -9 | not applicable: read-only path, no durable write |
| spurious wakeup | not applicable: no condition wait |
| concurrent DML | `WriteLatch` (in-place byte change under the write latch at any point the scan does not hold the page); a committed change seen by the next execution (`EndExec`) |
| vacuum | `Vacuum` on the scan's current page when unlatched and holding no record the snapshot sees |
| checkpoint, page flush, page replacement | not applicable: the copy is private; the live page is re-fixed by vpid |
| HA log apply | not applicable |
| nested statement | `EvalNested` (a subquery scan, a catalog read under the chunk); the READ COMMITTED snapshot rebuild of an SP's nested SQL does not apply: an SP term is declined (side effect) |
| Fairness | `WF_vars` on the scan's steps and `WriteUnlatch`; none on the writer's latch or vacuum |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `PageBatchCopy.mutant-no-let-go` | the copy scan keeps its page held through the chunk (develop's fixed batch) | violation `NoNestedWhileHeld` | C1 |
| `PageBatchCopy.mutant-live-page` | the chunk's rows point into the live page, which is let go | violation `NoStaleRows` | C2 |
| `PageBatchCopy.mutant-let-go-always` | the page is let go also when no row was collected (`heap_page_collect_let_go` without `n_rows > 0`) | violation `NoFixOfFreedPage` | C6 |
| `PageBatchCopy.mutant-recopy-each-chunk` | every chunk fixes and copies the page again | violation `OneCopyPerVisit` | C7 |
| `PageBatchCopy.mutant-stale-copy` | a page's first chunk reuses a copy of the same vpid AND the scan's open keeps `local_cache_vpid` (both protections removed, P74: `heap_page_collect_visible:8716` `*slot > 0` and `scan_manager.c:4724`) | violation `SameRows` | C3, C7 |
| `BatchFilterDecision.mutant-no-linked-decline` | the copy plan accepts a term that runs a linked query (PR head before c18bdd3fd, cd2ae51b1) | violation `SameAnswer` | C4 |
| `BatchFilterDecision.mutant-no-side-decline` | a side-effect term is evaluated by the batch | violation `SameDraws` | C5 |
| `BatchFilterDecision.mutant-keep-ignores-copy` | `scan_batch_keep_matches` without `page_is_copy` | violation `NoQueryUnderHeldPage` | C8 |
| `BatchFilterDecision.mutant-cache-at-build` | the leaf keeps the value the plan was built with | violation `SameAnswer` | C9 |
| `BatchFilterDecision.mutant-no-type-check` | `eb_load_leaf_constants` takes a value of another type as the leaf's (the assert the PR replaced) | violation `SameAnswer` | C9 |

## Witnesses

| cfg | Outcome shown reachable |
|---|---|
| `PageBatchCopy.witness-NotFallback` | a chunk handed back to the row path from a later chunk of the page |
| `PageBatchCopy.witness-NotNestedUnheld` | a nested statement under a chunk with the page let go |
| `PageBatchCopy.witness-NotWriteUnderChunk` | a writer changes the page while its chunk is evaluated from the copy |
| `PageBatchCopy.witness-NotSecondExecDone` | the second execution completes |
| `BatchFilterDecision.witness-NotBatchedPrecomp` | a copy scan with a storage operator and a precomputed leaf runs as a batch |
| `BatchFilterDecision.witness-NotKeptAcrossOpens` | a plan kept across two opens whose subquery values differ |
| `BatchFilterDecision.witness-NotStorageFallback` | a storage operator failing on a row past the stop: the batch falls back and the open returns no error |

## Dead expressions (pass cfgs)

| Line | Explanation |
|---|---|
| `PageBatchCopy.tla:240` | `Vacuum`'s all-invisible test: a mutant-only branch. The head lets a page go only after a call collected a row (`heap_page_collect_let_go`, `heap_file.c:8622`, `n_rows > 0`) or after the row path returned a row, so the scan never leaves unlatched a page none of whose records its snapshot sees; fires in `mutant-let-go-always`. |
| `PageBatchCopy.tla:241` | the same action's body (`dealloc' = ...`): unreachable for the same code fact. |

## Bounds

`PageBatchCopy`: NP = 2, NS = 3, Cap = 1, E = 2, MaxW = 2; scale NP = 3, NS = 4, Cap = 2, MaxW = 3; the stale-copy mutant NP = 1.
`BatchFilterDecision`: N = 3, L = 1 (every kind x fail set x qual x mode pair x value pair); scale N = 4, L = 2.
Apalache: `CInit` fixes NP = 2, NS = 3, E = 2 (PageBatchCopy) and N = 3 (BatchFilterDecision); Cap, MaxW and L range over every natural.

Not modeled: the filter iterator's kept-row copy; the parallel worker's sector-bitmap page order; the row order inside the output (sets, not sequences); the fixed scan's `page_was_unfixed` check (unchanged code).

## Result

2026-12-02. 미완 (trace validation not run).

- Whole directory: `.git_ignored_dir/scratch/tla/page-batch-copy-20261202-185113-1165712` -> `RESULT: FAILED (5)`: the two completeness lines (no trace witness, no reject cfg) and three `PageBatchCopy` pass cfgs with dead expressions then unexplained.
- `--only 'PageBatchCopy*'` after the MAP.md dead-expression rows (no .tla edit): `.git_ignored_dir/scratch/tla/page-batch-copy-20261202-185326-1168575` -> 13 PASS, only the two completeness lines fail (`RESULT: PARTIAL`).
- TLC: `PageBatchCopy` 26384/11277 states depth 34; scale 515892/188976 depth 44; `BatchFilterDecision` 131072/114688 depth 7; scale 524288/458752 depth 7; liveness `Terminates` passes in both.
- Mutants: 10 of 10 killed. Witnesses: 7 of 7 reached.
- Apalache inductive: `PageBatchCopy.apalache-indinv` PASS (12 s), `BatchFilterDecision.apalache-indinv` PASS (11 s).
- TLAPS 요청 없음.
- spec sha256: `PageBatchCopy.tla` 5a07859f48398bcf..., `BatchFilterDecision.tla` dd20ae7f858e4dc6....
- Engine: PR head `c18bdd3fd7`; no trace recorded (instrumented build stopped).
