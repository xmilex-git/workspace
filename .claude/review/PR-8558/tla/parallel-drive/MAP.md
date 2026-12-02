# ParallelDrive — PR 8558 (CBRD-28121), head 92c4c2dce

Code: PR head `92c4c2dce6cab8f57f92bb89f723862adc3002d5` (merge-base develop `5755e1c95`),
`src/optimizer/query_planner.c`: `qo_plan_drives_parallel`, `qo_scan_runs_parallel`, `qo_nljoin_cost`,
`qo_parallel_cost_divisor`, `qo_join_input_factor`, `qo_plan_child_parallel_mark` and its callers
(`qo_plan_lite_print_child`, the join printers). A decision per candidate NL plan on the client; the executor's
parallelism is decided by pages at run time and is not changed by the PR.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A heap scan estimated to return fewer than 256 rows does not make the chain parallel; the inner work above it is not divided | safety | JIRA (proposal), PR Purpose and Implementation 1 |
| C2 | A driving heap scan the executor reads in parallel keeps its own cost divided, parallel chain or not | safety | PR Implementation 2 |
| C3 | Every other NL decides parallel_driven as on the merge-base (many-row driving, NL outer, materialized outer) | equivalence | PR Remarks ("driving 결과가 많은 병렬 NL ... 동일") |
| C4 | The plan dump shows every discount the cost takes and only those (parallel NL, parallel sscan) | safety | PR Implementation 3, review comment 4625092121 |

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `RunsPar` | `qo_scan_runs_parallel`: sequential scan, no NO_PARALLEL_SCAN, `qo_query_serial_level == QO_SERIAL_NONE`, pages >= `parallel_scan_page_threshold` | pure function |
| `DrivesPar` | `qo_plan_drives_parallel`: SCAN -> `RunsPar && info->cardinality >= QO_PARALLEL_DRIVE_MIN_ROWS`; NL -> `parallel_driven`; else list pages | pure function |
| `Cost` (`drv`, `innerDiv`) | `qo_nljoin_cost`: `parallel_driven = divisor > 1 && qo_plan_drives_parallel (outer)`, inner divided | one call |
| `Cost` (`outerDiv`) | `qo_nljoin_cost`: `divisor > 1 && outer is SCAN && qo_scan_runs_parallel (outer)` -> outer divided | same call |
| `Cost` (`mark`) | `qo_plan_child_parallel_mark` NL branch: IN_BLOCK when parallel_driven and the outer is a scan or NL; SCAN when the outer scan's `qo_join_input_factor < 1`; else NONE | print time |

`qo_parallel_cost_divisor` (degree, LIMIT, GROUP BY LIMIT) is the `div` input. Callers of `qo_plan_drives_parallel`:
`qo_nljoin_cost` and the parallel driving plan bookkeeping (`qo_find_best_parallel_driving_plan_on_info` reads
`parallel_driven` of the NL plans it keeps): the NL's own flag, modeled.

## Fault model

| Fault | Modeled as |
|---|---|
| every runtime fault | not applicable: a cost decision of the planner |
| serial level (SA mode, a system operation) | `div = FALSE` (`qo_parallel_cost_divisor` returns 1) |

## Properties

`FewRowsSerial` (C1), `OuterScanDivided` (C2), `SameElsewhere` (C3), `DumpMatchesCost` (C4), `IndInv`.

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base 5755e1c95 | `FewRowsSerial` | C1 |
| `mutant-no-row-gate` | the row threshold dropped | `FewRowsSerial` | C1, C3 |
| `mutant-outer-only-when-driven` | the outer's discount tied to parallel_driven | `OuterScanDivided` | C2 |
| `mutant-no-scan-mark` | 92c4c2dce reverted | `DumpMatchesCost` | C4 |

`mutant-no-row-gate` equals the merge-base decision for `drv`; C3 is the head agreeing with it outside the few-row
heap scan, so `SameElsewhere` is the head's property and the row gate the only difference.

## Witnesses

`witness-serial-marked` (a serial NL's outer labeled parallel sscan), `witness-block` (a parallel block).

## Dead expressions

None reported.

## Bounds

Outer heap / index / NL / materialized; pages above the threshold or not; rows above 256 or not; parallelism degree
1, 2, 4 (scale 1, 2, 3, 4, 8) and an applied LIMIT or not (the divisor of `qo_parallel_cost_divisor`); an outer NL
driven or not; a list large or not: every combination. Apalache: `CInit` two shapes, one step.

## Trace validation

Instrumented build: `92c4c2dce` + `TLATRACE` (scratch worktree `pr8558-tla`, additions only, script
`.git_ignored_dir/scratch/batch1120/tla/instr8558.py`, the `Nl` event moved after the outer discount block on the
second build: the first build placed it inside that block, so only discounted outers were logged, a divergence found
by the recording itself). optdebug, CS mode, server on the claimed port 1707, the five queries of TC #4229
(`cbrd_28121`, Q1..Q5).

| cfg | Run | Result |
|---|---|---|
| `witness-trace-client` | 45 `Nl` (Q4: a parallel heap scan below 256 rows, `drv=0`; Q5: above, `drv=1`), 15 `Mark` (`scan` on Q4's outer, `block` on Q5's) | accepted |
| `reject-few-rows-drive` | Q4's NL logged `drv=1` (merge-base) | refused |
| `reject-many-rows-serial` | Q5's NL logged `drv=0` | refused |
| `reject-unlabeled-outer` | Q4's outer logged `m=none` | refused |

## Counterexamples

None. Instrumentation error (the first `Nl` placement) is recorded above.

## Findings

None from the model. The JIRA Expected Result's time (1 ms) is not reached for the zero-match shape at 1M rows: the
plan picks the pk lookup with a hash join whose probe side reads t1 (CBRD-28112) -- a cost-model limit outside C1..C4,
reported in the review's JIRA table.

## Result

- 2026-11-20, `tools/tla/tla-check .claude/review/PR-8558/tla/parallel-drive` -> `RESULT: OK` (13 cfgs: main, scale,
  4 mutants rejected, 2 witnesses, 1 trace run accepted, 3 corrupted runs refused, Apalache IndInv). Run dir
  `.git_ignored_dir/scratch/tla/parallel-drive-20261120-163729-3852187`.
- spec sha256: `ParallelDrive.tla` e9bd36d24da2db55; `ParallelDriveTrace.tla` d8eda7568b4ff4d4; `ParallelDriveTraceData.tla` 9183da9d43f01097.
- TLAPS 요청 없음.
