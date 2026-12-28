# PR 8855 (CBRD-28449) — exact-compare decision and the column substitution

Round 2: engine head `ae6d98d4d9db4016ce78776fb717162cda4f5d5e`, merge-base `9f39f237da5b2d53f4fa60a19e81c2e9f345e8fd`.
Round 1 (head `ec6a16d5fc`, merge-base `b1c018bbcf`) is kept below under "Round 1 record".
Pattern: decision tables (MODELING.md) — Init picks every input class, one step computes the answers.

Two modules:
- `ExactCompare.tla` — `qo_is_exact_compare_const ()` (unchanged since r1 except `DB_INTEGER_PRECISION` / `DB_BIGINT_PRECISION` for 10 / 19).
- `ReduceSubst.tla` — the per-term decision of `qo_reduce_equality_terms ()` for `attr = const`: exact, of-type, can-substitute, the form (none / copy / domcast / error / cast), and what the consumers read from it (column ORDER BY drop, FK child-constant match, XASL cache key).

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | ExactCompare C1_Sound | safety | TRUE for an INT/BIGINT/NUMERIC expression only when the comparison type keeps every digit (FLOAT FLT_DIG, DOUBLE/MONETARY/strings DBL_DIG, integer/NUMERIC exact, untyped host var FLT_DIG). | JIRA 수정 절; CBRD-27778; function comment |
| C2 | ExactCompare C2_Keep | safety | SMALLINT, NUMERIC(p <= 6), INT/NUMERIC(p <= 15) = DOUBLE/MONETARY/string, integer/NUMERIC constants and other expression types stay TRUE. | PR body, JIRA 수정 절 |
| C3 | ExactCompare C3_OnlyListed | equivalence | The exact answer changes from the merge-base only in the PR table's classes. | PR body table |
| C4 | ReachesDone (both) | liveness | The decision returns. | no loop |
| C5' | ReduceSubst C5_SubstReadsColumn | safety | A substitution happens only when the equality fixes the column, and the other terms read the value in the column's type: a copy only of a constant read in that type (integer family counts as one), else a cast to the column's type or domain. Supersedes r1 C5 (stated on the exact decision), same user decision (r1 grill Q4: the FLOAT/DOUBLE column case is fixed in this PR). | r1 grill Q4; JIRA 수정 절 "치환값이 비교가 읽는 값과 같은 타입·같은 값" |
| C6a | C6a_SkipOnlyIfExact | safety | A column ORDER BY item is dropped only when the equality fixes the column. | JIRA Q4 Expected Result |
| C6b | C6b_SkipWhenExact | safety | ...and whenever it does (a literal the column type cannot hold excluded, A5). | PR body "최적화 유지"; jongmin-won review thread 4781796617; grill r2 Q2 (a) |
| C7 | C7_FkKept, C7_FkNeverRounded | safety | The parent table is removed where develop removed it and the column type keeps the constant's value; never through a cast that changes the value (`p.a = 7.5` must keep the join). | PR body "치환·ORDER BY 생략·조인 조건 전파가 그대로 유지"; cbrd_24843_2 case 7 header [o]; grill r2 Q1 (a) |
| C8 | C8_CastConverts | safety | The inserted cast never fails when the plan runs: only a literal whose value converts is cast. | PR body "변환되면 치환하고 안 되면(INT 컬럼 = 3e10) 그 항은 치환하지 않습니다", "리터럴 아닌 상수 ... 치환하지 않습니다" |
| C9 | C9a_SharedKeyReadsValue, C9b_ShareAsDevelop | safety | Statements differing only in the literal share a plan only when it reads the value at run time; they share it wherever develop shared it. | PR body 2절 (CAST not folded: 16777217/16777219 one key) and 3절 (auto-param, "develop과 같이 XASL 캐시를 공유") |
| C11 | C11_OfTypeCopied, C11b_RuleCastHostSubst | safety | A constant read in the column's type is still copied as is (integer family included); a host var the comparison rule reads in the column's type still substitutes. | PR body "상수가 컬럼과 같은 타입이면(정수 계열끼리 포함) 지금처럼 그대로", "컬럼 타입으로 읽히는 호스트 변수는 지금처럼 치환" |
| C12 | C12_LiteralKept | safety | A literal of another type that converts keeps the substitution (`f = 1000`, `d = 0.1`). | PR body, JIRA 수정 절 |

