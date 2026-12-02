# DescSkip — PR 8639 (CBRD-28211), head 81fa96bf1

Code: PR head `81fa96bf1da0bca287197c785730625769f52818` (merge-base develop `9ca709eef`),
`src/optimizer/query_planner.c` (`qo_top_plan_new`, `qo_sort_new`, `qo_planner_search`, `qo_set_use_desc`),
`src/optimizer/plan_generation.c` (`qo_check_iscan_for_multi_range_opt`), `src/query/query_executor.c`
(`qexec_gby_skip_row`, `qexec_gby_skip_close_run`, `qexec_gby_skip_end_worker`, `qexec_gby_skip_merge_runs`). The
planner part is a decision per statement on the client; the executor part is per parallel worker, modeled by its
outcome (a run per group or not).

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A skip that asked for the backward scan reads the index backward whatever sorts are put on top (ORDER BY / DISTINCT over a GROUP BY skip, the final sort of an ORDER BY skip) | safety | PR Purpose, Implementation |
| C2 | No sort turns the backward scan on for a skip that reads in the index's order (SORT_TEMP / SORT_LIMIT unchanged) | safety | PR Implementation |
| C3 | A parallel GROUP BY skip never closes a run per group, so the merge does not pin a page per group (no hang, -1123 or assert) | safety | JIRA Expected Result |
| C4 | The skip reads its keys in the order it skips | safety | the skip's meaning (serial results unchanged, PR Remarks) |

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `Skip` | `qo_top_plan_new`: `qo_check_groupby_skip_descending` / `qo_check_orderby_skip_descending` true -> `plan->use_iscan_descending = true`; the index entry's `groupby_skip` / `orderby_skip` | client, one plan |
| `Wrap` | `qo_sort_new`: `plan->use_iscan_descending = subplan->use_iscan_descending` (head); merge-base left it false and restored it only on the `need_final_sort` ORDER BY sort | |
| `Final` | `qo_planner_search`: `use_iscan_descending && !qo_plan_multi_range_opt (plan)` -> `qo_set_use_desc` -> `use_descending` on index scans with a skip mark (SCAN, SORT subplan, JOIN outer, FOLLOW head) | |
| `Run` | the index scan reads backward iff `use_descending`; `qexec_gby_skip_row` closes a run when `cmp < 0 && st->partial` (a key went back), `qexec_gby_skip_merge_runs` opens a list scan per run | per worker, outcome only |

Callers of `qo_sort_new` (15 sites): the three in `qo_top_plan_new` (ORDER BY / DISTINCT over a GROUP BY skip, the
ORDER BY sort, the `need_final_sort` sort) are `Wrap`; the SORT_TEMP / SORT_LIMIT sites (`qo_join_new`,
`qo_plan_order_by`, `qo_find_best_list_input_on_info`, `qo_check_new_best_plan_on_info`, `qo_find_best_plan_on_info`,
`qo_examine_nl_join`, `qo_generate_sort_limit_plan`) wrap a plan whose flag is set only by `qo_top_plan_new` of a
top-rooted plan or by multi-range opt (`qo_check_iscan_for_multi_range_opt`, which sets `use_descending` itself), so the
carried flag either repeats the skip's direction or is false: `Wrap` with `asked` as the subplan's flag. A join plan
(`qo_join_new`) starts its flag false and a GROUP BY descending skip is tried only on a scan plan
(`qo_is_interesting_order_scan`). `qo_plan_signature` folds the flag into the bind-peek signature (memory only).

## Fault model

| Fault | Modeled as |
|---|---|
| error return / OOM | `qo_sort_new` returns NULL -> the plan is dropped; not modeled |
| concurrency, lock, latch, crash, DML, vacuum, checkpoint, HA, nested statement | not applicable to the planner decision; the parallel workers are modeled by their outcome |
| multi-range opt | not modeled as a branch: `qo_planner_search` skips `qo_set_use_desc`, the index entry already carries `use_descending` |

## Properties

`BackwardKept` (C1), `NoBackwardUnasked` (C2), `NoPerGroupRuns` (C3), `ReadInOrder` (C4), `IndInv`.

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base 9ca709eef | `NoPerGroupRuns` | C3, C4 |
| `mutant-merge-base-kept` | merge-base 9ca709eef | `BackwardKept` | C1 |
| `mutant-always-desc` | a sort turns the backward scan on | `NoBackwardUnasked` | C2 |
| `mutant-no-final` | `qo_set_use_desc` not applied | `BackwardKept` | C1 |

## Witnesses

`witness-wrapped` (a sort is put over a backward skip plan).

## Dead expressions

None reported.

## Bounds

GROUP BY or ORDER BY skip, both directions of the skip and of the index, 0..2 sorts on top (scale 0..3), serial and
parallel. Apalache: `CInit` two shapes, one step.

## Trace validation

Instrumented build: `81fa96bf1` + `TLATRACE` (scratch worktree `pr8639-tla`, additions only, script
`.git_ignored_dir/scratch/batch1120/tla/instr8639.py`): client `Desc`, `Sort`, `Final`, `SetDesc`; server `Back`,
`Merge`. optdebug, `libcubrid.so` sha256 `7675acdb82f09d79...`, `libcubridcs.so` `ad04404da15760fc...`; CS mode, a
server on the claimed port 1707 (`parallelism=24`, `data_buffer_size=512M`), the six `parallel(4)` queries of TC #4337
(`cbrd_28211`, 200,000 rows). Results equal the TC answer.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-client` | 28 planner events: five backward skips under SORT_ORDERBY / SORT_DISTINCT carry `out=1`, `SetDesc out=1`; the ascending control `sub=0 out=0` | accepted |
| `witness-trace-server` | four `Merge runs=4` (four workers), no `Back` | accepted |
| `reject-sort-drops` | a sort over a backward skip logged `out=0` (merge-base) | refused |
| `reject-setdesc-forward` | `SetDesc` of a skipping scan logged `out=0` | refused |
| `reject-back` | a `Back` event (a run closed at a group) | refused |
| `reject-runs-per-group` | `Merge runs=40000` | refused |

## Counterexamples

None.

## Findings

None.

## Result

- 2026-11-20, `tools/tla/tla-check .claude/review/PR-8639/tla/desc-skip` -> `RESULT: OK` (14 cfgs: main, scale, 4 mutants
  rejected, 1 witness, 2 trace runs accepted, 4 corrupted runs refused, Apalache IndInv). Run dir `.git_ignored_dir/scratch/tla/desc-skip-20261120-163242-3844808`.
- spec sha256: `DescSkip.tla` cd32f04f4d56f5ec; `DescSkipTrace.tla` 31d0d0de24216f14; `DescSkipTraceData.tla` 74a9af19bb32b9d6.
- TLAPS 요청 없음.
