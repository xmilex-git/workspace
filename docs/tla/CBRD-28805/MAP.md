# BitmapCopy — the heap step of a bitmap heap scan reads a page copy when it is not the innermost scan

CBRD-28805 (Improve, Relates CBRD-28689, CBRD-27041, CBRD-28032). Design read on develop `7ee2c5f87b`
(engine worktree `~/dev/cubrid-worktree/cbrd-28805`). The heap step of a bitmap heap scan that the block does not
let keep its page (`INDX_SCAN_ID::bitmap_keep_page` false: an NL outer, a block with a per-row correlated subquery,
a hash join's probe input, a parallel worker's join inner) fixes the heap page for every marked row. The design
fixes the page once when the step enters it, copies it into the scan's private buffer and lets it go, and reads the
marked rows the snapshot sees from the copy, the way the cached scan (CBRD-27041) reads a sequential heap scan's
page.

trace-exempt: design spec verified before its implementation (grill-with-tla); the implementation is tied to it by the runtime smoke (results against develop, trace fetch counts, the memory check) and the CTP testcases of CBRD-28805 (cubrid-tc-author), not by trace validation or path tests: the user (2026-12-10, through the orchestrator) keeps unit tests and TLA+ path tests to large programs with a suite of their own (the CAS fold map #618)

## Claim and sources

| # | Kind | Claim | Source |
|---|---|---|---|
| C1 | safety | No heap page is fixed by the heap step while the block above works on a row the step returned; another session's DML on the page never waits for the step between two rows | CBRD-28805 body ("복사본에서 읽으면 행 사이에 쥔 페이지가 없습니다"); principles.md "Concurrency over a few percent" Scope (CBRD-28689 decision C, 2026-12-10) |
| C2 | safety | The block above and a writer that holds the page the block needs next never wait for each other through the step's page | CBRD-28805 body (CBRD-28426, CBRD-28689 cycles); `docs/tla/CBRD-28689/` |
| C3 | equivalence | Each marked slot is answered as develop's lookup on the live page at that moment answers it: the rows returned are the marked rows the statement's snapshot sees, each in the version it sees | CBRD-28805 Specification Changes ("질의 결과는 바뀌지 않습니다"), Acceptance Criteria ("결과가 develop 과 같음") |
| C4 | safety (cost, cubrid-tla P83: ghosts `entries`, `wasted`) | The step fixes the page once to copy it, and otherwise only to look up a row the copy cannot answer (a version newer than the snapshot, a delete the snapshot sees, a relocated or big row, an empty slot) | CBRD-28805 Acceptance Criteria ("fetch 가 pages 를 넘지 않고(REC_RELOCATION, REC_BIGONE 행이 없을 때)"), Implementation |
| C5 | safety | Nothing stays fixed when the page is finished, failed or the scan is closed | `docs/tla/CBRD-28032/` C4 (`BitmapRefix.NoPageHeld`) |

## Decisions

| # | Decision | Status | Evidence |
|---|---|---|---|
| D0 | Locked before the grill (CBRD-28805 body, the user 2026-12-10): the copy is taken by one fix on entering the page and let go at once; REC_RELOCATION / REC_BIGONE rows are looked up on the live page; serial and parallel heap steps follow the same rule; the innermost step keeps its page; no hint, parameter, plan or format change | settled | main cfg passes C1–C5 |
| D1 | A nested statement (SP SQL from the client) cannot rebuild the READ COMMITTED snapshot between two rows of a bitmap heap step: the planner gives no bitmap heap scan to a statement that calls a stored procedure or a method (`query_planner.c:4426 qo_bitmap_heap_allowed`, CBRD-28032), whose comment names this reason. C3 therefore has no nested-statement scope, and the copy needs no check of `MVCC_SNAPSHOT.build_serial`. The cause, a nested statement replacing the statement's snapshot, is CBRD-28297; the planner's guard goes when it is fixed (CBRD-28032 E48), and with it this model's `Nested` exclusion must be read again | settled 2026-12-10 (code fact; the orchestrator agreed in round 1) | `mutant-nested` (the planner's refusal removed) violates `SameAsDevelop`; measured on 7ee2c5f optdebug (`.git_ignored_dir/scratch/cbrd28805/q2/out7`): the same NL query reads `bitmap heap lookup` without `f28805 (m.k)` and the key-order lookup with it |
| D2 | C1–C5 are the spec; trace-exempt; TLAPS 요청 없음; no path tests or unit tests: CTP testcases (`cubrid-tc-author`) check the results and that the heap step's fetch does not pass its pages | settled 2026-12-10 (round 1 Q1 "C1~C5를 스펙으로 확정"; Q2 answered (a) and withdrawn by the user: "그냥 tc 만들고 끝내") | the record run below |

