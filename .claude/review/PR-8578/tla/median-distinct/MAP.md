# MedianDistinct — PR 8578 (CBRD-26846 follow-up) parallel MEDIAN(DISTINCT) and its printed text, head 2f8106c5b

Code: PR head `2f8106c5b9ac07b2c376d377cf7d37da53301937` (merge-base develop `b299cefdf`):
`src/query/parallel/px_scan/px_scan_result_handler.cpp` (`result_handler<BUILDVALUE_OPT>::write`,
`initialize_node`, `accumulate_node<PT_MEDIAN>`, `finalize_node`), `src/query/query_aggregate.cpp`
(`qdata_finalize_aggregate_list`, `qdata_update_agg_interpolation_func_value_and_domain`, the serial DISTINCT insert
of `qdata_evaluate_aggregate_list`), `src/parser/parse_tree_cl.c` (`pt_print_function`). Each worker owns its
clone's lists (no sharing until `write_finalize` chains them under the handler's mutex); the leader finalizes after
every worker is joined.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | Every value a worker puts into a MEDIAN list is encoded in the list's column domain (DOUBLE, or DATE) | safety | JIRA comment 2026-11-16 결함 2 (the `qfile_value_body_size` assert, INT into an 8-byte DOUBLE column); PR body A |
| C2 | Parallel MEDIAN(DISTINCT) and SUM(DISTINCT) answer what `NO_PARALLEL_SCAN` answers | equivalence | JIRA Specification Changes ("병렬 결과는 직렬 결과와 동일"); PR body Remarks (local verification list) |
| C3 | A statement runs a plan of its own DISTINCT option: `MEDIAN(DISTINCT a)` and `MEDIAN(a)` never share an XASL cache entry, and a view keeps DISTINCT | safety | PR body B (cache key, stored view text); JIRA comment 결함 2 ("일반 MEDIAN 도 틀린 값", "새 세션에서도 유지") |
| C5 | The cast does not change the peeked operand another aggregate of the column reads | safety | PR body Implementation ("peek 값은 ... 제자리 변환하지 않습니다") |
| C6 | A value that fails the cast raises the error the serial plan raises | equivalence | PR body Implementation ("변환 실패는 기존 비-DISTINCT MEDIAN 과 같은 에러 경로"), Remarks (`median(distinct bad)`) |

C2 and C6 are one property (`ResultEquiv`), the serial answer of a string that is no number being the error.

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `Init` (`f`, `opt`, `typ`, `asg`) | the aggregate list of the XASL; the parallel heap scan's page split | |
| `Write(i)`, `RawB` | `write`: the `Q_DISTINCT` branch (`qfile_add_values_tuple_to_list (db_value_p)`) when not `QPROC_IS_INTERPOLATION_FUNC`, else `accumulate_node<F>` | one row of one worker; the clone's list is the worker's own |
| `Write(i)` median arm | `accumulate_node<PT_MEDIAN>`: `pr_clone_value`, `qdata_update_agg_interpolation_func_value_and_domain`, `qfile_add_values_tuple_to_list (&write_val_p)` | |
| `Ins(.., dist)` | the clone list opened with `QFILE_FLAG_DISTINCT` by `initialize_node` for a DISTINCT aggregate, `QFILE_FLAG_ALL` else | |
| `err` | the cast's error return; the scan stops and the leader adopts the worker's error after the join | |
| `Final`, `Read` | `write_finalize` -> `finalize_node` (DISTINCT branch: `qfile_copy_list_id`, `qfile_connect_list`), `qdata_finalize_aggregate_list` (distinct sort, `qdata_aggregate_interpolation`) | after every worker is joined |
| `Key`, `Second` | `pt_print_function` final arm (the printed text is the XASL cache key, `xcache` lookup by it) | client side |
| `peek` | `fetch_peek_dbval` result shared by the aggregates of one column | |

Functions of the diff: `write` (`Write`, `RawB`), `pt_print_function` (`Key`). Callers: `write` is the handler's per-row
entry (`task<3,0>::row_body`); `pt_print_function` is reached through `pt_print_bytes` for every function node; the
only DISTINCT-capable function in its final arm is `PT_MEDIAN` (`FUNC_CODE` order: aggregates below `PT_TOP_AGG_FUNC`
take the earlier arm, `PERCENTILE_*` and `CUME_DIST`/`PERCENT_RANK` have their own arms).

## Fault model

| Fault | Modeled as |
|---|---|
| error return | the cast failure (`err`, `witness-casterror`); `qfile_add_values_tuple_to_list` and `pr_clone_value` errors take the same `return false` path |
| interrupt / query cancel | not modeled: the worker loop's interrupt check is unchanged by the diff |
| OOM | not modeled separately: `pr_clone_value` failure returns before any insert, like the cast failure |
| concurrency | two workers, any row split (`asg`); lists are worker-owned, `finalize_node` runs under the handler mutex |
| lock, latch, crash, DML, vacuum, checkpoint, HA, nested statement | not applicable: the diff touches no page, lock or durable state |

