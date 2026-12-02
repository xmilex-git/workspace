# WidthBucket — PR 8478 (CBRD-28024) WIDTH_BUCKET of a BIGINT or NUMERIC operand, head 47cf0d54b

Code: PR head `47cf0d54bf2be94e585562aa7a2b63c4cfab7572` (merge-base develop `6a54287e7`): `src/query/arithmetic.c`
(`db_width_bucket_calculate_numeric`, called only by `db_width_bucket`). The function reads its four arguments and
writes one double; it shares no state with another thread.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | No call divides by 0: neither `cub_server` nor `csql -S` gets SIGFPE, whatever the range | safety | JIRA CBRD-28024 Acceptance Criteria 1; PR body Purpose |
| C2 | The bucket is the one WIDTH_BUCKET defines (`floor ((v1-v2)*k/(v3-v2)) + 1`, the DOUBLE path's), given a NUMERIC -> DOUBLE conversion rounded to the nearest step (A1) | equivalence | JIRA Acceptance Criteria 2 ("수학적인 버킷 번호"); PR body AS-IS/TO-BE rows 1-2 |
| C3 | An operand at or below the end of a descending range gets `k + 1` | safety | PR body commit 2, AS-IS/TO-BE rows 3-4 |
| C4 | A call whose range is not empty raises no error (the ratio is below 1, so the product by `k` does not overflow) | safety | JIRA Acceptance Criteria 2 ("범위가 0 이 아닌 한 오류를 내지 않습니다"); PR body Implementation |

A1 (environment): `numeric_coerce_num_to_double` gives the nearest step. The PR body's "남은 것" says it does not at a
high scale for some integers; `mutant-env-conv-low` shows C2 then fails on a boundary value. Measured on the builds
(report, Runtime Verification): 510 of 203,850 calls on the head and 560 on the merge-base, all with k >= 2000.

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `Init`, `Again` (arguments) | `db_width_bucket`: the operand and bounds cast to NUMERIC, `value4` the count | the caller's locals |
| `Compute`, `Outcome` first test `b <= c` | `numeric_db_value_compare (value2, value3)`, `c == 0 \|\| c == -1` | one function, no shared state |
| `Outcome` ascending `a < b` -> 0, `c <= a` -> `k + 1` | `numeric_db_value_compare (value1, value2) < 0`, `(value3, value1) < 1` | |
| `Outcome` descending `b < a` -> 0 | `numeric_db_value_compare (value2, value1) < 0` | |
| `Outcome` descending `a <= c` -> `k + 1` (`DescCompareV2` off) | `numeric_db_value_compare (value1, value3) < 1` (commit 2; merge-base compared `value2, value3`) | |
| `Formula` head arm: `RoundDiv (n1 * FS, n2) * kk` | `float_numeric_db_value_sub` twice, `float_numeric_db_value_div (&n1, &n2, &n3)`, `float_numeric_db_value_mul (&n3, value4, &n4)` (commit 1) | |
| `Formula` `WidthFormula` arm: `w = RoundDiv (n2, kk)`, `w = 0` -> crash | merge-base: `float_numeric_db_value_div (&n2, value4, &n3)` rounds below scale 252 to 0; `float_numeric_db_value_div (&n1, &n3, &n4)` -> `float_numeric_div_fast` 128-bit division trap | |
| `Floor` | `numeric_coerce_num_to_double (&n4, ...)`, `floor (res) + 1.0` | |
| `err` | an error return of the four NUMERIC calls, `OR_CHECK_DOUBLE_OVERFLOW (res)` | |

Function of the diff: `db_width_bucket_calculate_numeric` (every row above). Callers: `db_width_bucket` only
(code-index `callers`); it returns the error or stores the double.

## Fault model

| Fault | Modeled as |
|---|---|
| error return | `err`: `float_numeric_db_value_sub` overflows only past the largest NUMERIC (`MaxNum = 2 * MaxV` keeps the arguments inside it: the same on the merge-base); the head's division and product cannot (ratio < 1, C4); `mul-first` is the order that can |
| division by 0 | `crash`, `WidthFormula` arm |
| conversion error of one step | `env-conv-low` (A1) |
| interrupt, lock, latch, OOM, crash recovery, spurious wakeup, DML, vacuum, checkpoint, HA, nested statement | not applicable: a pure function of four values on the caller's stack; no allocation (`DB_VALUE` locals), no lock, no page |

## Properties

`NoCrash` (C1), `ExactBucket` (C2), `DescBelow` (C3), `NoError` (C4), `IndInv` (all four, `Written`, `Unwritten`,
`TypeOK`).

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base: width formula and `v2 <= v3` test | `NoCrash` | C1 |
| `mutant-width-crash` | commit 1 undone | `NoCrash` | C1 |
| `mutant-width-wrong-bucket` | commit 1 undone, crash aside: a width near one unit lost its digits (`(2, 0, 3, 5)` -> 3) | `ExactBucket` | C2 |
| `mutant-desc-compare` | commit 2 undone | `DescBelow` | C3 |
| `mutant-mul-first` | `(v1-v2)*k/(v3-v2)`, the order the PR rejects | `NoError` | C4 |
| `mutant-conv-truncate` | the conversion truncates: a boundary whose ratio is not exact (1/3 of the range, 3 buckets) drops a bucket | `ExactBucket` | C2 |
| `mutant-env-conv-low` | A1 off | `ExactBucket` | C2 |

## Witnesses

`witness-in-range` (a bucket above 1 inside the range), `witness-desc-below` (below a descending range),
`witness-inexact-boundary` (a boundary value whose ratio is rounded still gets the upper bucket),
`witness-tiny-width` (a range narrower than half a unit per bucket, the JIRA repro, computed).

## Dead expressions

None reported by the main cfg outside the mutant arms: WidthBucket.tla:49 (`w == RoundDiv (n2, kk)`),
WidthBucket.tla:50, WidthBucket.tla:51 (`WidthFormula` arm) and WidthBucket.tla:53, WidthBucket.tla:54
(`MulFirst` arm) fire only in their mutant cfgs.

## Bounds

Main: arguments -3..3 units, k 1..4, FS = 10^4, CS = 10^2. Scale: -4..4, k 1..6, FS = 10^5. Apalache: the main
constants (`CInit`): C2 is a statement about a fixed precision, so the integer constants are not left open. The model
keeps FS fractional steps where the code keeps 40 significant digits; values the conversion's step cannot separate
from a boundary (range wider than CS/2 units) are outside the model.

## Trace validation

Instrumented build: `47cf0d54b` + `TLATRACE` after the call in `db_width_bucket` (scratch worktree
`pr8478-instr`, additions only), optdebug, `libcubridsa.so.11.5` sha256 `39622ea8...5ff2dba2e`, `csql -S`.
`CUBRID_TLA_WB_UNIT_EXP` scales the arguments to units (252 for the runs at the smallest NUMERIC, 0 for integers).
The generated data module gets `EXTENDS Integers` (negative fields).

| cfg | Run | Result |
|---|---|---|
| `witness-trace-eps` | 5 calls at scale 250-252: JIRA repro (constants, descending, NUMERIC column value), PR examples 4 and 334 | accepted |
| `witness-trace-normal` | 19 calls: BIGINT column -200..7 over (0, 6, 9) and (6, 0, 9), (1, 0, 3, 3), (2, 0, 3, 3), (1, 0, 3, 3000), (-200, 5, 0, 10), (2, 0, 5, 10) | accepted |
| `reject-develop-bucket` | eps run with the merge-base's bucket 3 for (2, 0, 3, 5) | refused |
| `reject-desc-formula` | normal run with the merge-base's 14 for (-3, 6, 0, 9) | refused |

Not reached by a run: `err` (no argument past the largest NUMERIC).

## Counterexamples

None from the correct variant.

## Findings

None.

## Result

- 2026-11-17, `tools/tla/tla-check .claude/review/PR-8478/tla/width-bucket-numeric` -> `RESULT: OK` (19 cfgs), run dir
  `.git_ignored_dir/scratch/tla/width-bucket-numeric-20261117-120127-3130702`.
- main 1,885,128 generated / 2,744 distinct, depth 2; scale 19,140,624 / 8,748; Apalache IndInv inductive at the
  main constants; 7 mutants rejected; 4 witnesses reached.
- Trace: 2 runs accepted, 2 corrupted runs refused, on 47cf0d54b + TLATRACE, optdebug SA.
- TLAPS 요청 없음.