## Refinement map (model → code at 7ee2c5f87b)

| Model | Code | One step because |
|---|---|---|
| `marked` | index step: `scan_manager.c:8380–8415 scan_next_index_bitmap` (`bm->marks.mark`), px `leaf_slot_walker::process_oid` (`m_input_handler->bitmap ().mark`) | done before the heap step; the snapshot is taken before it (`scan_manager.c:4471 logtb_get_mvcc_snapshot`) |
| `Enter` Mode "row" | develop: no work on entering a page (`scan_manager.c:8476–8483` serial entry; `px_scan_slot_iterator_index.cpp:121 set_bitmap_page` fixes, kept until its first row) | — |
| `Enter` Mode "copy" | the design: `pgbuf_ordered_fix` READ (`scan_fix_bitmap_heap_page`, `scan_manager.c:8223`, OLD_PAGE_MAYBE_DEALLOCATED), `pgbuf_copy_page_for_scan` (`page_buffer.c:964`), `pgbuf_ordered_unfix` | copy under one READ latch; the latch is let go before any other step of this thread |
| `Gone` / `Enter` to "end" | `scan_fix_bitmap_heap_page` returns `is_fixed` false (`scan_manager.c:8225–8232`): vacuum deallocated the page | one fix attempt |
| `Answer` from the copy | the design: the copy's slot is REC_HOME → `spage_get_record` PEEK on the copy, `heap_scan_get_visible_version (..., is_cached_scan=true)` shortcut (`heap_file.c:34192–34248`, `snapshot_fnc` = SNAPSHOT_SATISFIED); its fall-through (not satisfied) is the live lookup. Any other record type of the copy's slot goes to develop's live lookup | the copy is private memory |
| `Answer` live (`LiveVis`) | `scan_next_index_lookup_heap` → `heap_get_visible_version` (`scan_manager.c:8649`), `heap_get_visible_version_internal` (fix the home page, forward page; `heap_get_visible_version_from_log` for a version newer than the snapshot); develop: every marked row (`scan_manager.c:8561–8591`, px `next_bitmap_row` `:190`, `:204`) | one lookup under READ latches it takes and lets go; a long log walk lets them go earlier (no write of this page in between changes the version the snapshot sees) |
| `Recopy` | mutant "recopy" only: the page fixed and copied again for every marked row | as `Enter` |
| `RowFail` | `scan_next_index_lookup_heap` returns S_ERROR; the serial loop breaks (`scan_manager.c:8565`), px `next_bitmap_row` `:209–213` releases | single owner |
| `EndPage` | serial: `bm->entry++` past the last slot; px: `slot < 0` → `release_bitmap_page` (`:173`) | single owner |
| `Stop` | `scan_index_bitmap_free` (`scan_manager.c:8327`), px `slot_iterator_index::finalize` (`:62`) | single owner |
| `BlockInner` | the block's next scan or subquery fixes its own page: `qexec_execute_scan` on the inner spec, `qexec_execute_mainblock` of a correlated subquery, `hjoin_probe` | one fix of another page |
| `NestedSnap` (mutant "nested" only) | `db_execute_statement` → `tm_Tran_invalidate_snapshot` → `network_sr.c:1026 logtb_invalidate_snapshot_data`; the nested statement builds a new snapshot the outer scans then read through (`docs/tla/CBRD-27967/` D6) | one rebuild |
| `WTake`, `WRelease` | another transaction's statement fixing the inner's page (any DML or scan holding it) | — |
| `WWrite` | `heap_update_home` (`heap_file.c:31404`), `heap_update_relocation` (`:31058`, the old REC_NEWHOME removed when the home record changes, `:31238–31241`), `heap_delete_home` (`:30409`) under a WRITE latch of the home page; commit | one heap change under one WRITE latch, then the commit |
| `Vacuum` | vacuum's `heap_vacuum_all_objects` removes a record whose delete every snapshot sees; an emptied page is deallocated | one vacuum of one record under a WRITE latch |
| `kind` "reloc" | REC_RELOCATION and REC_BIGONE home records (forward link) | — |
| `gen` | the forward OID of a relocated record | — |
| `vis` | what `heap_get_visible_version` returns for the slot under the statement's current snapshot | — |
| `fresh` | mutant "recopy" only | — |
| `entries`, `fixes`, `liveReads`, `wasted`, `diverged`, `fastSeen`, `liveNewSeen`, `liveRelocSeen`, `wroteBetween` | ghosts (`fixes` is what trace's bitmap heap lookup `fetch` counts, `scan_manager.c:8607`) | — |

Callers of the protocol entry points (code-index, 7ee2c5f87b): `scan_fix_bitmap_heap_page` 2 (`scan_next_index_bitmap`
`scan_manager.c:8561`; `leaf_slot_walker::fix_bitmap_page` `px_scan_index_leaf_slot_walker.cpp:602`, itself called from
`slot_iterator_index::set_bitmap_page` `:136` and `next_bitmap_row` `:190`); `scan_next_index_lookup_heap` 2 (`:7382` the key-order
lookup, not changed; `:8586`); `bitmap_keep_page` set at `query_executor.c:27196` (innermost) and copied at `:17231`
(partition reopen), read at `scan_manager.c:8588`, `:8686`, `px_scan_task.cpp:198`, `px_scan_index_leaf_slot_walker.hpp:115`.

## Properties

| Name | Checked by | Claim |
|---|---|---|
| `CopyNotHeld` | TLC, Apalache (IndInv) | C1 |
| `NoCycle` | TLC, Apalache (IndInv) | C2 |
| `SameAsDevelop`, `RightRows`, `AllReturned` | TLC, Apalache (IndInv) | C3 |
| `PageOnce`, `NoWastedFix`, `FixBound` | TLC, Apalache (IndInv) | C4 |
| `NoPageHeld` | TLC, Apalache (IndInv) | C5 |
| `IndInv` | Apalache `BitmapCopyInd.apalache-indinv` | `TypeOK`, `NeverFixed`, `SnapFixed`, `VisConst`, `VacuumedSeen`, `LaterDeletes`, `Versions`, `CopyTaken`, `CopyDeletes`, `CopyVacuumed`, `NotYet`, `Done`, `EndAllSeen`, `EnterState`, `GoneSeen`, `Counts`, `Faults` and the claims' properties |

`BitmapCopy.develop` (Mode "row") passes C1, C2, C3, C5 and `FixBound`: develop meets every claim but the cost.

## Fault model and environment assumptions

| Fault | Where | Modeled |
|---|---|---|
| error return | the fix on entering the page; a live lookup | `EnterFail`, `RowFail` (MaxFaults) |
| interrupt / query cancel | the serial loop's interrupt check (`scan_manager.c:8463`), px interrupt | `EnterFail` (before the copy), `Stop` (between rows) |
| lock timeout, deadlock victim | — | not applicable: a bitmap heap scan takes no row lock (`scan_index_bitmap_start`: `mvcc_select_lock_needed` excluded, CBRD-28326) |
| conditional latch failure | — | not applicable: the step fixes unconditionally |
| OOM | the copy buffer's allocation | not applicable to the claims: the step reads row by row as develop (`heap_file.c:7650` contract: degrade to COPY); `BitmapCopy.develop` |
| crash / `kill -9` | — | not applicable: the copy is volatile private memory |
| spurious wakeup | — | not applicable: no condition wait |
| concurrent DML | another transaction's update, relocation, delete of every slot | `WWrite` (MaxT) |
| vacuum | records whose delete every snapshot sees; the emptied page | `Vacuum`, `Gone` |
| checkpoint, page flush, page replacement | — | not applicable: the copy is private memory; a fixed page is pinned |
| HA log apply | — | not applicable: the applier is another writer (`WWrite`) |
| nested statement (SP SQL from the client) | a stored function run per row by the block above | not applicable: no bitmap heap scan in a statement that calls a stored procedure or a method (`query_planner.c:4426`, D1); `NestedSnap` runs only in `mutant-nested` |
| own write in the statement | an SP's DML during a SELECT, or into a table the DML statement reads | not applicable: refused since CBRD-27579; serial `NEXT_VALUE` writes an MVCC-disabled class, which never gets a bitmap heap scan (`scan_bitmap_marks::scan_qualifies`, `scan_manager.c:8112`) |
| insert into a vacuumed slot | slot reuse | not modeled: the new row is newer than the snapshot, so the copy's shortcut refuses it and the live lookup answers as develop |

## Mutants

| cfg | Removes | Expect | Claim |
|---|---|---|---|
| `mutant-develop` | the copy (Mode "row" = develop `7ee2c5f87b`) | `NoWastedFix` | C4 |
| `mutant-hold` | the unfix after the copy (the page kept between rows) | `CopyNotHeld` | C1 |
| `mutant-hold-cycle` | the same | `NoCycle` | C2 |
| `mutant-reloc-copy` | the live lookup of a relocated row (the copy's forward link followed) | `SameAsDevelop` | C3 |
| `mutant-new-copy` | the snapshot check on the copy (its version returned as it is) | `SameAsDevelop` | C3 |
| `mutant-recopy` | the one copy per page (copied again for every row) | `PageOnce` | C4 |
| `mutant-fail-holds` | the unfix on a failed lookup | `NoPageHeld` | C5 |
| `mutant-nested` | the planner's refusal of a bitmap heap scan in a statement that calls a stored procedure (`query_planner.c:4426`): a nested statement rebuilds the snapshot between two rows of a copied page | `SameAsDevelop` | C3 |

## Witnesses

`witness-fast-row` (a row returned from the copy), `-live-new` (a row updated after the snapshot looked up on the
live page and returned in the version the snapshot sees), `-live-reloc` (a relocated row looked up on the live page),
`-wrote-between` (another transaction wrote the page between two of the step's rows), `-done` (the page finished
with a row returned). A page vacuum deallocated before the step entered it is not a witness: no marked row can be
vacuumed (`MarkedLive`).

## Dead expressions (pass cfgs)

| Cfg | Line | Expression | Why dead |
|---|---|---|---|
| `BitmapCopy`, `scale-4` | `BitmapCopy.tla:133` | `Enter`'s Mode "row" branch | develop only: fired by `BitmapCopy.develop`, `mutant-develop` |
| `BitmapCopy`, `scale-4`, `develop` | `BitmapCopy.tla:173`, `BitmapCopy.tla:174`, `BitmapCopy.tla:175`, `BitmapCopy.tla:176` | `Recopy`'s effect | mutant-only branch (`mutant-recopy`) |
| `BitmapCopy`, `scale-4`, `develop` | `BitmapCopy.tla:226`, `BitmapCopy.tla:227`, `BitmapCopy.tla:228` | `NestedSnap`'s effect | the planner gives a statement that calls a stored procedure no bitmap heap scan (`query_planner.c:4426`, D1); fired by `mutant-nested` |
| `develop` | `BitmapCopy.tla:129`, `BitmapCopy.tla:130`, `BitmapCopy.tla:131`, `BitmapCopy.tla:132` | `Enter`'s copy | develop takes no copy (Mode "row") |

## Bounds and limits

- TLC: NS = 3 slots, MaxT = 2 commits, MaxFaults = 1; every initial kind (home, relocated), delete (none, seen by the
  snapshot) and marked set; scale NS = 4, MaxT = 3.
- Apalache: NS = 3 fixed; MaxT, MaxFaults, commit times and counters over every integer IndInv admits.
- One page of one step: pages are disjoint between steps and workers (each page is read once per pass), so two
  pages interact only through latches, which the step never holds between rows.
- The index step marks no row whose delete the snapshot sees (its leaf read checks the snapshot: serial
  `btree_range_scan` under `call_get_next_index_oidset`, px `leaf_slot_walker::collect_oid_callback`), so `Init` marks
  only rows with `delT /= 0` (`MarkedLive`). A marked page is then never deallocated before the step reads it: the
  `Gone` branches are the code's guards (`scan_fix_bitmap_heap_page` `is_fixed` false), reachable in the model only
  after the step entered a page whose marked rows another transaction deleted and vacuum removed, which needs a
  snapshot rebuild (`mutant-nested`).

## Counterexamples and findings

| Id | Cfg | Classification | Runtime |
|---|---|---|---|

## Result

2026-12-10, `tools/tla/tla-check docs/tla/CBRD-28805`: **RESULT: OK**, run dir
`.git_ignored_dir/scratch/tla/CBRD-28805-20261210-130307-4002851` (all 17 cfgs PASS).

| cfg | verdict | states (generated/distinct), depth |
|---|---|---|
| BitmapCopy | pass | 1,877,802 / 587,472, 11 |
| BitmapCopy.scale-4 | pass | 34,899,678 / 10,276,798, 13 (559 s) |
| BitmapCopy.develop | pass | 834,308 / 201,620, 11 |
| mutants develop, hold, hold-cycle, reloc-copy, new-copy, recopy, fail-holds, nested | each violates its expected property (NoWastedFix, CopyNotHeld, NoCycle, SameAsDevelop ×3, PageOnce, NoPageHeld) | |
| witnesses done, fast-row, live-new, live-reloc, wrote-between | each reached | |
| BitmapCopyInd.apalache-indinv | IndInv inductive (Apalache, 17 s) | |

Dead expressions are the lines listed under "Dead expressions" above, each explained there. TLAPS 요청 없음.
Implementation: engine PR CUBRID/cubrid#9121 (`195b8de21f`); CTP testcase
cubrid-testcases-private-ex#5682 `shell/_40_guava/cbrd_28805` (pre ddadf12575 NOK on checks 2–7, fix OK ×6).
