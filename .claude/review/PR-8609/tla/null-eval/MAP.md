# NullEval — PR 8609 (CBRD-28029), head 9be024bb5

Code: PR head `9be024bb5f07c83ca2cfbf410cbd1fd28ff19312`: `src/optimizer/rewriter/query_rewrite_term.c`
(`qo_expr_rejects_null`, `qo_null_eval`, `qo_null_eval_expr`, `qo_null_eval_list`, `qo_null_eval_combine`,
`qo_null_eval_map`, `qo_null_eval_row`, `qo_null_eval_row_compare`, `qo_null_eval_quantified`,
`qo_null_query_is_empty`), callers `qo_rewrite_outerjoin` (outer join reduction) and the index sort skip in
`query_planner.c`. A decision table: one term per behavior, one step evaluates it.

Scope: PR table rows 5·6 (and 8 for the IN / NOT IN of a subquery with no row inside the evaluation), and the review fix
30281506c (row value comparisons). The other rows of the PR (1, 2, 4, 9..25: constant folding, LIKE, plan cache key,
merge join, string-to-number) are not in this model; they are checked by the PR's TCs and the review's runs.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A term `qo_expr_rejects_null` calls null-rejecting is never TRUE on a row the outer join pads with NULL, so the reduction to an inner join and the sort skip lose no row | safety | PR body table 5·6 (TO-BE: 외부 조인 유지·키가 NULL 인 행 포함); function comment |
| C2 | Terms develop already used (a NULL comparison, NOT IN of a NULL, a row value with every element or one element NULL) are still called null-rejecting, so their plans stay | completeness | PR body 리뷰 대응 30281506c (행 값 IN·NOT IN·`<>`·`<` 의 외부 조인 축소가 꺼지던 플랜 회귀) |

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `CE` | the executor's three-valued result of the term with the target column NULL, every other column and host variable any value or NULL | |
| `AE` leaves `t`, `c`, `k0`/`k1`, `nul` | `qo_null_eval` PT_NAME (`qo_null_target_matches`), PT_HOST_VAR (default ANY), PT_VALUE | |
| `AE` `eq` / `lt` / `plus` | the STRICT group of `qo_null_eval_expr` (`lt` stands for `<>`, `<`, `<=`, `>`, `>=`, all STRICT) | |
| `AE` `cast` | the default branch: STRICT in the first operand | |
| `AE` `nullif`, `coalesce`, `case` | the ANY group | |
| `AE` `isnull`, `isnotnull`, `not`, `is*` | `qo_null_eval_map` on `PT_IS_NULL`, `PT_IS_NOT_NULL`, `PT_NOT`, `PT_IS` / `PT_IS_NOT` | |
| `AE` `and`, `or`, `xor`; or_next / next lists | `qo_null_eval_combine`, `qo_null_eval_list` | |
| `AE` `between`, `notbetween` | `PT_BETWEEN` / `PT_NOT_BETWEEN` with `PT_BETWEEN_AND` | |
| `AE` `in`, `notin`, `inempty`, `notinempty` | `qo_null_eval_quantified` (elements, `on_empty`); a RANGE of `PT_BETWEEN_EQ_NA` is `in` | |
| `RowState`, `RowCmp` | `qo_null_eval_row`, `qo_null_eval_row_compare` | |
| `rejects` | `qo_expr_rejects_null`: TRUE not in the set | client, one call |

## Fault model

| Fault | Modeled as |
|---|---|
| error return, OOM | none: the evaluation allocates nothing and returns a mask |
| concurrency, lock, latch, crash, DML, vacuum, checkpoint, HA, nested statement | not applicable: a pure function over the parse tree during compilation |
| unknown operator | the default branch (`cast`) and the ANY group; a subquery as an operand is outside the grammar (trace events left out) |

## Properties

