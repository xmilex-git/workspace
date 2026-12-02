# CollectionDomain r2 — PR 8625 (CBRD-28066), head da38099a7

Second review round. The first round's model (head `cc1a69380`, H1 the table set of mixed columns) is
`../collection-domain/`; this directory states the head `da38099a7` (51c5b00a1 every table column, 594d76feb no element
domain for an open operand, da38099a7 the SUBSETEQ coercion of a NUMERIC literal).

Code: `src/parser/xasl_generation.c` (`pt_function_to_regu`, `pt_decide_collection_domain`, `pt_reader_domain`,
`domain_list_column_of`), `src/parser/type_checking.c` (`pt_coerce_node_collation` PT_VALUE),
`src/object/object_domain.c` (`tp_domain_find_set`, `tp_is_domain_cached`, `tp_domain_coll_flags_match`),
`src/query/stream_to_xasl.c` (load check), `src/query/query_opfunc.c` (`qdata_convert_table_to_set`). A decision
table: one compilation per statement, one load per plan.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A plan of a collection constructor whose elements carry a bind-dependent string loads (no `-1383`, no assert) | safety | JIRA Expected Result; PR body TO-BE |
| C2 | The server domain cache never hands a plan a collection domain whose element collation flags differ | safety | PR body 원인 2 |
| C3 | Every column of a table set reads back in its own type | equivalence | author's reply 2026-11-20 (51c5b00a1); first-round H1 |
| C4 | A constructor with a MAYBE or undecided operand lists no element domain, so every value keeps its own type (`SET{?, 1}` with 2.5 -> `{1, 2.5}`) | equivalence | author's reply 2026-11-20 (594d76feb); `StoreRight` covers C3 and C4 |
| C5 | A SUBSETEQ that applies a collation to a set holding a NUMERIC literal does not assert | safety | da38099a7 commit, author's reply |

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `ParseEls` | the set's data type made by type checking (`pt_add_type_to_set`), MAYBE left out | client, one compilation |
| `AnyOpen` | `pt_decide_collection_domain`: `undecided` = an argument of type `PT_TYPE_MAYBE` (a table set: a select list item) or an operand / column domain undecided | |
| `LitEls` / `TableEls` | the same function: open -> no element domain (`tp_domain_construct (..., NULL)`); a decided domain stays; otherwise every operand's (a table set: `domain_list_column_of (subquery, pos)` for every column) decided domain, duplicates left out | |
| `InnerLoads` | a nested constructor decided before its parent (`pt_function_to_regu` recursion) | |
| `ReaderLoads` | `pt_reader_domain` collection branch | |
| `CacheGivesOther` | `tp_domain_find_set` with `tp_domain_coll_flags_match` per element (SEQUENCE in order, SET / MULTISET paired in any order); `tp_is_domain_cached` | server, one lookup |
| `StoredRight` | a value whose type is among the element domains, or a set with none, reads back as itself (`qdata_convert_table_to_set`, the literal set build) | |
| `CoerceOk` | `pt_coerce_node_collation` PT_VALUE: a value without a collation and not a collection returns as it is | |
| `Run` | compile, `stx_map_stream_to_xasl` load check, execute | |

