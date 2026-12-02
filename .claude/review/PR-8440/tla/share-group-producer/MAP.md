# ShareGroupProducer

Formal model of `CUBRID/cubrid#8440` (`aa5caea89065a0823498a26be4dfeee7d5464926`, `[CBRD-27351] Share one materialization when the same view is referenced multiple times in a query`, post-translation redesign commits `98277d3397`..`aa5caea890`).

## Claim and sources

| Claim | Kind | Sentence | Source |
|---|---|---|---|
| C1 | safety | Every analytic function's `PARTITION BY`/`ORDER BY` positional sort key in the producer points to the exact source column it pointed to in its originating member (`NoAnalyticKeyShift`). | `src/parser/view_transform.c:18179,18373,18438,17499,17522`; PR #8440 `aa5caea890`; CBRD-27351 AC "결과 불변" |
| C2 | safety | `mq_share_text ()` compares only non-select-list clauses and the `ORDER BY` key expression itself, never leaking `PT_HOST_VAR`s from the dropped tail of `select.list` (`NoDroppedTailLeak`). | `src/parser/view_transform.c:17927,17997`; PR #8440 body "파생 테이블을 select list 를 빼고 출력해 비교" |
| C3 | safety | `pt_share_collect_groups ()` / `pt_make_share_producers ()` / `pt_free_share_producers ()` / `pt_share_release_groups ()` always release `collection`, free `producer`/`producer_cols`, and clear `share_group` + `shared_view_body` on dissolved 1-member groups (`CollectionCleanAfterGen`). | `src/parser/xasl_generation.c:29536-29715`; `src/query/execute_statement.c:16351-16397` |
| C4 | safety | Every active member reads its named column from `producer_cols` (or col 0 for `COUNT-star` sentinel) only after its producer `CTE_PROC` has reached `XASL_SUCCESS` (`ReaderMatchesProducerAfterRun`). | `src/parser/xasl_generation.c:7546,18441`; `src/query/query_executor.c:12133` (`ACCESS_SPEC_FLAG_SHARED_VIEW_READER`) |

## Refinement map

| Action | Code site (`aa5caea890`) | Protection | One step because |
|---|---|---|---|
| `DropListsAndText` | `src/parser/view_transform.c:17901-18009` (`mq_share_text_drop_lists`, `mq_share_text`) | single-threaded parser context (`PARSER_CONTEXT`) | operates on a private copy of each member's derived table inside `mq_share_view_results ()` |
| `GroupDecide` | `src/parser/view_transform.c:18469-18621` (`mq_share_view_results`) | single-threaded parser context | runs once at the end of `mq_translate_helper ()`, marking `share_group`, `shared_view_body`, `has_share_groups` |
| `AppendShareKey` | `src/query/execute_statement.c:16351-16397` (`do_append_share_key`) | single-threaded parser context | calls `pt_share_collect_groups(POSITIONS)` and `pt_share_release_groups` before returning |
| `CollectForGen` | `src/parser/xasl_generation.c:29536-29615` (`pt_share_collect_groups(SPECS)`) | single-threaded parser context | walks the statement tree (after optional `pt_fold_union` on bound copy) into `PT_SHARE_COLLECTION` |
| `MakeOrDissolveProducer` | `src/parser/xasl_generation.c:29648-29689` (`pt_make_share_producers`), `src/parser/view_transform.c:18269-18460` (`mq_share_make_producer`) | single-threaded parser context | dissolves `n_collected < 2` or builds `producer` + `producer_cols` and updates analytic sort positions |
| `RunAndOpenReaders` | `src/parser/xasl_generation.c:7546,18441` (`pt_share_producer_pos`, `pt_set_aptr`), `src/query/query_executor.c:12133` (`qexec_open_scan`) | leader executes `aptr_list` CTEs before opening scans | `CTE_PROC` at front of `xasl->aptr_list` runs before member list scans open |
| `FreeAndRelease` | `src/parser/xasl_generation.c:29698-29715` (`pt_free_share_producers`, `pt_share_release_groups`) | single-threaded parser context | unconditionally frees `producer`/`producer_cols` and clears `group->collection` even on error |

## Fault table

| Fault | Modeled | Reason / Where |
|---|---|---|
| error return | yes | `FreeAndRelease` runs unconditionally after `pt_make_share_producers` even on error (`xasl_generation.c:30147`); `MakeOrDissolveProducer` records analytic out-of-range/shift fault |
| `pt_fold_union` arm drop | yes | `foldDrop[m]` drops members before `CollectForGen`, triggering 1-member dissolve (`witness-dissolved-single`) |
| OOM | not modeled | `parser_alloc` OOM sets `collection->failed = true` and `FreeAndRelease` still releases `collection` (`xasl_generation.c:29580,29715`) |
| interrupt / cancel, lock timeout, page latch, crash, concurrent DML, vacuum, checkpoint, HA, nested SP | not applicable | compile-time parse-tree grouping and XASL producer generation are thread-local to one `PARSER_CONTEXT`; parallel worker CTE sharing is verified separately in `px-scan-cte-clone/` |

## Mutants

