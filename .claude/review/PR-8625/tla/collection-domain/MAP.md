# CollectionDomain — PR 8625 (CBRD-28066), head cc1a69380

Code: PR head `cc1a693804457f8ab69218b5a393b1e502002442` (merge-base develop `2e67e1d94`):
`src/parser/xasl_generation.c` (`pt_function_to_regu`, `pt_decide_collection_domain`, `pt_domain_is_decided`,
`pt_reader_domain`, `pt_make_regu_subquery`), `src/object/object_domain.c` (`tp_domain_find_set`,
`tp_is_domain_cached`, `tp_domain_coll_flags_match`), `src/query/stream_to_xasl.c` (`stx_map_stream_to_xasl` load
check), `src/query/query_opfunc.c` (`qdata_convert_table_to_set`: a table set built in the regu's domain). State-shaped:
one compilation per statement (client), one load per plan (server).

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A plan of a collection constructor whose elements carry a bind-dependent string loads: no `ER_QPROC_DOMAIN_UNRESOLVED`, no debug assert | safety | JIRA Expected Result; PR body TO-BE |
| C2 | The server domain cache never hands a plan a collection domain whose element collation flags differ from the probe's | safety | PR body 원인 2 (`tp_domain_find_set`, `tp_is_domain_cached`) |
| C3 | Every value a constructor the PR rebuilds produces reads back as itself (results as before CBRD-27817) | equivalence | PR body TO-BE ("결과는 CBRD-27817 이전과 같습니다"), Remarks (252 SELECT 출력 같음) |

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `ParseEls` | the set's data type made by type checking (`pt_add_type_to_set`), MAYBE left out | client, one compilation |
| `LitEls` | `pt_decide_collection_domain` on F_SET / F_MULTISET / F_SEQUENCE (IN lists, `= ANY {}`, row values, `SET{}`) | |
| `TableEls` | the same function on F_TABLE_SET / F_TABLE_MULTISET / F_TABLE_SEQUENCE: the one operand is the subquery regu, whose domain is its first column (`pt_make_regu_subquery`, `domain_list_column_of (xasl, 0)`) | |
| `InnerLoads` | a nested constructor's own regu, decided before its parent (`pt_function_to_regu` recursion) | |
| `ReaderLoads` | `pt_reader_domain` collection branch (derived table, CTE, subquery reader) | |
| `CacheGivesOther` | `or_unpack_domain` -> `tp_domain_find_set` with `tp_domain_coll_flags_match`; `tp_is_domain_cached` | server, one lookup |
| `StoredRight` | `qdata_convert_table_to_set` builds the table set in the regu's domain; a set domain of one element type stores the values without their own type tag, so a value of another type reads back wrong; a literal constructor's values keep their types | |
| `Run` | compile, `stx_map_stream_to_xasl` (counts undecided domains, refuses the plan), execute | |

Functions of the diff: `pt_decide_collection_domain` (`LitEls`, `TableEls`), `pt_domain_is_decided` (`Decided`,
`AllDecided`), `pt_reader_domain` (`ReaderLoads`), `pt_make_regu_subquery` (the IN-subquery list branch, not separately
modeled: it reads the first column as before), `tp_domain_coll_flags_match`, `tp_domain_find_set`,
`tp_is_domain_cached` (`CacheGivesOther`). Caller of the new function: `pt_function_to_regu` only.

## Fault model

| Fault | Modeled as |
|---|---|
| error return | `tp_domain_copy` / `tp_domain_construct` failure -> `PT_INTERNAL_ERROR`; not modeled (the statement fails) |
| OOM | same path |
| concurrency, lock, latch, crash, DML, vacuum, checkpoint, HA, nested statement | not applicable: client compilation and a server cache lookup under its own mutex |
| another plan's cache entry | `cached` in {none, same, other} |

## Properties

`AllLoad` (C1), `CacheFlags` (C2), `StoreRight` (C3, rebuilt constructors), `StoreRightAll` (every shape, records H2),
`IndInv` (`TypeOK`, `AllLoad`, `CacheFlags`, start-state shape).

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base: parse tree domain as it is | `AllLoad` | C1 |
| `mutant-merge-base-cache` | merge-base `tp_domain_find_set` without flags | `CacheFlags` | C2 |
| `mutant-no-nested` | a nested constructor not decided | `AllLoad` | C1 |
| `mutant-no-reader` | `pt_reader_domain` without the collection branch | `AllLoad` | C1 |
| `mutant-keep-undecided` | an undecided operand kept in the element list | `AllLoad` | C1 |
| `mutant-cache-top-only` | the CBRD-27016 one-level compare | `CacheFlags` | C2 |
| `witness-h1` | the head itself: a table set keeps its first column's domain only (H1) | `StoreRight` | C3 |
| `mutant-h2-merge-base` | merge-base, every shape | `StoreRightAll` | H2 is pre-existing |

## Witnesses

`witness-rebuilt` (an element list is rebuilt), `witness-hitsame` (a same-flag cache entry is shared), `witness-h1`
(H1 on the head).

## Dead expressions

None reported.

## Bounds

Operand classes int, str, nvl (NVL(?, 'x') and siblings), bind (bare host variable); one or two operands (scale:
three); kinds lit, table, row (a set of rows with one nested row); reader on/off; cache entry none / same / other;
bind value INTEGER or string. Apalache: `CInit` (two shapes), one step. Row operands of the trace (`row`, `rowd`) are in
the operator tables.

## Trace validation

Instrumented build: `cc1a69380` + `TLATRACE` (scratch worktree `pr8625-tla`, additions only, 156 lines, script
`.git_ignored_dir/scratch/pr8625/tla-instr/instr.py` plus the operand-bit edit): client event `Decide` in
`pt_function_to_regu` after the call (kind, parse decided, element masks before and after, operand XASL bits); server
events `Find` (`tp_domain_find_set` hit, flags equal) and `Load` (`stx_map_stream_to_xasl`, undecided count). optdebug,
`libcubrid.so.11.5` sha256 `3d6b5c5eb7a6f96b...`, `libcubridcs.so.11.5` `6b70e971d7425147...`; CS mode, one csql
session: the PR body's IN list, `SET{c0, 1}`, row IN, MULTISET with COALESCE, a derived table reader, `= ANY {}`, and
the two-column `LIST (subquery)`.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-client` | 32 client events (8 `Decide`) | accepted |
| `witness-trace-server` | 17 server events (`Load n=0` each, `Find same=1` each) | accepted |
| `witness-h1-in-trace` | the client run: the two-column table set keeps the INTEGER column only | H1 shown |
| `reject-kept-undecided` | a rebuilt list logged with the undecided string kept | refused |
| `reject-table-all-columns` | the table set logged with both columns (the candidate fix, not the head) | refused |
| `reject-load-undecided` | a load logged with one undecided domain | refused |

## Counterexamples

- H1 (hole, confirmed at runtime): a table set (`LIST`, `SET`, `MULTISET` of a subquery) of two or more columns of
  different types, one a bind-dependent string: the head keeps the first column's domain only, the set is stored in it,
  and the other columns read back as that type. Runtime: head optdebug `LIST (SELECT id, NVL(?, 'x') FROM t2)` with
  'zz' returns `{1, 41581056, 2, 41581056}`, `(id, v, nvl)` returns `{1, 23134208, 41581056, ...}`, `(nvl, id)` returns
  `{'zz', '', 'zz', ''}`; develop release fails these with `-1383`. Raised by greptile (comment 4623925642) and Codex
  (4623913219), unanswered. The code cfg `CollectionDomain.cfg` stays failing; `fix-table-columns` (every column's
  decided domain, none when a column is undecided) passes.
- H2 (pre-existing, out of scope): a table set with a bare bind column (`LIST (SELECT id, ? FROM t2)` with 'zz') is
  decided at type checking without the bind column and reads back wrong on develop release and on the head alike
  (`{1, 41581056, 2, 41581056}` on both).
- Model error during modeling: none recorded beyond the first trace's operand classification (the set's parse domain is
  `pt_add_type_to_set`'s merge, not each operand's domain), fixed by logging the masks.

## Findings

H1, already raised by the two review bots.

## Result

- 2026-11-19, `tools/tla/tla-check .claude/review/PR-8625/tla/collection-domain` -> `RESULT: FAILED (1)`: the code cfg
  `CollectionDomain` fails on H1 (`StoreRight`, the table set of mixed columns), a hole confirmed at runtime (P9);
  every other cfg passes (21). Run dir `.git_ignored_dir/scratch/tla/collection-domain-20261119-151610-4049738`.
- head-no-mixed-table 31,680 / 21,120; scale 181,440 / 120,960; candidate fix 43,200 / 28,800; Apalache IndInv
  inductive (5 s); 7 mutants rejected; 3 witnesses reached.
- Trace: 2 runs (32 client + 17 server events) accepted, 3 corrupted runs refused, H1 visible in the client run, on
  cc1a69380 + TLATRACE, optdebug CS.
- spec sha256: `CollectionDomain.tla` f3aee28f...c549ee8 (before the MAP edit; spec unchanged since), `CollectionDomainTrace.tla` 195bd402...16e4c5.
- TLAPS 요청 없음.