## Properties

`TypeMatch` (C1), `ResultEquiv` (C2, C6), `CacheKey` (C3), `PeekIntact` (C5), `IndInv` (those, `TypeOK`, `StageWrite`,
`StageSecond`, `BadOnlyVarchar`, `ListRows`, `ErrIff`).

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base write: MEDIAN(DISTINCT) inserted as it is | `TypeMatch` | C1 |
| `mutant-merge-base-result` | merge-base write | `ResultEquiv` | C2, C6 |
| `mutant-merge-base-print` | merge-base print: no `distinct` | `CacheKey` | C3 |
| `mutant-in-place-cast` | the cast on the peeked value | `PeekIntact` | C5 |
| `mutant-distinct-to-accumulate` | every DISTINCT aggregate to `accumulate_node` (the new condition without `QPROC_IS_INTERPOLATION_FUNC`) | `ResultEquiv` | C2 |

## Witnesses

`witness-twoworkers`, `witness-samevaluetwoworkers` (one value in two workers' DISTINCT lists, made one by the final
sort), `witness-casterror`, `witness-cachehit` (a second statement of the same option reuses the plan).

## Dead expressions

None reported: the mutant arms of `RawB`, `Write` and `Key` are single expressions evaluated in every cfg.

## Bounds

Main: rows <<1, 2, 2>> (a duplicate), two workers, every row split, four operand types, MEDIAN and SUM, DISTINCT and
ALL, a string that is no number in row 1 of a varchar column. Scale: rows <<1, 2, 2, 3>>. Apalache: `CInit` (the main
rows), one step from any IndInv state. The interpolation is not modeled (a MEDIAN is a function of the value counts
it reads); PERCENTILE_CONT/DISC take no DISTINCT in the grammar.

## Trace validation

Instrumented build: `2f8106c5b` + `TLATRACE` (scratch worktree `pr8578-tla`, additions only: a mutex-serialized
trace helper in `object_domain_convert.cpp`, events after the list opens of `initialize_node`, before the raw
DISTINCT insert of `write`, after the cast of `accumulate_node<PT_MEDIAN>`, after `qfile_close_list` of
`finalize_node`'s DISTINCT branch, after `qdata_aggregate_interpolation`, and in `pt_print_function`), optdebug,
`libcubrid.so.11.5` sha256 `47050c7a4c6eb846...`, `libcubridcs.so.11.5` `8ebbaea1492e472e...`; CS mode,
`parallel_scan_page_threshold=32`, `parallelism=24`, 10,000-row table (97 heap pages), `PARALLEL(4)`, trace
`parallel workers: 4`.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-server` | 636 server events, 5 statements: MEDIAN(DISTINCT INT), MEDIAN(INT), MEDIAN(DISTINCT DATE), SUM(DISTINCT) + MEDIAN(DISTINCT) + MIN, MEDIAN(DISTINCT VARCHAR) with 'abc' (cast error, no Final) | accepted |
| `witness-trace-client` | 15 client `Print` events of the same run | accepted |
| `reject-raw-median` | the first MEDIAN(DISTINCT INT) insert logged as a raw insert (merge-base) | refused |
| `reject-uncast` | the same insert logged with the INT value type | refused |
| `reject-merge-more` | a worker's DISTINCT list logged with more tuples than its rows | refused |
| `reject-final-count` | MEDIAN(INT) logged reading 99 of its 100 rows | refused |

Not tied by a trace event: the printed text itself (the `Print` event records the node's DISTINCT flag); the text is
checked by the CTP runs of the report (view definition `select median(distinct ...)`, column header).

## Counterexamples

None from the correct variant.

## Findings

None from the model.

## Result

- 2026-11-17, `tools/tla/tla-check .claude/review/PR-8578/tla/median-distinct` -> `RESULT: OK` (18 cfgs), run dir
  `.git_ignored_dir/scratch/tla/median-distinct-20261117-182947-3628697`.
- main 3,072 generated / 1,904 distinct, depth 6; scale 12,928 / 6,752; Apalache IndInv inductive at the main rows;
  5 mutants rejected; 4 witnesses reached.
- Trace: 2 runs (636 + 15 events) accepted, 4 corrupted runs refused, on 2f8106c5b + TLATRACE, optdebug CS.
- spec sha256: `MedianDistinct.tla` 283a89fe...0b7e24d3, `MedianDistinctTrace.tla` 6359b4a5...b330cb1.
- TLAPS 요청 없음.