Callers that trust the decision (code-index `callers` at head): `qo_is_exact_compare_const` from `query_rewrite_select.c:qo_is_constant_order_expr` and `query_rewrite_term.c:qo_reduce_equality_terms`; `qo_can_substitute_compare_const` from `qo_reduce_equality_terms` twice (3rd phase, derived-table column); `qo_cast_compare_const` once; `qo_auto_parameterize_const` from `query_rewrite_auto_parameterize.c:qo_auto_parameterize` (5 sites).

## Refinement map (ReduceSubst)

| Model | Code (head) | One step because |
|---|---|---|
| `attr`, `prec` | `arg1->type_enum`, NUMERIC `data_type->info.data_type.precision` | parse tree owned by the compiling client thread; compile-time, no shared state |
| `vnode` | `val->node_type`: PT_VALUE value; PT_NAME (PT_PARAMETER) param; PT_EXPR CAST chain over a literal castlit, over a host var casthv; PT_HOST_VAR hostvar | same |
| `vtype`, `hostok`, `dom` | `val->type_enum`; `pt_host_var_position_domain ()` as in ExactCompare | same |
| `rulecast`, `exptype` | `val->info.host_var.rule_cast && val->expected_domain`, its type | same |
| `vval` | value class of the literal converted to the column type (default domain; the column's domain for NUMERIC/strings): exact (converts back equal), rounds, overflow; na otherwise | logged by the instrumentation (`tp_value_coerce` there and back); the code reads it only as `qo_can_cast_compare_const` (overflow or not) and in the domain path (`tp_value_cast_force` fails = error) |
| `ExactHead` | `qo_is_exact_compare_const` | ExactCompare Head, Mutant none |
| `OfType` | `qo_is_compare_const_of_type` | pure |
| `CanSub` | `qo_can_substitute_compare_const` (incl. `qo_can_cast_compare_const`) | pure (allocates and clears a DB_VALUE only) |
| `FormOf` | `qo_reduce_equality_terms`: parameterized-type branch (`tp_value_cast_force` -> domcast, PT_ERRORmf2 -> error, CAST/host var copy -> copy), `else if (cast_arg2 != NULL)` -> cast, else copy | one reduction per found term |
| `OrderSkipOf` | `query_rewrite_select.c:qo_reduce_order_by` `is_const_col = PT_NAME_INFO_IS_FLAGED (col, PT_NAME_INFO_CONSTANT)`; the flag is set only by `pt_lambda_with_arg (..., dont_replace)` in the substitution | code fact (`qo_is_constant_order_expr` comment) |
| `FkMatchOf` | `query_rewrite_select.c:qo_check_fk_ref_pk_in_child_spec`: `pt_str_compare` of the printed parent and child constants | a substitution cast prints `cast(... as T)`, the parent prints the literal |
| `KeyOf` | `qo_cast_compare_const` clears `PT_EXPR_INFO_CAST_SHOULD_FOLD`, sets `auto_param_cast_arg`; `qo_auto_parameterize_const` makes the CAST's literal a host var at an arg2 position (attr on the left) | the key is the printed rewritten statement |
| `DtSubst` (trace) | the derived-table path's `qo_can_substitute_compare_const (parser, arg2, col)`, no exactness gate | develop gate kept; the alias and its select-list constant share the type in every recorded run |

## Fault table

| Fault | Answer |
|---|---|
| OOM | `qo_cast_compare_const` returns NULL -> the term is left as it is (`cast_arg2 == NULL` branch; a derived table's term as its copy); not modeled, not traced (no injection); code read: no node is half-linked, the copy added above stays a plain equality |
| error return | the domain path's PT_ERRORmf2 is form `error` (A3) |
| interrupt, lock, latch, crash, DML, vacuum, checkpoint, HA, nested statement | not applicable: compile-time parse-tree rewrite on the client |
| plan reuse across bind types | environment: a host var position's plan is recompiled for another bind type (r1, runtime: the same PREPARE gives skip / no skip per bind, `binds` trace) |
| plan reuse across literals | C9 (modeled); runtime: 16777217 -> 16777219 -> 16777217 on one session give ids 1, 5, 1 on head (smoke S6h) |
| A3 | a NUMERIC column with a literal its domain cannot hold fails to compile ("Cannot coerce 1e20 to type numeric"); develop the same (smoke S6g); grill r2 Q4: not posted, report only. Witness `numeric-error`. |
| A4 | integer-family copies may change an overflow error on a row the equality already rejects; PR body accepts the family as one type |
| A5 | a literal the column type cannot hold (overflow) matches no row; C6b excludes it |

## Mutants (ReduceSubst)

| cfg | Changes | Rejected by |
|---|---|---|
| mutant-merge-base | merge-base: copy whenever the r1 base decision says exact | C5' (JIRA Q6/Q7/Q8; smoke S6b, S6c) |
| mutant-no-cast | copy instead of the cast | C5' |
| mutant-no-exact-gate | substitute without the exactness test | C5' |
| mutant-no-castable | cast a literal that overflows | C8 |
| mutant-cast-nonliteral | cast a non-literal of another type | C8 |
| mutant-no-discrete | integer family not one type | C11 |
| mutant-no-rulecast | ignore `rule_cast` | C11b |
| mutant-refuse-literal | no substitution for a literal of another type | C12 |
| mutant-fold | fold the cast (keep CAST_SHOULD_FOLD) | C9a |
| mutant-no-autoparam | no `auto_param_cast_arg` | C9b |
| mutant-skip-always | drop the ORDER BY item always | C6a |
| mutant-fk-strip | FK matcher strips any substitution cast | C7_FkNeverRounded |
| mutant-stuck | the decision never returns | ReachesDone |

ExactCompare keeps its r1 mutants (merge-base, float-as-double, no-flt-guard, ignore-domain, untyped-exact, bigint-15, no-dt-numeric-zero, string-inexact, default-inexact, stuck); r1's `mutant-head-float-expr` and `fix-float-expr` were removed with C5.

## Witnesses

ReduceSubst: float-int-cast, int-double-cast, int-cast-num-none, numeric-domcast, host-of-type-copy, overflow-none, order-lost (H2), fk-lost (H3), numeric-error (A3), arg2-share. ExactCompare: r1's 8.

## Dead expressions

Mutant-only branches (each guarded by `Mutant = ...`); `ExactBase`, `BaseForm`, `BaseFkMatch` evaluated in every state through C7 and C9b. The `fix` branches of CanSub, ParamForm, FkMatchOf, OrderSkipOf run only in `fix-keep-skip-fk` and `apalache-fix`.

## Counterexamples

| Where | Class |
|---|---|
| ReduceSubst, claim-c6b (first version): `attr = smallint, vnode = value, vtype = numeric, vval = overflow` | the literal cannot be held by the column (`s = 70000.0`), no row matches: assumption A5, C6b restated |
| claim-c6b: `attr = smallint, vnode = param, vtype = numeric, exact, form = none, orderskip = FALSE` | hole H2: every step maps to code (`qo_can_substitute_compare_const` refuses a non-literal of another type; the column ORDER BY reads only PT_NAME_INFO_CONSTANT) |
| main, claim-c7, scale: `attr = smallint, vnode = value, vtype = numeric, vval = exact, form = cast, fkmatch = FALSE` (develop: copy, match) | hole H3: maps to code (cast substitution, printed-string FK match) |
| fix cfg, first version: NUMERIC column = CAST over a SMALLINT literal kept FK at develop, lost in the first fix | model error in the candidate fix (it covered a CAST over a literal for non-NUMERIC columns only); fixed in the fix branches |
| ReduceSubstTrace lits, first recording: refused at the Form error after `n = 1e20` | instrumentation error: the logger classified the value against the default NUMERIC domain, the code casts to NUMERIC(10,2); logger fixed (column domain for parameterized types), runs re-recorded |

## Holes

| Id | Code cfgs failing | Trace | Runtime reproduction | Candidate fix |
|---|---|---|---|---|
| H2 | main (shadowed by H3), claim-c6b, apalache-indinv | `binds`: FLOAT column bound 7e0 (`dom=double`) and '7' (`rulecast exptype=double`), INT column bound 7e0, NUMERIC(10,2) bound INT: `exact=1 cansub=0`, then `OrderCol skip=0`; `lits`: NUMERIC(15,0) = `cast(... as double)` `exact=1 cansub=0`, `OrderCol skip=0` | head CS optdebug: `f = ? order by f` bound 7e0 and '7', `i = ? order by i` bound 7e0 -> `SORT (order by)`, develop no sort (smoke S4); `n = cast(999999999999998 as double) order by n` -> Sort, develop skip (S5a); CI 47051797108 sql/sql_by_cci NOK cbrd_26353; release SA 100k rows x10: develop 12.29G vs head 13.77G instructions:u | `fix-keep-skip-fk`: drop the ORDER BY item whenever exact (jongmin-won's proposal) |
| H3 | main, claim-c7, scale-allprec, apalache-indinv | `lits`: `p.a = 7` -> `Fk child=plain match=1`; `p.a = 7.0` -> `Form cast`, `Fk child=cast match=0`; `p.a = cast(7 as numeric(1,0))` -> `cansub=0`, no child predicate | head CS optdebug: `p.a = 7.0` and `p.a = cast(7 as numeric(1,0))` keep the join to t_parent (NL), develop reads t_child only (smoke S5b, S5d); CI NOK cbrd_24843_2 (case 7); release SA x10: develop 1.338G vs head 1.597G (7.0), 1.340G vs 1.577G (CAST), base `select 1` 1.311G | `fix-keep-skip-fk`: substitute a CAST over a literal like a literal, and match a child cast or domain cast of a value the column keeps by value |

## Bounds and limits

- TLC: `Precs = {0,1,5,6,7,10,15,16,38}` (main, mutants, witnesses, claims); scale `0..38` (ReduceSubst.scale-allprec, held, ExactCompare.scale-allprec).
- Apalache: ReduceSubst `apalache-held` (IndInv without C6b, C7_FkKept) and `apalache-fix` (IndInv under the fix) inductive for every FltDig < IntDig <= DblDig < BigDig < MaxNum; `apalache-indinv` fails on H2/H3 (code cfg of confirmed holes). ExactCompare `apalache-indinv` passes.
- Values are classes: `vval` (exact / rounds / overflow), `sameprint`, `domsame`, `pos` are free inputs; the FK matcher's printed strings are modeled as "a copy prints the same, a cast never does".
- Not traced: vnode `param` (session variables reach the rewriter as an EVALUATE_VARIABLE expression, no event in any run), OOM.

## Result

- 2026-12-05, toolchain `/nix/store/mcnrlar201f0kiwhaz2d8pfxhbl6h3zb-tla-tools`: `RESULT: FAILED (5)`, run dir `.git_ignored_dir/scratch/tla/exact-compare-20261205-165949-3769545`. Failing, each a code cfg of a confirmed hole with runtime reproduction: ReduceSubst (C7_FkKept, H3), ReduceSubst.claim-c6b (H2), ReduceSubst.claim-c7 (H3), ReduceSubst.scale-allprec (H3), ReduceSubst.apalache-indinv (IndInv: H2/H3). Passing 63: ReduceSubst 13 mutants, 10 witnesses, fix-keep-skip-fk, held (scale 0..38), liveness, apalache-held, apalache-fix; ExactCompare main, scale, liveness, apalache-indinv, 10 mutants, 8 witnesses; traces 13.
- TLC: ReduceSubst main 29264 states depth 2, scale 84464, fix 87600/58400.
- TLAPS: 요청 없음.
- Trace validation: instrumented optdebug build of `ae6d98d4d9` (worktree `pr8855-instr`, additive-only diff: 250 lines, 0 removed; events Decide, Subst, DtSubst, Form, OrderCol, Fk), `libcubridcs.so.11.5` sha256 `61792e941de4c4fc4de00f23a7f10bedcfb5f33b144d3faed83ebafbd175e102`, `libcubridsa.so.11.5` `21cecffcc4b10021d5be83c5e24c980d710cfb9fd494168e6cd62e84819697cd`, CS mode port 1713. Accepted: ReduceSubstTrace lits (46 events), binds (20), dt (12); ExactCompareTrace literals (25 Decide), binds (11), dt (3). Refused (one field flipped each): cast-as-copy, bind-skip, fk-cast-match, overflow-cansub; int-float-exact, int-double-bind-inexact, float-expr-inexact.
- spec sha256: `98d089f1...` ExactCompare.tla, `82f5c122...` ExactCompareTrace.tla, `ac12df5e...` ExactCompareTraceData.tla, `3749cc9b...` ReduceSubst.tla, `5911efe8...` ReduceSubstTrace.tla, `d0c483cd...` ReduceSubstTraceData.tla.

## Round 1 record (head ec6a16d5fc)

- 2026-12-02 `RESULT: FAILED (3)` (run `exact-compare-20261202-172421-945786`): C5 on the exact decision (hole H1, FLOAT/DOUBLE column `f = 16777217 and f <> 16777216` 1 row). Before C5: `RESULT: OK` 27/27 (run `exact-compare-20261202-171857-916254`). Trace logs of that build: `traces/literals.log`, `binds.log`, `floatexpr.log`, `reject_*.log` (libcubridsa `3a955587...`), superseded by the `r2_*` logs.
- H1 is fixed at round 2 in the substitution (cast to the column type), not in the decision; C5 is restated as C5' (ReduceSubst) and passes on head; merge-base fails it (mutant-merge-base).
