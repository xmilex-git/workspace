# ShareGroupSettle

Formal model of `CUBRID/cubrid#8440` (`14b4f25b52052a4e52110d383a293959e854aa8b`, `[CBRD-27351] Share one materialization when the same view is referenced multiple times in a query`).

## Refinement Mapping
| Spec variable / action | Source location (`14b4f25b52`) | Meaning |
|---|---|---|
| `Collect` | `src/parser/view_transform.c:17162` (`mq_share_view_refs`) | Collects view refs outside correlated subqueries into `PT_SHARE_GROUP`, computing `groupAttrs` (`group->attrs`) |
| `RewriteDerived(m)` / `RewriteMerged(m)` | `src/parser/view_transform.c:6449,9982,17254` | Expands member as derived table (`as_attr_list` = `PT_VALUE(1)` if `groupAttrs = {}`) or merges/drops it |
| `SettlePreOpt` | `src/parser/view_transform.c:10038,17521` | First `mq_share_settle_groups` pass after local translation, before optimizer pushdown |
| `PushPred(m)` | `src/optimizer/rewriter/query_rewrite_select.c:127-131` | `mq_copypush_sargable_terms` pushes predicate into `m`, marking `spec->info.spec.share_pushed = true` |
| `SubqSettle` | `src/query/execute_statement.c:4082,16525,16969` | `do_check_subquery_cache -> do_prepare_subquery` runs `mq_share_settle_groups(subq)` independently (buggy in `14b4f25b52`; skipped in `"none"`) |
| `SettleMain` | `src/query/execute_statement.c:16525`, `src/parser/xasl_generation.c:29543` | Main-query `mq_share_settle_groups`, `mq_share_kept_pre`, `mq_share_restore_pre`, `mq_share_narrow_cols`, `mq_share_mark_pre` |
| `GenAndCheck` | `src/parser/xasl_generation.c:29279,29322`, `src/query/fetch.c:2230` | `pt_generate_shared_view_body(donor)` shares XASL across active members; consumers read positional slots |

## Claim
| ID | Formula | Source |
|---|---|---|
| C1 | `NoSlotMismatch` | `view_transform.c:17350,17521`, `execute_statement.c:4082,16525`, `fetch.c:2230` |
| C2 | `NoSentinelCorrupt` | `view_transform.c:1683,2674,17244,17396` |
| C3 | `DropClean` | `view_transform.c:17275,17504` |
| C4 | `DroppedRestoresOwn` | `view_transform.c:17475` |

## Mutants
| Mutant | CFG | Expected Violation | Killed Claim |
|---|---|---|---|
| `qcache_subq` | `ShareGroupSettle.mutant-qcache-subq.cfg` | `NoSlotMismatch` | C1 |
| `sentinel_narrow` | `ShareGroupSettle.mutant-sentinel-narrow.cfg` | `NoSentinelCorrupt` | C2 |
| `no_clear_flag` | `ShareGroupSettle.mutant-no-clear-flag.cfg` | `DropClean` | C3 |
| `no_narrow_drop` | `ShareGroupSettle.mutant-no-narrow-drop.cfg` | `DroppedRestoresOwn` | C4 |

## Dead expressions
In `Mutant = "none"`, `SubqSettle` skips calling `ApplySettle` because `do_check_cte_or_system_class_spec` skips `/*+ QUERY_CACHE */` subqueries carrying `share_group # NULL`. TLC reports 0 coverage for that mutant-only `ApplySettle` call site in `.fix` and `.scale-4m` (all of those lines fire in `ShareGroupSettle.mutant-qcache-subq` and `ShareGroupSettle.cfg`):
- `ShareGroupSettle.tla:114` `ShareGroupSettle.tla:115` `ShareGroupSettle.tla:116` `ShareGroupSettle.tla:117` `ShareGroupSettle.tla:120` `ShareGroupSettle.tla:123` `ShareGroupSettle.tla:125` `ShareGroupSettle.tla:126` `ShareGroupSettle.tla:127` `ShareGroupSettle.tla:129` `ShareGroupSettle.tla:133` `ShareGroupSettle.tla:137` `ShareGroupSettle.tla:138`

## Trace validation
Traces recorded from an additive-only (`0` deleted lines) instrumented build of `14b4f25b52` (`traces/{ok,f1,f3}.log`) via `CUBRID_TLA_TRACE`, converted with `tools/tla/trace2tla`:
- `OkTrace` (`ShareGroupSettleTrace.witness-trace-ok.cfg`): 3-member query with predicate pushdown dropping `m3` (`3 -> 2`); accepted under `Mutant = "none"`.
- `F1Trace` (`ShareGroupSettleTrace.witness-trace-f1.cfg`): 3-member `/*+ QUERY_CACHE */` subquery triggering `SubqSettle(3) -> SubqSettle(2) -> Settle(3)` before `cub_server` `SIGABRT` at `fetch.c:2230`; accepted under `Mutant = "head"`.
- `F3Trace` (`ShareGroupSettleTrace.witness-trace-f3.cfg`): 2-member `COUNT(*)` query on `ORDER BY` view emitting `Collect(nm=2, sentinel=1) -> Settle(nm=2, bad=1)` before `csql` `SIGABRT` at `view_transform.c:2674`; accepted under `Mutant = "head"`.
- `BadOrderTrace` (`ShareGroupSettleTrace.reject-gen-before-settle.cfg`): corrupted trace firing `SubqSettle(bad=1)` directly after `Collect` under `Mutant = "none"`; rejected as expected.