| Mutant | CFG | Removes / Injects | Rejected by |
|---|---|---|---|
| `head` | `ShareGroupProducer.cfg` | exact `aa5caea890` behavior (`expect: pass`, P9) | fails on `NoAnalyticKeyShift` / `NoDroppedTailLeak` (confirmed PR head holes) |
| `obj_analytic` | `ShareGroupProducer.mutant-obj-analytic.cfg` | `type_enum != PT_TYPE_OBJECT` off-by-one (`view_transform.c:18179,17499`) | `NoAnalyticKeyShift` (C1) |
| `orderby_tail` | `ShareGroupProducer.mutant-orderby-tail.cfg` | dangling `item->next` in `mq_share_text_drop_lists` (`view_transform.c:17927`) | `NoDroppedTailLeak` (C2) |
| `no_release` | `ShareGroupProducer.mutant-no-release.cfg` | omits `pt_share_release_groups ()` | `CollectionCleanAfterGen` (C3) |
| `no_dissolve` | `ShareGroupProducer.mutant-no-dissolve.cfg` | omits clearing `shared_view_body` on 1-member dissolve | `CollectionCleanAfterGen` (C3) |
| `no_cte_first` | `ShareGroupProducer.mutant-no-cte-first.cfg` | omits running producer `CTE_PROC` before member scans | `ReaderMatchesProducerAfterRun` (C4) |
| `bad_pos_map` | `ShareGroupProducer.mutant-bad-pos-map.cfg` | omits adding non-first member columns to producer | `ReaderMatchesProducerAfterRun` (C4) |

## Witnesses

| Witness | CFG | Outcome |
|---|---|---|
| `shared-obj-analytic` | `ShareGroupProducer.witness-shared-obj-analytic.cfg` | shared producer with leading `PT_TYPE_OBJECT` column and analytic column succeeds cleanly under `"fix"` |
| `dissolved-single` | `ShareGroupProducer.witness-dissolved-single.cfg` | `pt_fold_union` drops a member leaving 1 surviving member, which dissolves cleanly |

## Bounds

- Main: `NM = 2` members, `NC = 2` columns.
- Scale: `NM = 3` members, `NC = 2` columns (`scale-3m`).
- Inductive: Apalache `apalache-ind` checks `IndInit /\ Next => IndInv'` for `NM = 3, NC = 2`, `Mutant = "fix"` (TLAPS 요청 없음).

## Dead expressions

- `ShareGroupProducer.tla:99`, `ShareGroupProducer.tla:100`, `ShareGroupProducer.tla:101` — mutant-only branch (`Cardinality(elig) < 2` in `GroupDecide`), exercised only when `tailLeaked = TRUE` under `Mutant \in {"head", "orderby_tail"}` (`ShareGroupProducer.mutant-orderby-tail.cfg` and `ShareGroupProducerTrace.witness-trace-f2.cfg`); unreachable under `Mutant = "fix"` where `NM >= 2` and `tailLeaked = FALSE`.

## Result

- Run dir: `.git_ignored_dir/scratch/tla/share-group-producer-20261130-034634-555760`
- Verdict: `RESULT: FAILED (1)` (`15/16 PASS`; only `ShareGroupProducer.cfg` (`Mutant="head"`, P9) fails on `NoDroppedTailLeak`, `4736/4736`, `depth=2`, confirming PR head defects F1/F2)
- Fix model: `ShareGroupProducer.fix` (`NM=2, NC=2`, `30420/27040`, `depth=8`, `2s`, `dead-expr-lines=99,100,101`), `ShareGroupProducer.scale-3m` (`NM=3, NC=2`, `1423656/1265472`, `depth=8`, `19s`), `ShareGroupProducer.apalache-ind` (`apalache`, `8s`, PASS)
- Mutants (6/6 PASS): `mutant-obj-analytic` (`NoAnalyticKeyShift`, `16990/16990`), `mutant-orderby-tail` (`NoDroppedTailLeak`, `4736/4736`), `mutant-no-release` (`CollectionCleanAfterGen`, `10144/10144`), `mutant-no-dissolve` (`CollectionCleanAfterGen`, `23665/23665`), `mutant-no-cte-first` (`ReaderMatchesProducerAfterRun`, `20294/20294`), `mutant-bad-pos-map` (`ReaderMatchesProducerAfterRun`, `20296/20296`)
- Witnesses (2/2 PASS): `witness-shared-obj-analytic` (`23724/23724`), `witness-dissolved-single` (`23664/23664`)
- Trace validation (4/4 PASS) against additive-only instrumented `aa5caea890` optdebug build (`CUBRID 11.5.0.3158-aa5caea`, `libcubridsa.so.11.5` sha256 `517eb0085b6a43d7518783b7015db210195a9043c18fa71438064d1e42c66100`, `libcubrid.so.11.5` sha256 `d5bebbfe0e2fc39e2a9b067ea99b1c8939c90fcdae5e6e3248aac1c6f5c5d029`):
  - `witness-trace-ok` (`traces/ok.log`, `5613/5613`, `depth=8`, `1s`)
  - `witness-trace-f1` (`traces/f1_obj_analytic.log`, `5711/5711`, `depth=8`, `2s`)
  - `witness-trace-f2` (`traces/f2_orderby_tail.log`, `7440/7440`, `depth=5`, `2s`)
  - `reject-bad-order` (`traces/bad_order.log`, `3380/3380`, `depth=1`, `1s`)
- Spec sha256: `ShareGroupProducer.tla` `9246c0015c3e1360adc45d740684539c24c67e9b82ce408275e49b989cd0f23d`, `ShareGroupProducerTrace.tla` `dc8b8dab93eef428fed6eb30975767f5f2f353f26f49bdf279c43e0d3046d05b`, `ShareGroupProducerTraceData.tla` `ed17b347a063ab45e418c084733f99224cd2c057ad81bde29713a49916b10526`
