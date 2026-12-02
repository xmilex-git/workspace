# CastNullFold — Keep typed NULL for `CAST(NULL AS T)` across constant folding and type checking

Models `src/parser/type_checking.c` (`#8762`, CBRD-28221) across CUBRID's multi-pass parser pipeline: bottom-up child folding (`PreFoldChild`), semantic expression definition (`TypeCheck` / `ReTypeCheck`), constant folding (`FoldChild`, `FoldParent`), and compile-time expression evaluation (`pt_evaluate_db_value_expr`).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | User `CAST(NULL AS T)` (`castDepth > 0`, `~shouldFold`) is preserved as a typed `PT_CAST` expression (`typed_cast`) across all typing/folding passes rather than folded to untyped `NULL`. | PR #8762 (`type_checking.c:19517`), CBRD-28221 |
| C2 | Parser-inserted foldable casts (`shouldFold = TRUE`) continue to fold into `PT_VALUE` `NULL` (`null_val`). | PR #8762 (`type_checking.c:19509,19517`) |
| C3 | Logical predicates (`eq`, `is_null`) still fold `CAST(NULL AS T)` (any nesting depth) to constant `NULL`/`FALSE`, and subquery range predicates (`in_subq`) still defer to runtime (`deferred_subq`). | PR #8762 (`pt_is_null_fold_operand`, `type_checking.c:19500-19529`) |
| C4 | `UUID(CAST(NULL AS T))` (any nesting depth) is rejected at compile time in type checking (`uuid_error`). | PR #8762 (`pt_is_null_or_cast_of_null`, `type_checking.c:6292`) |
| C5 | Non-logical operators (`coalesce`, `arith`) do not treat kept `CAST(NULL AS T)` (`typed_cast`) as a foldable untyped `NULL` (`kept_runtime`). | PR #8762 (`expr->type_enum == PT_TYPE_LOGICAL` guard at `type_checking.c:6181`) |
| C6 | `<=>` (`PT_NULLSAFE_EQ`) folds only when the child collapsed to `PT_VALUE` (`null_val`) and leaves kept `CAST(NULL AS T)` (`typed_cast`) for runtime evaluation (`kept_runtime`). | Runtime finding (`pt_evaluate_db_value_expr`, `type_checking.c:17985`) |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `PreFoldChild` | `pt_fold_const_expr` (`src/parser/type_checking.c:19507-19517`) invoked from bottom-up child semantic passes (`pt_semantic_type`, `pt_eval_type_pre`) | Single parser pass evaluates leaf `PT_CAST` before enclosing parent types are checked |
| `TypeCheck` (`uuid` error) | `pt_apply_expressions_definition` (`src/parser/type_checking.c:6292-6296`) | Single semantic-check guard calling `pt_is_null_or_cast_of_null(arg1)` |
| `TypeCheck` (pass) | `pt_apply_expressions_definition` (`src/parser/type_checking.c:6389`) | Expression signature resolves normally before constant folding |
| `ReTypeCheck` | `pt_semantic_type_term_in_place` (`src/optimizer/rewriter/query_rewrite_term.c:2784`) / second compilation pass | Re-walks non-folded predicates (`in_subq`, `nullsafe_eq`, `arith`) and keeps C1–C6 idempotent |
| `FoldChild` | `pt_fold_const_expr` (`src/parser/type_checking.c:19507-19517`, `op == PT_CAST`) | Bottom-up AST walk visits each `PT_CAST` layer (`1..castDepth`) sequentially |
| `FoldParent` (`in_subq`) | `pt_fold_const_expr` (`src/parser/type_checking.c:19500-19506`) | Single range+subquery branch defers evaluation to runtime |
| `FoldParent` (`eq`, `is_null`, `arith`, `coalesce`) | `pt_fold_const_expr` (`src/parser/type_checking.c:19507-19567`) | Guard evaluation plus `pt_evaluate_db_value_expr` in parser thread |
| `FoldParent` (`nullsafe_eq`) | `pt_fold_const_expr` -> `pt_evaluate_db_value_expr` (`src/parser/type_checking.c:17984-17988`) | Evaluates iff `o1`/`o2` are `PT_VALUE`; returns `0` (`kept_runtime`) for `PT_EXPR` |

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | Type bounds, pass count, and zero-depth `!shouldFold` invariant | — |
| `TypedNullPreserved` | invariant | User `CAST(NULL AS T)` stays `typed_cast` across all passes | C1 |
| `ParserCastFolds` | invariant | `CAST_SHOULD_FOLD` casts become `null_val` | C2 |
| `LogicalPredAndSubq` | invariant | `eq`/`is_null` fold to constant; `in_subq` defers to runtime | C3 |
| `UuidRejectsNull` | invariant | `UUID` over NULL / nested `CAST(NULL)` fails at compile time | C4 |
| `NonLogicalKeepsTypedNull` | invariant | `coalesce`/`arith` keep `typed_cast` un-folded | C5 |
| `NullSafeEqMatchesNodeKind` | invariant | `<=>` folds iff operand collapsed to `PT_VALUE` | C6 |
| `ReachesDone` | liveness (`WF_vars(Step)`) | Every expression finishes pipeline | — |
| `IndInv` | inductive invariant | Implies `TypeOK` and C1..C6; Apalache checked (`MaxCastDepth \in 1..5`, `MaxPasses \in 1..3`) | C1..C6 |

