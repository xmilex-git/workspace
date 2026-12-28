# InnerLookupKeepPage (PR #8960 review, CBRD-28627)

Review verification of CUBRID/cubrid#8960 head `44a7729dd9abf2b67fb4a72470428fa17b3501b0` (merge-base `9506a1b8e2fdfbf7a4f508e9c448e4d6702c14b9`), building on the design spec `docs/tla/CBRD-28627/InnerLookupKeepPage.tla` and adding code-level trace validation and env-gated code mutants (`CUBRID_TLA_MUTANT`, cubrid-tla P50/P90).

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

## Refinement map (model -> code at `44a7729dd9`)

| Model | Code | One step because |
|---|---|---|
| `Keep(h)` / `PassStart` | `query_executor.c:qexec_execute_mainblock_internal` (`fixed_scan_xasl` -> `keep_heap_page = true`), `query_executor.c:qexec_init_next_partition` (save/restore `keep_heap_page`), `px_scan_pre_execution_info.cpp:open_inner_scan` (`keep_heap_page = xptr->scan_ptr == NULL && !chain_waits && !BITMAP_HEAP_SCAN`), read in `scan_manager.c:scan_next_index_scan` `S_BEFORE` (`cache_last_fix_page = keep_heap_page && !mvcc_select_lock_needed`). **Divergence H1**: `scan_manager.c:scan_index_nl_batch_keep_first` sets `position = S_ON` without setting `cache_last_fix_page`, skipping `S_BEFORE` on a fresh scan's first outer key that exceeds one OID buffer. | decided at open, read per pass |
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

| cfg | Reached state |
|---|---|
| `witness-saved` | outer row finishes with `rowFix < OidsPerRow` (3 of 4) |
| `witness-writer-behind-keep` | heap writer queues behind kept READ latch |
| `witness-all-done` | all threads finish without error |
| `witness-failed-clean` | failed lookup finishes with no page held |
| `witness-trace-keep` | real `44a7729dd9` run (`o2 x t`, 33 events) accepted |
| `witness-trace-multiset` | real `44a7729dd9` multi-OID-set `R_KEYLIST` run (`k IN (1, 10)`, 26 events, page swaps + mid-pass `ISet` unfix `5569 -> 0`) accepted |
| `witness-trace-waits` | real `44a7729dd9` correlated subquery twin (`o2 x t` + `u`, 33 events) accepted |
| `witness-trace-early` | real `44a7729dd9` EXISTS first-match early stop (15 events) accepted |
| `witness-trace-err` | real `44a7729dd9` mid-OID-set division-by-zero error (14 events) accepted |
| `witness-trace-walker` | real `44a7729dd9` parallel(4) key-order index scan worker (20 events, `keep=0, held=0`) accepted |
| `witness-trace-keep-first` | **CONFIRMED CODE DIVERGENCE H1**: real `44a7729dd9` run (`o_skew1 x t_big`, 6000 rows > OID buffer) stops at event 4 (`PassStart keep=1 cache=0 from=keep_first`) because `scan_index_nl_batch_keep_first` skips `S_BEFORE` line 7118 (C3 violated) |

## Dead expressions

- `InnerLookupKeepPage.tla:205`: `stale_page` arm of `IOid` (mutant-only violation ghost `wrongRead`).
- `InnerLookupKeepPage.tla:153`: `Goto` called from line 205.

## Bounds

Main: `HWs={"h1"}, IWs={"w1"}, WFs={"f1"}, WHs={"u1"}, NOuter=2, MaxW=1, MaxFault=1, Faults={"error","timeout","early_stop"}, WaitsSet={TRUE,FALSE}`.
Scale: `IWs={"w1","w2"}`.
Apalache: `IndInv` inductive over every `NOuter >= 1, MaxW >= 0, MaxFault >= 0`, every `Faults` and `WaitsSet` subset (41 transition-part cfgs covering all 44 transitions).

## Findings / Counterexamples

- **H1 (Confirmed code divergence on C3)**: `src/query/scan_manager.c:6872-6887` (`scan_index_nl_batch_keep_first`) sets `scan_id->position = S_ON; isidp->curr_oidno = -1;` without setting `isidp->scan_cache.cache_last_fix_page = (isidp->keep_heap_page && !scan_id->mvcc_select_lock_needed);`. When the first outer row of a fresh batched NL join matches more OIDs than one OID buffer, `scan_next_index_scan` skips `S_BEFORE` (`scan_manager.c:7118`) and leaves `cache_last_fix_page = false` for the entire pass of that key.
  - Trace proof: `InnerLookupKeepPageTrace.witness-trace-keep-first.cfg` fails at depth 4 (`seq=4 a=PassStart keep=1 cache=0 from=keep_first`).
  - Runtime proof (`44a7729dd9` vs `9506a1b8e2`, CS optdebug, 10,000 rows for `k=1`, `index_scan_oid_buffer_size=16K`): single-row `o_skew1 x t_big` has `fetch: 160,122` on both base and head (0 saved), whereas `o_skew2 x t_big` (1-row `k=0` warms `S_BEFORE` first) drops from `160,146` to `120,542` (39,604 saved).
  - Safety impact: none (C1, C2, C4, C5, C6, C7 all hold; `cache_last_fix_page=false` releases per row).

