# InnerLookupKeepPage — the innermost index lookup keeps its heap page within one OID set

**Superseded (2026-12-08, CBRD-28689):** this design was reverted. A phase 2 worker of a parallel hash join that
stopped early (LIMIT, error) kept the page this lookup held at the wave barrier, and a writer and a sibling worker
waited for it in a ring; see `docs/tla/CBRD-28689/`. The model below records the design as it was verified.

CBRD-28627 (follow-up of CBRD-28426, ADR 0069): the innermost index lookup of a block fixes the heap page once per
run of OIDs on one page while it reads one OID set, and lets it go before it reads a leaf again. Design read on
develop `132b68bc7f`; the implementation is commit `8b49157bde` (and `44a7729dd9`, whitespace only) on branch `CBRD-28627` of the engine worktree
`~/dev/cubrid-worktree/CBRD-28627` (rebased on develop `9506a1b8e2`).

trace-exempt: design spec verified before its implementation (grill-with-tla); the implementation is tied to it by the runtime smoke (trace fetch counts, result equality, the latch ring run, the optdebug assert in scan_reset_scan_block), not by trace validation

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A lookup, a parallel index scan of the same index, leaf writers and heap writers that run together never wait for each other in a ring. | safety (TLC deadlock check) | JIRA body, Description ("2 안에서만 힙 페이지를 쥐고 있으면 위의 원이 생기지 않습니다"); Acceptance Criteria 3 (-836 0건) |
| C2 | The lookup reads a leaf (the next OID set) with no heap page held. | safety | JIRA body, Specification Changes 1 ("묶음을 다 읽으면 다음 리프를 읽기 전에 놓습니다"); design.md 설계 요약 1 |
| C3 | Within one outer row, a lookup the block lets keep its page fixes a heap page at most once per run of OIDs on one page within an OID set; a lookup without that answer at most once per OID (develop). | safety (cost, cubrid-tla P83: ghost `rowFix`) | JIRA body, Specification Changes 1, Acceptance Criteria 1 (fetch 2,400,000 -> 800,000 이하; one row per key unchanged) |
| C4 | Every row is read from its own heap page: the query result is unchanged. | equivalence | JIRA body, Specification Changes ("질의 결과는 바뀌지 않습니다"); design.md 2 (heap_prepare_object_page swaps the page) |
| C5 | When the inner scan ends (its last OID set, a first-match stop, an error) none of its pages is held when the outer scan moves. | safety | design.md 3 (놓는 자리); `scan_manager.c` scan_handle_single_scan comment (a fixed heap scan's page goes before the outer scans move) |
| C6 | A block that starts a statement for each row (correlated subquery, stored function) lets the page go before the row leaves the lookup. | safety | JIRA body, Specification Changes 3 ("행마다 다른 문장을 시작하거나 기다리는 블록 ... 지금처럼 행마다 놓습니다"); ADR 0069 |
| C7 | A parallel index scan's worker, which looks rows up under the leaf, reads a leaf with no heap page held (its lookups keep no page). | safety | design.md 5 ("구동 스캔이 병렬 인덱스 스캔인 경우의 워커 쪽 힙 조회는 이 이슈의 대상이 아니다"); CBRD-28426 ring K |

## Refinement map (model -> code)

Code at the implementation (develop `132b68bc7f` + the CBRD-28627 diff).

| Model | Code | One step because |
|---|---|---|
| `Keep(h)` | `query_executor.c:qexec_execute_mainblock_internal`: `fixed_scan_xasl` (now also an innermost `ACCESS_METHOD_INDEX` lookup), `keep_heap_page = true` for `xptr == fixed_scan_xasl && S_INDX_SCAN`; worker `px_scan_pre_execution_info.cpp:open_inner_scan` (`xptr->scan_ptr == NULL && !chain_waits`, no bitmap); read once per pass in `scan_manager.c:scan_next_index_scan` S_BEFORE: `cache_last_fix_page = keep_heap_page && !mvcc_select_lock_needed` | decided at open, read per pass; `waits[h]` is `qexec_block_waits_per_row ()` over the chain |
| `OStart` | the outer scan's next row; `scan_reset_scan_block` (S_INDX_SCAN) restarts the inner | the inner holds no page here (C5) |
| `ODone` | `scan_end_scan` -> `heap_scancache_end` (unfixes the kept page when `cache_last_fix_page`) | the block's end |
| `ISet` | `scan_manager.c:call_get_next_index_oidset`, its head: `pgbuf_ordered_unfix (&isidp->scan_cache.page_watcher)` | the unfix precedes any B-tree fix of the call |
| `ILeaf`, `ICopy` | `call_get_next_index_oidset` -> `btree_range_scan`: the leaf is latched, the set's OIDs copied to `isidp->oid_list`, the leaf unfixed before the call returns | the leaf is held only inside the call (B-tree internal latch order: CBRD-28421 `LeafLatchReentry`) |
| `IOid` | `heap_file.c:heap_prepare_object_page`: the watcher's page reused when its VPID is the OID's, else `pgbuf_ordered_unfix` | one comparison before the fix |
| `IFix` | `heap_prepare_object_page` -> `pgbuf_ordered_fix (OLD_PAGE, PGBUF_LATCH_READ)` | one fix; a wait is the latch's queue |
| `IRow` | `scan_next_index_lookup_heap` -> `heap_get_visible_version (COPY)`; `heap_clean_get_context` moves the home page to `scan_cache.page_watcher` when `cache_last_fix_page`, else unfixes it; then `eval_data_filter` | the row is a copy; the page is kept or let go inside the lookup, before the filter |
| `IFail` | `scan_next_index_lookup_heap` returns `S_ERROR` (heap or filter error) | a return code read by the scan's own thread; the page held stays held until `IErr` |
| `IOut` | `scan_next_index_scan` returns `S_SUCCESS`; the block takes the row (`qexec_execute_scan_row_body`) | the row is a copy in the scan's own buffer; no page changes hands |
| `NLeaf`, `NUnfix` | a correlated subquery or stored function of the block reads the same index (a statement started for the row) | only with `waits[h]` |
| `IAdv` | `scan_next_index_scan`: `curr_oidno < oids_cnt - 1`, else `call_get_next_index_oidset` for the next set, else `BTREE_END_OF_SCAN` -> `S_END` | the scan's own counters (`curr_oidno`, `oids_cnt`); no shared state |
| `EarlyStop` | `scan_handle_single_scan`: `single_fetched` (QPROC_SINGLE_INNER / SINGLE_OUTER) returns `S_END` without a lookup | a flag of the scan read by its own thread; no page changes hands |
| `IEnd` | `scan_handle_single_scan` `end:` label, `result == S_END`: unfix of `s.isid.scan_cache.page_watcher` (new arm beside the S_HEAP_SCAN arm) | before the caller sees S_END |
| `IErr` | `scan_end_scan` (S_INDX_SCAN) -> `heap_scancache_end` with `cache_last_fix_page` | one unfix call at the block's end; nothing else runs on the scan |
| `WLeaf`, `WHeap`, `WRow`, `WUnleaf` | `px_scan_index_leaf_slot_walker.cpp:lookup_heap_row` (`heap_get_visible_version` under the leaf; unfix unless `keeps_bitmap_page ()` or the filter keeps it), `px_scan_task.cpp:198` (`keep_heap_page` copied from the leader only for `ACCESS_SPEC_FLAG_BITMAP_HEAP_SCAN`) | the walker's lookup is under the leaf latch |
| `XFix`, `XUnfix` | an INSERT's leaf write (`btree_insert`), an UPDATE's heap page write (`heap_update_logical`), one page at a time | each writer's page is fixed WRITE and unfixed before its next page |
| `Fix`, `Release`, `GiveUp` | `page_buffer.c:pgbuf_latch_bcb_upon_fix` (case 1: READ on a READ latch only without waiters), `pgbuf_wakeup_reader_writer`, `pgbuf_timed_sleep_error_handling` | per-BCB atomic latch |
| `rowFix`, `saved` | the trace's `fetch` of the lookup node (`scan_stats.num_fetches`); `PSTAT_PB_NUM_FETCHES` | ghost |
| `wrongRead` | ghost: a row taken from a page that is not the OID's | ghost |

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| deadlock check | TLC | no reachable state in which some thread is not `done` and none can move (`Terminated` stutters only when all are done) | C1 |
| `ScanLeafNoHeap` | invariant | the lookup at `i_copy` or waiting to latch the set's leaf holds no heap page | C2 |
| `FixBound` | invariant | `rowFix <= 3` (runs) with the keep answer, `<= 4` (OIDs) without | C3 |
| `SameRows` | invariant | no `wrongRead` | C4 |
| `EndNoPage` | invariant | the lookup at `o_next` holds no page | C5 |
| `NestedNoHeap` | invariant | the lookup at the nested statement's leaf holds no heap page | C6 |
| `WalkerLeafNoHeap` | invariant | a parallel index scan worker latching a leaf holds no heap page | C7 |
| `IndInv` | inductive invariant: `TypeOK`, `LatchOK`, `WaitOK`, `HPlace`, `HSetStart` (the lookup reads a set from its first OID), `WPlace`, `XPlace` and the six claims above; Apalache cfgs `InnerLookupKeepPageInd.apalache-*` over the 44 transitions of `Next`, invariants checked after the step only: `tf2` and `tf7` (transitions 2 mod 8 and 7 mod 8), `t<n>` (each other transition alone), `t38-g<k>` and `t41-g<k>` (the walker's end and a writer's unfix, IndInv's conjuncts in the four groups `IndGrp<k>`) | implies C2..C7 | C2..C7 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `IFail`: the lookup or its filter fails (`S_ERROR`); `IErr` ends the scan. An error inside `call_get_next_index_oidset` ends the scan the same way with no heap page held (`ISet` let it go) |
| interrupt / query cancel | the same path as an error (`logtb_is_interrupted` in the B-tree scan returns an error) |
| lock timeout, deadlock victim | not applicable: a scan that locks its rows (`mvcc_select_lock_needed`: FOR UPDATE, a click counter) gets `cache_last_fix_page = false` and runs the develop path; the UPDATE and DELETE target scans never get the keep answer (`COMPOSITE_LOCK`, `qexec_execute_mainblock_internal`); `scan_next_index_lookup_heap`'s unconditional `lock_object` for a serial or a non-MVCC class unfixes the page first (existing code) |
| conditional latch failure | not applicable: the lookup fixes unconditionally; `pgbuf_ordered_fix` may unfix and refix pages of the same heap file in VPID order without waiting while holding |
| OOM | not applicable: the change allocates nothing |
| crash / `kill -9` | not applicable: READ latches only; nothing durable is written |
| spurious wakeup | not applicable: the page latch wait is the latch's queue (`GiveUp` covers a wait that ends with an error) |
| concurrent DML | `XFix`/`XUnfix`: a leaf writer and a heap writer on any page, each one page at a time; a writer queues behind the kept READ latch until the set ends (witness `writer-behind-keep`). Writers that hold one page while fixing another (a split: leaf, next leaf; a relocation: heap, heap) keep the B-tree's and the heap file's own orders, which the lookup never waits against while holding a heap page (C2, `IOid`) |
| vacuum | not modeled as its own role: vacuum fixes heap pages WRITE (a heap writer) and B-tree leaves WRITE (a leaf writer) and never waits for a leaf while it holds a heap page |
| checkpoint, page flush, page replacement | not applicable: a fixed page is not replaced; the kept page is a fixed page |
| HA log apply | not applicable: read-only scan |
| nested statement (SP SQL from the client) | `NLeaf`/`NUnfix` with `waits[h]`: the block's answer is "no keep" (C6) |
| early stop | `EarlyStop`: a single fetch or semi join inner returns S_END after its first row (`scan_handle_single_scan`) |
| partition switch | not modeled: `qexec_init_next_partition` runs after the partition's S_END (`IEnd` let the page go); the fast switch's `heap_scancache_switch_class` unfixes a kept page (`cache_last_fix_page`) before `scan_switch_index_partition` fixes the next root |
| scan restart without S_END | not modeled: `scan_reset_scan_block` asserts (optdebug) that no heap page is held and lets one go in release |

Fairness: none; no liveness claim. The deadlock check needs none.

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-per-row` | the lookup lets the page go after each row (develop) | `FixBound` violated: 4 fixes for 3 runs | C3 |
| `mutant-keep-across` | the page is kept over the next leaf read (no unfix at `call_get_next_index_oidset`; the worker before CBRD-28426) | `ScanLeafNoHeap` violated | C2 |
| `mutant-keep-across-ring` | the same, only `TypeOK` checked | deadlock: lookup holds page 3, waits leaf 2 behind the leaf writer; the parallel index scan holds leaf 2, waits page 3 behind the heap writer | C1 |
| `mutant-no-end-release` | no unfix at `scan_handle_single_scan`'s S_END | `EndNoPage` violated | C5 |
| `mutant-keep-when-waits` | a block that starts a statement for each row gets the keep answer too | `NestedNoHeap` violated | C6 |
| `mutant-keep-when-waits-ring` | the same, only `TypeOK` checked | deadlock: the nested statement waits leaf 1 holding page 3 | C1, C6 |
| `mutant-walker-keeps` | the parallel index scan's walker reads the leader's new keep answer (`px_scan_task.cpp` without the bitmap condition), 2 walkers | `WalkerLeafNoHeap` violated | C7 |
| `mutant-walker-keeps-ring` | the same, only `TypeOK` checked | deadlock between two walkers, the leaf writer and the heap writer | C1, C7 |
| `mutant-stale-page` | the lookup reads the row from the page it holds without the VPID check of `heap_prepare_object_page` | `SameRows` violated | C4 |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-saved` | an outer row's lookup ends with fewer heap fixes than OIDs (3 of 4) |
| `witness-writer-behind-keep` | a heap writer waits for the page the lookup keeps between two rows |
| `witness-all-done` | every thread ends without an error |
| `witness-failed-clean` | a lookup that failed ends with every page let go |

## Dead expressions

Mutant-only branches and ghosts that flag a violation:

- `InnerLookupKeepPage.tla:205`: the `stale_page` arm of `IOid` (mutant only; sets the violation ghost `wrongRead`).
- `InnerLookupKeepPage.tla:153`: `Goto` as called from that arm (TLC attributes the call's sub-expression to the operator's line).

## Bounds

Main: 1 lookup, 1 parallel index scan worker, 1 leaf writer, 1 heap writer; `NOuter = 2`, `MaxW = 1`, one fault of
`error`, `timeout`, `early_stop`; both block kinds. Scale (`scale-2-walkers`): 2 parallel index scan workers (the
role C7's mutants need two of). Data:
two OID sets of two OIDs (pages `<<3, 3>>` from leaf 1, `<<4, 3>>` from leaf 2), one OID on page 3 per leaf for the
parallel index scan; each worker starts at any leaf. Apalache: IndInv inductive for 1 lookup, 1 walker, 1 leaf
writer, 1 heap writer (C7 is a property of each walker alone), every `NOuter`, `MaxW`, `MaxFault`, every subset of the
faults and block kinds.

## Settled decisions

| Source | Decision |
|---|---|
| CBRD-28426 grill, 2026-12-04 (filed as CBRD-28627) | The innermost index lookup keeps the heap page while it reads one OID set and lets it go before `call_get_next_index_oidset ()` (C2); serial and parallel scan workers use one rule (one lookup role in the model); a single-table index scan is an innermost scan too; no keep across OID sets (`mutant-keep-across`, C1). Rejected: keep across keys when the block has no waiting expression (the ring needs none: develop `f638ca0` 42 x -836), a copy (cached) heap read for the lookup, a parallel index scan worker that always lets its leaf go |
| JIRA body, 그대로인 것 | One row per key, middle lookups of a join, covering scans, bitmap heap scans, scans that lock their rows: unchanged. In the model: `waits[h]` and the fault rows above; the worker's inner bitmap heap scan gets no keep answer (`open_inner_scan`) |
| design.md 2 | Rows stay COPY (PEEK is not taken: no page-changed check on this path) |
| design.md 5 | The parallel index scan's walker keeps its develop behaviour (C7, `mutant-walker-keeps`) |
| User, 2026-12-04 (grill round 1, all recommended answers) | Claims C1..C7 are the specification; trace validation is exempt (runtime checks tie the implementation to the model); the engine PR opens first as a draft (CUBRID/cubrid#8960) and the TC (private-ex shell `cbrd_28627`) follows; a lookup with one OID per set keeps its page like any other (one row per key: fetch unchanged, instructions:u +0.75 % serial, +0.91 % parallel, one `pgbuf_replace_watcher` per lookup), not decided again per OID set |

## Result

`tools/tla/tla-check docs/tla/CBRD-28627/` printed `RESULT: OK` (run dir
`.git_ignored_dir/scratch/tla/CBRD-28627-20261204-194401-2169872`, 2026-12-04), on the modules
`InnerLookupKeepPage.tla` sha256 `66946f09d8158c6e…` and `InnerLookupKeepPageInd.tla` sha256 `784fdf1b4d577008…`:

- main: 1,526,393 states (441,253 distinct), depth 58, no deadlock, every invariant and IndInv; scale
  (`scale-2-walkers`): 24,271,885 states (5,692,200 distinct), depth 63. Dead expressions: lines 153 and 205, both
  the `stale_page` mutant's arm (above).
- the 9 mutants fail as expected (4 violations of their claim's invariant, 3 deadlocks, `FixBound`, `SameRows`);
  the 4 witnesses are reached.
- IndInv is inductive (Apalache, over every `NOuter`, `MaxW`, `MaxFault`, every subset of the faults and block
  kinds): 41 part cfgs that together cover the 44 transitions of `Next`. The CTIs met on the way were states the
  system cannot reach and strengthened IndInv, never the spec: `XPlace` (a writer at `x_unfix` has `ops < MaxW`),
  `HPlace` (a lookup that keeps its page fixes again only for another page), `HSetStart` (a set is read from its
  first OID); each new conjunct holds on TLC's main and scale state spaces.
- TLAPS: 요청 없음. Trace validation: exempt (`trace-exempt` above); the implementation's runtime checks are the
  trace fetch counts (10 rows per key: 2,400,000 -> 619,230; one row per key unchanged), result equality over 22
  query shapes and FOR UPDATE, the 60 s latch ring run (-836: 0) and the optdebug assert in `scan_reset_scan_block`
  under CTP sql (17,982 OK / 1 NOK shared with develop) and medium (975/975) at `8b49157bde`.