## Fault model

| Aspect | Modeled as |
|---|---|
| Arbitrary nesting | Non-deterministic `castDepth \in 0..MaxCastDepth` in `Init` |
| Parser vs user cast | Non-deterministic `shouldFold \in BOOLEAN` for `castDepth > 0` |
| Multi-pass compilation | Up to 4 `PreFoldChild` steps + up to `MaxPasses` `ReTypeCheck` re-walks |
| Enclosing expression context | Non-deterministic `parentOp \in ParentOps` |
| Non-NULL literals / hostvars | Out of scope: PR #8762 only alters NULL/CAST(NULL) handling |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `CastNullFold.mutant-base.cfg` | `Mutant = "base"` (old pre-PR folding of all `CAST(NULL)`) | `TypedNullPreserved` violated | C1 |
| `CastNullFold.mutant-never-fold-cast.cfg` | `Mutant = "never_fold_cast"` (ignore `CAST_SHOULD_FOLD`) | `ParserCastFolds` violated | C2 |
| `CastNullFold.mutant-no-logical-null-fold.cfg` | `Mutant = "no_logical_null_fold"` (drop `pt_is_null_fold_operand` logical branch) | `LogicalPredAndSubq` violated | C3 |
| `CastNullFold.mutant-no-nested-cast.cfg` | `Mutant = "no_nested_cast"` (check depth <= 1 instead of loop) | `LogicalPredAndSubq` violated | C3, C4 |
| `CastNullFold.mutant-fold-subq.cfg` | `Mutant = "fold_subq"` (drop subquery defer guard) | `LogicalPredAndSubq` violated | C3 |
| `CastNullFold.mutant-uuid-old-check.cfg` | `Mutant = "uuid_old_check"` (reject only raw `NULL` in `PT_UUID`) | `UuidRejectsNull` violated | C4 |
| `CastNullFold.mutant-drop-logical-guard.cfg` | `Mutant = "drop_logical_guard"` (drop `PT_TYPE_LOGICAL` guard in `pt_is_null_fold_operand`) | `NonLogicalKeepsTypedNull` violated | C5 |
| `CastNullFold.mutant-nullsafe-fold.cfg` | `Mutant = "nullsafe_always_fold"` (fold `<=>` for kept `CAST(NULL)`) | `NullSafeEqMatchesNodeKind` violated | C6 |

## Witnesses