## Result

- Date: 2026-12-06
- Engine head under test: `44a7729dd9abf2b67fb4a72470428fa17b3501b0` (merge-base `9506a1b8e2fdfbf7a4f508e9c448e4d6702c14b9`)
- Instrumented optdebug build (`pr8960-instr`, additions-only `TLATRACE` + env-gated `CUBRID_TLA_MUTANT`): `libcubrid.so.11.5` sha256 `771b781a6f642ccd2b39446d974bc55d7c9571cd5682b49c43fd9afc74771dd2`
- Spec sha256:
  - `InnerLookupKeepPage.tla`: `66946f09d8158c6ef94ec0ea36622a84a8e517fc8cb0e39bc0e6fe782db2d39b` (byte-identical to `docs/tla/CBRD-28627/InnerLookupKeepPage.tla`)
  - `InnerLookupKeepPageInd.tla`: `784fdf1b4d577008c953dfb9848e058b65ec4fbb0d1796d060ef7b21149a8600` (byte-identical to `docs/tla/CBRD-28627/InnerLookupKeepPageInd.tla`)
  - `InnerLookupKeepPageTrace.tla`: `c00a98e87d3636afa16c5323524d926cf54054de6f2bb7b00b84589e61bcc87c`
  - `InnerLookupKeepPageTraceData.tla`: `cf9f9c90cc9c088f2be0c38e9c7768df663cc36508efccf522d10d6d8f79ffd3`
- TLC main run dir: `.git_ignored_dir/scratch/tla/inner-lookup-keep-page-20261206-180222-284250`
  - `InnerLookupKeepPage`: PASS, states=1,526,393/441,253, depth=58, 72s, dead-expr-lines=153,205
  - `RESULT: PARTIAL (--only InnerLookupKeepPage; 0 failed)`
- TLC scale, 9 mutants, 4 witnesses run dir: `.git_ignored_dir/scratch/tla/inner-lookup-keep-page-20261206-180334-284249`
  - `InnerLookupKeepPage.scale-2-walkers`: PASS, states=24,271,885/5,692,200, depth=63, 1322s
  - 9/9 mutants PASS: `mutant-keep-across-ring` (deadlock, 38310/11807, d=19), `mutant-keep-across` (ScanLeafNoHeap, 15930/5246, d=14), `mutant-keep-when-waits-ring` (deadlock, 19706/6469, d=15), `mutant-keep-when-waits` (NestedNoHeap, 3808/1475, d=9), `mutant-no-end-release` (EndNoPage, 8097/2833, d=11), `mutant-per-row` (FixBound, 51241/15327, d=22), `mutant-stale-page` (SameRows, 41067/12587, d=20), `mutant-walker-keeps-ring` (deadlock, 391241/105546, d=18), `mutant-walker-keeps` (WalkerLeafNoHeap, 10589/4136, d=7)
  - 4/4 witnesses PASS: `witness-all-done` (413039/118068, d=59), `witness-failed-clean` (3548/1593, d=7), `witness-saved` (60405/18111, d=24), `witness-writer-behind-keep` (3661/1426, d=9)
  - `RESULT: PARTIAL (--only InnerLookupKeepPage.*; 0 failed)`
- Apalache inductive check (reused at identical sha256 across `InnerLookupKeepPage.tla`, `InnerLookupKeepPageInd.tla`, and all 41 `InnerLookupKeepPageInd.apalache-*.cfg`):
  - Baseline run dir: `.git_ignored_dir/scratch/tla/CBRD-28627-20261204-194401-2169872` — 41/41 `PASS` (40 `NoError`, `t11` `ExecutionsTooShort`, covering all 44 transitions of `Next`).
- Trace validation run dir: `.git_ignored_dir/scratch/tla/inner-lookup-keep-page-20261206-180103-282830` (15s)
  - 6/6 accepted real PR head traces PASS: `witness-trace-keep` (34 states), `witness-trace-multiset` (27 states), `witness-trace-waits` (34 states), `witness-trace-early` (16 states), `witness-trace-err` (15 states), `witness-trace-walker` (21 states)
  - 6/6 rejected mutant/corrupted traces PASS: `reject-per-row` (d=9), `reject-keep-across` (d=14), `reject-no-end` (d=19), `reject-keep-waits` (d=9), `reject-walker-keeps` (d=1), `reject-swapped` (d=9)
  - 1/1 confirmed code divergence H1 FAIL: `witness-trace-keep-first` (`expect=[violation TraceNotDone] got=[pass] states=4/4 depth=4`, stops at `seq=4 a=PassStart p=h1 keep=1 cache=0 held=0 from=keep_first`)
  - `RESULT: FAILED (1 failed: InnerLookupKeepPageTrace.witness-trace-keep-first)`
- TLAPS: 요청 없음.
