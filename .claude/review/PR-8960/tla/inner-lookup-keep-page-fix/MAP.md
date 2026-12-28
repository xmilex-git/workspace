# InnerLookupKeepPage — trace validation of the Blocking 1 fix (PR #8960, CBRD-28627)

Fix commit `a8e4ab7302` on PR head `44a7729dd9` (merge-base `9506a1b8e2`): `scan_index_nl_batch_keep_first ()` sets
`cache_last_fix_page = keep_heap_page && !mvcc_select_lock_needed` before it moves the scan to `S_ON`, as `S_BEFORE`
does. The model (`InnerLookupKeepPage.tla`, `InnerLookupKeepPageInd.tla`) and the trace spec
(`InnerLookupKeepPageTrace.tla`) are byte-identical to the review's (`../inner-lookup-keep-page/`); only the recorded
runs (`InnerLookupKeepPageTraceData.tla`, `traces/`) and two cfgs changed: `witness-trace-keep-first` reads the fix
run, and the review's PR-head run became `reject-head-keep-first`. The model cfgs are copied unchanged and not rerun:
their TLC and Apalache results stand at the same spec sha256 (review MAP.md `## Result`).

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A lookup, a parallel index scan of the same index, leaf writers and heap writers that run together never wait for each other in a ring. | safety (TLC deadlock check) | JIRA CBRD-28627 Description & AC 3 (-836 0건) |
| C2 | The lookup reads a leaf (the next OID set) with no heap page held. | safety | JIRA Specification Changes 1; design.md 설계 요약 1; `scan_manager.c:call_get_next_index_oidset` |
| C3 | Within one outer row, a lookup the block lets keep its page fixes a heap page at most once per run of OIDs on one page within an OID set; a lookup without that answer at most once per OID (develop). | safety (cost, ghost `rowFix`) | JIRA Specification Changes 1 & AC 1; PR #8960 Implementation 2 |
| C4 | Every row is read from its own heap page: the query result is unchanged. | equivalence | JIRA Specification Changes; design.md 2 (`heap_prepare_object_page`) |
| C5 | When the inner scan ends (its last OID set, a first-match stop, an error) none of its pages is held when the outer scan moves. | safety | design.md 3 (놓는 자리); `scan_manager.c:scan_handle_single_scan`, `scan_reset_scan_block` |
| C6 | A block that starts a statement for each row (correlated subquery, stored function) lets the page go before the row leaves the lookup. | safety | JIRA Specification Changes 3; `query_executor.c:qexec_execute_mainblock_internal`, `px_scan_pre_execution_info.cpp:open_inner_scan` |
| C7 | A parallel index scan's worker, which looks rows up under the leaf, reads a leaf with no heap page held (its lookups keep no page). | safety | design.md 4; `px_scan_task.cpp:199-201` (`ACCESS_SPEC_FLAG_BITMAP_HEAP_SCAN` guard) |

## Refinement map (model -> code at `a8e4ab7302`)