`Sound` (C1, every concrete value covered), `RejectRight` (C1 as the reduction reads it), `Complete` (C2),
`NoReject` (witness only), `IndInv` (`TypeOK`, `Sound`, `RejectRight`, start-state shape).

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-strict-nullif` | NULLIF taken as NULL on a NULL operand (develop) | `RejectRight` | C1 |
| `mutant-isfalse-rejects` | IS FALSE taken as NULL whenever its operand reads the column (develop's operator-by-operator check) | `RejectRight` | C1 |
| `mutant-notbetween-strict` | NOT BETWEEN taken as NULL when any operand is | `RejectRight` | C1 |
| `mutant-row-some-ne` | a row with a NULL element never unequal | `RejectRight` | C1 |
| `mutant-notin-strict-empty` | NOT IN of a subquery with no row taken as NULL for a NULL left operand | `Sound` | C1 |
| `mutant-row-all-ignored` | the all-NULL row rule dropped | `Complete` | C2 |

An earlier `xor-strict` mutant was dropped: STRICT XOR equals the three-valued combine (an equivalent mutant).

## Witnesses

`witness-reject` (a term is called null-rejecting).

## Dead expressions

None reported.

## Bounds

Leaves t, c, d, k0, k1, nul; values: leaves, `cast`, `plus` / `nullif` / `coalesce` of two leaves, `case` of an equality;
atoms: `eq` / `lt` of a value and a leaf, IS [NOT] NULL of a value, [NOT] BETWEEN / [NOT] IN of three leaves, IN / NOT IN
of an empty subquery, row `=` / `<>` of two 2-element rows; NOT and the six IS tests over atoms and AND / OR / XOR of two
small atoms. Every other column takes N, 0, 1. Scale (`scale-wide`): AND / OR / XOR over BETWEEN, NOT BETWEEN, IN,
NOT IN, NULLIF and CAST atoms and their IS tests, 128,864 terms. Inductiveness by TLC (`inductive-indinv`, every state
of IndInv, one step): Apalache cannot type the recursive term records.

## Trace validation

Instrumented build: `9be024bb5` + `TLATRACE` (scratch worktree `pr8609-tla`, additions only, 223 lines in
`query_rewrite_term.c`, script `.git_ignored_dir/scratch/pr8609/tla-instr/instr.py`): at every `qo_expr_rejects_null`
call the client logs the term in the model's grammar (`?` for anything outside it) and the mask
`qo_null_eval_list` returned (computed again, the function is pure). optdebug, `libcubridsa.so.11.5` sha256
`0b76c2a45655d4e1...`, `libcubridcs.so.11.5` `a9edcc7095192fa1...`; SA mode (`csql -S`). `traces/gen-trace.py` turns
a log into `NullEvalTraceData.tla`, leaving out terms that hold `?`. Each step checks `AE` = the logged mask and
that the mask covers every concrete value.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-tc` | the PR's TCs `cbrd_28029_04`, `_05`, `_06`, `_08`, `_27`: 121 calls, 57 in the grammar | accepted |
| `witness-trace-forms` | `traces/forms.sql` (row values, IN, NOT IN, IS tests, XOR, NULLIF, COALESCE, CASE, CAST): 15 calls, 13 in the grammar | accepted |
| `reject-notbetween-strict` | the tc run with `notbetween(k1,t,k1)` logged as UNKNOWN only (develop's strict NOT BETWEEN) | refused |
| `reject-isfalse-unknown` | the tc run with `isfalse(lt(t,k1))` logged as UNKNOWN | refused |
| `reject-rowne-false` | the forms run with `rowne(t,t,c,k1)` logged as FALSE or UNKNOWN | refused |

## Counterexamples

None. Model errors during modeling: the first `isfalse-rejects` mutant was sound (it erred toward UNKNOWN), replaced by
develop's operator-by-operator form; the first `notin-strict-empty` survived because the grammar had no empty set,
`inempty` / `notinempty` added.

## Findings

None from the model.

## Result

- 2026-11-19, `tools/tla/tla-check .claude/review/PR-8609/tla/null-eval` -> `RESULT: OK` (17 cfgs). Run dir
  `.git_ignored_dir/scratch/tla/null-eval-20261119-160027-75257`.
- main 70,896 / 47,264; scale 194,832 / 128,864; inductive (TLC) 117,126 / 58,563; 6 mutants rejected; 1 witness reached.
- Trace: 2 runs (57 + 13 events) accepted, 3 corrupted runs refused, on 9be024bb5 + TLATRACE, optdebug SA.
- spec sha256: `NullEval.tla` 39533425871c053a, `NullEvalTrace.tla` 67eaef017099ca29, `NullEvalTraceData.tla` eaa4a902c70d7291.
- TLAPS 요청 없음.