| cfg | Reached state |
|---|---|
| `CastNullFold.witness-kept-typed-null.cfg` | Depth-2 user `CAST(CAST(NULL))` preserved as `typed_cast` |
| `CastNullFold.witness-folded-parser-cast.cfg` | Parser `CAST_SHOULD_FOLD` collapses to `null_val` |
| `CastNullFold.witness-pred-folded.cfg` | `eq` over nested user `CAST(CAST(NULL))` folds at compile time |
| `CastNullFold.witness-defer-subq.cfg` | `in_subq` over user `CAST(NULL)` defers to runtime |
| `CastNullFold.witness-uuid-error.cfg` | `UUID` over nested `CAST(CAST(NULL))` rejected at `TypeCheck` |
| `CastNullFold.witness-nullsafe-runtime.cfg` | `<=>` over user `CAST(NULL)` stays `kept_runtime` |
| `CastNullFoldTrace.witness-trace-*.cfg` | 7 real `libcubridcs.so` traces (`pred_eq`, `pred_is_null`, `subq_defer`, `uuid_err`, `nullsafe_kept`, `arith_kept`, `raw_null_eq`) accepted |
| `CastNullFoldTrace.reject-*.cfg` | 2 corrupted traces (`reject_fold_user_cast`, `reject_fold_subq`) refused by trace spec |

## Dead expressions (pass cfg)

| Line | Why never evaluated |
|---|---|
| `CastNullFold.tla:45` | `Mutant = "no_nested_cast"` branch only |
| `CastNullFold.tla:52` | `Mutant = "no_logical_null_fold"` branch only |
| `CastNullFold.tla:54` | `Mutant = "drop_logical_guard"` branch only |
| `CastNullFold.tla:59` | `Mutant = "uuid_old_check"` branch only |
| `CastNullFold.tla:136` | `in_subq` folding branch reached only under `fold_subq` / `no_logical_null_fold` / `no_nested_cast` |
| `CastNullFold.tla:139` | `Mutant = "nullsafe_always_fold"` branch only |
| `CastNullFold.tla:140` | `Mutant = "nullsafe_always_fold"` branch only |
| `CastNullFold.tla:141` | `Mutant = "nullsafe_always_fold"` branch only |
| `CastNullFold.tla:148` | `eq`/`is_null` `kept_runtime` branch reached only under `no_logical_null_fold` / `no_nested_cast` |
| `CastNullFold.tla:154` | `uuid` in `FoldParent` reached only under `uuid_old_check` / `no_nested_cast` (real fix rejects in `TypeCheck`) |

## Bounds and limits

- TLC checks `MaxCastDepth = 2, MaxPasses = 2` (pass/mutants/witnesses/traces) and `MaxCastDepth = 3, MaxPasses = 2` (scale).
- Apalache checks `IndInv` symbolically over `MaxCastDepth \in 1..5`, `MaxPasses \in 1..3`.
- Captured `libcubridcs.so` traces exercise `shouldFold = FALSE` (depths 1, 2) and bare `NULL` (`castDepth = 0`); `shouldFold = TRUE` (`PT_EXPR_INFO_CAST_SHOULD_FOLD`) is checked by TLC and Apalache in `CastNullFold.tla`.

## Result

- 2026-11-26, toolchain `/nix/store/mcnrlar201f0kiwhaz2d8pfxhbl6h3zb-tla-tools`: `RESULT: OK` (26/26 configs).
- TLC: pass (`MaxCastDepth=2, MaxPasses=2`) 1097/878 states (depth 13, 2s); scale (`MaxCastDepth=3, MaxPasses=2`) 1767/1443 states (depth 15, 1s); 8/8 mutants rejected (`base`, `never-fold-cast`, `no-logical-null-fold`, `no-nested-cast`, `fold-subq`, `uuid-old-check`, `drop-logical-guard`, `nullsafe-fold`); 6/6 model witnesses reached; 7/7 real `libcubridcs.so` traces accepted (`pred_eq`, `pred_is_null`, `subq_defer`, `uuid_err`, `nullsafe_kept`, `arith_kept`, `raw_null_eq`); 2/2 corrupted traces refused (`reject-fold-user-cast`, `reject-fold-subq`).
- Apalache: `CastNullFold.apalache-indinv` (`--cinit=CInit --length=1`, `MaxCastDepth \in 1..5`, `MaxPasses \in 1..3`) `PASS` (6s).
- Instrumented binary (`pr8762-instr`, additive-only diff over `2f83ed7e49c22275c842263e1312d25857554ae0`):
  - `libcubridcs.so.11.5` sha256 `cef48554875a698a20f5719842aa557d5cb33d59d8ed9f0809f1f5412d74900b`
  - `libcubrid.so.11.5` sha256 `8331bd59eb58de380f64851f87e64e92a167eb5d949bc7b2a86c85a4dabdc535`