Functions of the delta (cc1a69380..da38099a7): `pt_decide_collection_domain` (`AnyOpen`, `LitEls`, `TableEls`; its new
callers' argument `function` from `pt_function_to_regu`), `pt_coerce_node_collation` (`CoerceOk`).

## Fault model

| Fault | Modeled as |
|---|---|
| error return / OOM | `tp_domain_copy` / `tp_domain_construct` failure -> `PT_INTERNAL_ERROR`; not modeled (the statement fails) |
| concurrency, lock, latch, crash, DML, vacuum, checkpoint, HA, nested statement | not applicable |
| another plan's cache entry | `cached` in {none, same, other} |

## Properties

`AllLoad` (C1), `CacheFlags` (C2), `StoreRight` (C3, C4), `NoAssert` (C5), `IndInv`.

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base: the parse tree domain as it is | `AllLoad` | C1 |
| `mutant-merge-base-cache` | merge-base `tp_domain_find_set` without flags | `CacheFlags` | C2 |
| `mutant-merge-base-store` | merge-base: `SET{?, 1}` with 2.5 read as INTEGER | `StoreRight` | C4 |
| `mutant-merge-base-assert` | merge-base coercion | `NoAssert` | C5 |
| `mutant-prev-head` | cc1a69380: a table set keeps its first column only | `StoreRight` | C3 |
| `mutant-no-maybe-rule` | 51c5b00a1 alone: a MAYBE operand left out | `StoreRight` | C4 |
| `mutant-no-nested` | a nested constructor not decided | `AllLoad` | C1 |
| `mutant-no-reader` | `pt_reader_domain` without the collection branch | `AllLoad` | C1 |
| `mutant-keep-undecided` | an open operand kept in the element list | `AllLoad` | C1 |
| `mutant-cache-top-only` | the CBRD-27016 one-level compare | `CacheFlags` | C2 |
| `mutant-coerce-numeric` | da38099a7 reverted | `NoAssert` | C5 |

## Witnesses

`witness-rebuilt` (an element list rebuilt), `witness-emptied` (no element domain), `witness-hitsame` (a same-flag
cache entry shared).

## Dead expressions

None reported.

## Bounds

Operand classes int, str, nvl, bind; one or two operands (scale three); kinds lit, table, row; reader on/off; cache
entry none / same / other; bind value INTEGER, string or NUMERIC; SUBSETEQ coercion of none / a string / a NUMERIC
literal. Apalache: `CInit` (two shapes), one step.

## Trace validation

Instrumented build: `da38099a7` + `TLATRACE` (scratch worktree `pr8625-tla`, additions only, script
`.git_ignored_dir/scratch/batch1120/tla/instr8625.py` plus the operand-bit and Find edits): `Decide` in
`pt_function_to_regu` after the call (kind, operand classes, XASL bits, parse decided, masks before and after), `Find`
in `tp_domain_find_set` (type, every element of the found domain paired with a probe element of the same type and
flags; SEQUENCE in order), `Load` in `stx_map_stream_to_xasl`. optdebug, SA mode, one csql session: the JIRA repro,
the IN list, `SET{nvl(?), c1}`, the table sets of the reply (`(c1, nvl)`, `(id, v, nvl)`, `(nvl, id)`), `SET{?, 1}`,
`SET{(- ?), 1}`, `LIST (SELECT c1, TO_CHAR (?))`, the SUBSETEQ of Case 12, `SET{c0, 1}`.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-run` | 45 events (11 Decide, 23 Find, 11 Load) | accepted |
| `reject-open-kept` | a Decide with a MAYBE operand logged with an element domain | refused |
| `reject-first-column` | the table set `(c1, nvl)` logged with its first column only (cc1a69380) | refused |
| `reject-load-undecided` | a load with one undecided domain | refused |
| `reject-other-flags` | a Find of a domain with other flags | refused |

## Counterexamples

- Model error (instrumentation): the first recording's `Find` compared the found domain's first element with the
  probe's by position; `tp_domain_find_set` pairs SET and MULTISET elements in any order, so the SUBSETEQ's `SET {'x', 1,
  2.5}` logged `same=0` for a correctly matched domain. The event now pairs elements as the code does (SEQUENCE in
  order); the rerun logs `same=1` for all 23.
- None on the head.

## Findings

None from the model. The first round's H1 is gone (`mutant-prev-head` is rejected, the head passes `StoreRight` on
every shape).

## Result

- 2026-11-20, `tools/tla/tla-check .claude/review/PR-8625/tla/collection-domain-r2` -> `RESULT: OK` (22 cfgs: main
  194,400 / 129,600 states, scale 816,480 / 544,320, 11 mutants rejected, 3 witnesses, 1 trace run accepted, 4 corrupted
  runs refused, Apalache IndInv). Run dir `.git_ignored_dir/scratch/tla/collection-domain-r2-20261120-162734-3828947`.
- spec sha256: `CollectionDomain.tla` a402ced755bda86c (before the MAP edit; unchanged since), `CollectionDomainTrace.tla`
  36fb19dc92ed68fc, `CollectionDomainTraceData.tla` a132b77b53f800b9.
- TLAPS 요청 없음.