| Model | Code | One step because |
|---|---|---|
| `Keep(h)` / `PassStart` | `query_executor.c:qexec_execute_mainblock_internal` (`fixed_scan_xasl` -> `keep_heap_page = true`), `query_executor.c:qexec_init_next_partition` (save/restore `keep_heap_page`), `px_scan_pre_execution_info.cpp:open_inner_scan` (`keep_heap_page = xptr->scan_ptr == NULL && !chain_waits && !BITMAP_HEAP_SCAN`), read in `scan_manager.c:scan_next_index_scan` `S_BEFORE` (`cache_last_fix_page = keep_heap_page && !mvcc_select_lock_needed`). and in `scan_manager.c:scan_index_nl_batch_keep_first` (the same expression before `position = S_ON`; fix `a8e4ab7302`, closing the review's H1). | decided at open, read per pass |
| `OStart` / `Reset` | outer scan next row; `scan_manager.c:scan_reset_scan_block` (`S_INDX_SCAN`, optdebug assert `page_watcher.pgptr == NULL`, release unfix) | inner holds no page here (C5) |
| `ODone` / `EndScan` | `scan_manager.c:scan_end_scan` -> `heap_scancache_end` (unfixes kept page when `cache_last_fix_page`) | block end / error cleanup |
| `ISet` | `scan_manager.c:call_get_next_index_oidset` head: `pgbuf_ordered_unfix (&isidp->scan_cache.page_watcher)` | unfix precedes any B-tree fix |
| `ILeaf`, `ICopy` | `call_get_next_index_oidset` -> `scan_get_index_oidset` -> `btree_range_scan`: leaf latched, OIDs copied to `oid_list`, leaf unfixed | leaf held only inside call |
| `IOid`, `IFix`, `IRow` / `ILookup` | `scan_next_index_lookup_heap` -> `heap_get_visible_version (COPY)` -> `heap_prepare_object_page` (reuse if same VPID else `pgbuf_ordered_unfix` + `pgbuf_ordered_fix`) -> `heap_clean_get_context` (keeps home page in `scan_cache.page_watcher` iff `cache_last_fix_page`) -> `!keep_heap_page` unfix before `eval_data_filter` | single-page fix/reuse; row is COPY |
| `IFail` | `scan_next_index_lookup_heap` returns `S_ERROR` (`eval_data_filter` / heap error); page released at `EndScan` | error return to statement teardown |
| `IOut`, `NLeaf`, `NUnfix` | `scan_next_index_scan` returns `S_SUCCESS` to block; correlated subquery / SP runs only when `waits[h]` | row is COPY |
| `IAdv` | `scan_next_index_scan`: `curr_oidno < oids_cnt - 1`, else `call_get_next_index_oidset`, else `S_END` | thread-local counters |
| `EarlyStop`, `IEnd` | `scan_manager.c:scan_handle_single_scan` (`single_fetched` -> `S_END`, `end:` unfixes `s.isid.scan_cache.page_watcher`) | before outer scan advances |
| `WLeaf`, `WHeap`, `WRow`, `WUnleaf` | `px_scan_task.cpp:199-201` (`keep_heap_page` copied only for `BITMAP_HEAP_SCAN`), `px_scan_index_leaf_slot_walker.hpp:115` (`keeps_bitmap_page`), `px_scan_index_leaf_slot_walker.cpp:lookup_heap_row` | worker lookup under leaf |
| `XFix`, `XUnfix` | concurrent INSERT (leaf WRITE) and UPDATE (heap WRITE), one page at a time | per-BCB latch |
| `Fix`, `Release`, `GiveUp` | `page_buffer.c:pgbuf_latch_bcb_upon_fix`, `pgbuf_wakeup_reader_writer`, `pgbuf_timed_sleep_error_handling` | per-BCB atomic latch |

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| deadlock check | TLC | no reachable non-terminated deadlock state | C1 |
| `ScanLeafNoHeap` | invariant | lookup at `i_copy` or waiting for set leaf holds no heap page | C2 |
| `FixBound` | invariant | `rowFix <= RunsPerRow` (3) with keep answer, `<= OidsPerRow` (4) without | C3 |
| `SameRows` | invariant | `~wrongRead` | C4 |
| `EndNoPage` | invariant | lookup at `o_next` holds no page | C5 |
| `NestedNoHeap` | invariant | lookup at nested statement leaf holds no heap page | C6 |
| `WalkerLeafNoHeap` | invariant | parallel index scan worker latching leaf holds no heap page | C7 |
| `IndInv` | inductive invariant | `TypeOK /\ LatchOK /\ WaitOK /\ HPlace /\ HSetStart /\ WPlace /\ XPlace /\ ScanLeafNoHeap /\ FixBound /\ SameRows /\ EndNoPage /\ NestedNoHeap /\ WalkerLeafNoHeap` (Apalache 41 part cfgs covering all 44 transitions of `Next`) | C2..C7 |
| `InnerLookupKeepPageTrace` | trace spec | every recorded event satisfies C2, C3, C5, C6, C7 without stuttering | C2, C3, C5, C6, C7 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `IFail` -> `IErr`; traced in `OkErrRun` (division by zero mid-OID-set) |
| interrupt / query cancel | same path as error return |
| lock timeout, deadlock victim | N/A: `mvcc_select_lock_needed` (FOR UPDATE, click counter) forces `cache_last_fix_page = false`; UPDATE/DELETE excluded via `COMPOSITE_LOCK`; non-MVCC `lock_object` unfixes before `LK_UNCOND_LOCK` (`scan_manager.c:8855`) |
| conditional latch failure | N/A: lookup uses unconditional `pgbuf_ordered_fix` |
| OOM | N/A: PR adds no allocation |
| crash / `kill -9` | N/A: read-only READ latches |
| spurious wakeup | N/A: page latch wait queue (`GiveUp` covers timeout/interrupt) |
| concurrent DML | `XFix`/`XUnfix` leaf and heap WRITE latches |
| vacuum | modeled via heap/leaf writers; never waits for leaf holding heap |
| checkpoint, page flush, page replacement | N/A: fixed pages cannot be replaced |
| HA log apply | N/A: read-only scan |
| nested statement (SP SQL from client) | `NLeaf`/`NUnfix` under `waits[h]`; traced in `OkWaitsRun` |
| early stop | `EarlyStop` (`single_fetched`); traced in `OkEarlyRun` |
| partition switch | verified at runtime (`cbrd_28627` Case 5 + Probe 2 E2/E3): `qexec_init_next_partition` saves/restores `keep_heap_page`, `heap_scancache_switch_class` unfixes kept page |

Fairness: none; safety/deadlock claims need none.

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-per-row` (+ code mutant `CUBRID_TLA_MUTANT=per_row` -> `reject-per-row`) | lookup releases page per row (develop) | `FixBound` violated; trace rejected at `PassStart` (`keep=1, cache=0`) | C3 |
| `mutant-keep-across` (+ code mutant `CUBRID_TLA_MUTANT=keep_across` -> `reject-keep-across`) | skip unfix at `call_get_next_index_oidset` | `ScanLeafNoHeap` violated; trace rejected at `ISet`/`ILeaf` (`held=5730`) | C2 |
| `mutant-keep-across-ring` | same, deadlock check only | deadlock ring | C1 |
| `mutant-no-end-release` (+ code mutant `CUBRID_TLA_MUTANT=no_end_release` -> `reject-no-end`) | skip unfix at `scan_handle_single_scan` S_END | `EndNoPage` violated; code mutant hits optdebug assert in `scan_reset_scan_block` & trace rejected at `IEnd` (`held=5569`) | C5 |
| `mutant-keep-when-waits` (+ code mutant `CUBRID_TLA_MUTANT=keep_when_waits` -> `reject-keep-waits`) | waiting block sets `cache_last_fix_page=true` | `NestedNoHeap` violated; trace rejected at `PassStart` (`keep=0, cache=1`); note `scan_next_index_lookup_heap:8700` is a second defense (`!isidp->keep_heap_page` unfix) | C6 |
| `mutant-keep-when-waits-ring` | same, deadlock check only | deadlock ring | C1, C6 |
| `mutant-walker-keeps` (+ code mutant `CUBRID_TLA_MUTANT=walker_keeps` -> `reject-walker-keeps`) | parallel index scan walker keeps heap page under leaf | `WalkerLeafNoHeap` violated; trace rejected at `WRow` (`keep=1, held=5969`) | C7 |
| `mutant-walker-keeps-ring` | same, deadlock check only | deadlock ring | C1, C7 |
| `mutant-stale-page` | skip VPID check in `heap_prepare_object_page` | `SameRows` violated | C4 |

## Witnesses

Model witnesses (`witness-saved`, `witness-writer-behind-keep`, `witness-all-done`, `witness-failed-clean`): unchanged, review run.
Trace runs, instrumented optdebug build of `a8e4ab7302` (additions-only `TLATRACE`, 67 lines; 4K pages, `index_scan_oid_buffer_size=4K` = 1,024 OIDs a buffer; `s`: k=0 1 row, k=1 1,500 rows, k=2 1 row):

| cfg | Run | Events |
|---|---|---|
| `witness-trace-keep-first` | `o1 x s`, one outer row, 1,500 OIDs > one buffer: `PassStart keep=1 cache=1 from=keep_first`, mid-pass `ISet had=<page>` | 1,508 |
| `witness-trace-keep` | `o2 x s` (k=0 row held first, then k=1): two `from=s_before` passes | 1,514 |
| `witness-trace-multiset` | `s.k in (o1.k - 1, o1.k, o1.k + 1)` (R_KEYLIST), 5 OID sets, page held into each `ISet` | 1,516 |
| `witness-trace-waits` | `o1 x s` + correlated subquery on `u`: `PassStart keep=0 cache=0 from=keep_first`, every lookup `now_pg=0` (the `s` scan's events) | 1,508 |
| `witness-trace-early` | EXISTS with `s.c >= 0` (heap lookup), first-match stop | 18 |
| `witness-trace-err` | `1 / (s.c - 700)` in the `keep_first` pass: error at row 700, `EndScan` releases | 705 |
| `witness-trace-walker` | `parallel(4)` `group by k using index w.iw_k(+)`: key-order walker, 4 workers; the first 500 events by seq (the whole run, 20,004 events, timed out at 1,800 s; all its 20,000 `WRow` are `keep=0 held=0`, `traces/fix_walker_full.log`) | 500 |
| `reject-head-keep-first` | the review's PR-head `44a7729dd9` run, refused at event 4 (`PassStart keep=1 cache=0 from=keep_first`) | 20 |

The six `reject-*` mutant and swapped runs are the review's recordings (code mutants on `44a7729dd9`), unchanged.

## Dead expressions

- `InnerLookupKeepPage.tla:205`: `stale_page` arm of `IOid` (mutant-only violation ghost `wrongRead`).
- `InnerLookupKeepPage.tla:153`: `Goto` called from line 205.

## Bounds

Main: `HWs={"h1"}, IWs={"w1"}, WFs={"f1"}, WHs={"u1"}, NOuter=2, MaxW=1, MaxFault=1, Faults={"error","timeout","early_stop"}, WaitsSet={TRUE,FALSE}`.
Scale: `IWs={"w1","w2"}`.
Apalache: `IndInv` inductive over every `NOuter >= 1, MaxW >= 0, MaxFault >= 0`, every `Faults` and `WaitsSet` subset (41 transition-part cfgs covering all 44 transitions).

## Bounds

Trace runs only; model bounds as in the review MAP.md.

## Findings / Counterexamples

- Review H1 (`scan_index_nl_batch_keep_first` left `cache_last_fix_page` false): fixed by `a8e4ab7302`. The PR-head run is refused (`reject-head-keep-first`), the fix run of the same shape is accepted (`witness-trace-keep-first`). Runtime: optdebug lookup fetch 160,095 -> 120,487 (twin 160,095), release 10,025 -> 123; TC `cbrd_28627` Case 9 NOK on `44a7729dd9`, OK on the fix.
- Instrumentation error found and fixed during this run: the first recording emitted the `from=s_before` PassStart before the assignment it logs (`cache=0` then lookups keeping the page); moved after it (cubrid-tla P92). A walker run with a key range took the bitmap heap step (`WRow keep=1`), not the key-order walker C7 is about (cubrid-tla P91).

## Result

- Date: 2026-12-06
- Engine under test: fix `a8e4ab7302730eecb63f84b4c75f62730f3cb0d6` on PR head `44a7729dd9`; instrumented optdebug build `~/optdebug/CUBRID-pr8960-fix-instr` (worktree `~/dev/cubrid-worktree/pr8960-fix-instr`, additions-only diff, 0 removed lines), `libcubrid.so.11.5` sha256 `b697210a36d21c82…`
- Run dir: `.git_ignored_dir/scratch/tla/inner-lookup-keep-page-fix-20261206-194406-457582`
- `RESULT: PARTIAL (--only InnerLookupKeepPageTrace.*; 0 failed)` — 14/14 trace cfgs:
  - accepted (violation TraceNotDone): `witness-trace-keep-first` 1509/1509, `witness-trace-keep` 1515/1515, `witness-trace-multiset` 1517/1517, `witness-trace-waits` 1509/1509, `witness-trace-early` 19/19, `witness-trace-err` 706/706, `witness-trace-walker` 501/501
  - refused (pass): `reject-head-keep-first` d=4 (the PR-head run, `PassStart keep=1 cache=0`), `reject-per-row` d=9, `reject-keep-across` d=14, `reject-no-end` d=19, `reject-keep-waits` d=9, `reject-walker-keeps` d=1, `reject-swapped` d=9
- Spec sha256: `InnerLookupKeepPage.tla` 66946f09d8158c6e…, `InnerLookupKeepPageInd.tla` 784fdf1b4d577008…, `InnerLookupKeepPageTrace.tla` c00a98e87d3636af… (all byte-identical to the review's), `InnerLookupKeepPageTraceData.tla` 84dbf73a2cbf6bba…
- Model TLC/Apalache: not rerun (same spec sha256); review results stand: main 1,526,393 states, scale 24,271,885, 9/9 mutants, 4/4 model witnesses, Apalache 41/41.
- TLAPS: 요청 없음.
