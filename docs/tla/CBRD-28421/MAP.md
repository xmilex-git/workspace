# LeafLatchReentry — a key filter's subquery must not run under the scan's leaf latch; a split or merge must not commit past a failed next-leaf fix

CBRD-28421 (reported as a comment on CBRD-20048; relates to CBRD-28380, CBRD-27932). Engine read at develop
`3f4816831` (worktree `cubrid-worktree/develop-3f4816831`). The spec is the design of the fix; the engine as it is
appears as the mutants `reentry_under_leaf`, `sp_under_latch`, `skip_prev_link` and `code` (the three together).

trace-exempt: design of a fix that is not implemented yet; the two code mutants are reproduced on the release and debug builds of `3f4816831` (`## Runtime reproduction`)

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A thread waits (unconditional latch) only for a B-tree page that comes after every page of that B-tree it holds: root before leaf, left leaf before right leaf. | safety | `btree.c:21575`, `btree.c:31101` (the descending scan takes the left leaf with a conditional latch only), `btree.c:37010` comment "to avoid dead-latch"; CBRD-28421 body "B-tree 는 래치 순서를 구조로 정합니다" |
| C2 | A nested statement of a row's evaluation (a subquery; the SQL of a stored function, which runs on another thread of the transaction) starts, and is waited for, with no page of a permanent file (heap, B-tree, overflow) fixed by the thread that runs the outer scan, whichever scan holds it: a key filter's leaf, a fixed heap scan or covered leaf visit of any block of a join, a CONNECT BY scan, a parallel scan worker's page (rounds 3 and 5). | safety | `query_executor.c:23301` comment "a subquery run for each of its rows would fix pages while it holds its own" (the rule the fixed heap scan and the covered leaf visit already follow, `query_executor.c:23316`, `23339`); CBRD-28421 "Expected Result"; CBRD-28380 (stored function under a fixed heap scan); `expr_compile.c:3936` (`EXPR_RUNS_QUERY`: the page batch filter already refuses such a term) |
| C3 | A split or merge that is committed has repaired the previous-leaf link of the leaf after it; when it cannot fix that leaf, it is not committed. | safety | `btree.c:18872` comment "Since leaf level can be processed in reversed order, we need to update the prev link of next page"; `btree.c:31101-31113`: a descending scan that latches the left leaf follows the link without checking it |
| C4 | The subquery of a key filter runs at most once for a query. | safety | GLOSSARY "부질의 실행 횟수" (CBRD-27730) |
| C5 | With no waiter giving up, every statement ends: no latch wait lasts until the latch timeout. | liveness | CBRD-28421 "Expected Result: 교착 없이 두 문장 모두 끝납니다" |
| C6 | A descending scan enters a leaf over a previous-leaf link only when that leaf's next link names the leaf it leaves. | safety | decision Q3 (b); `btree.c:31150` (the check the unlatched path already makes) |
| C7 | A descending scan that ends without an error has returned every key. | safety | CBRD-28421 round 3; `runC-*` (145 of 300 rows) |
| C8 | A descending scan ends, also over a stale link: with every key or with the damaged-index error. | liveness | decision Q3 (b)'; D5 |
| O1 | (given up, round 2) The subquery does not run when no key reaches the key filter. | safety, option | develop behaviour for a table subquery (`xasl.h:633` runs it at the first evaluation); GLOSSARY "부질의 실행 횟수" already gives this up for scalar subqueries |
| O2 | (open) A key the filter rejects is rejected before it leaves the leaf (no heap lookup for it). | cost, option | develop behaviour of a key filter term (`query_planner.c:3056`) |

## Refinement map (model -> code)

| Model | Code (develop `3f4816831`) | One step because |
|---|---|---|
| `pmode`, `cnt`, `wantP`/`wantM`/`qpos`, `Fix` | `pgbuf_latch_bcb_upon_fix` (`page_buffer.c:6972`): idle page granted; READ on READ granted only with no waiter or to a holder (`7050-7072`); otherwise `pgbuf_block_bcb` appends the thread to the BCB queue (`7721`) | under the BCB mutex |
| `Release`, `Unfix` handover | `pgbuf_unlatch_bcb_upon_unfix` -> `pgbuf_wakeup_reader_writer` (`page_buffer.c:8152`): first waiter granted; with the page READ again, every waiting reader | under the BCB mutex; the waiter's fix count is added by the waker |
| `GiveUp`, `Lead` | `pgbuf_timed_sleep` (`page_buffer.c:7967`): timeout or interrupt; `pgbuf_timed_sleep_error_handling` (`7866`): head readers join a READ latch when the first waiter leaves | under the BCB mutex and the thread entry lock |
| `ORoot`, `OLeaf`, `OUnroot` | `btree_range_scan_start` -> `btree_locate_key` / `btree_find_boundary_leaf` (`btree.c:20378` child fixed with the parent held) | each `pgbuf_fix` / `pgbuf_unfix` is one step |
| `OEval` | `btree_range_scan_advance_over_filtered_keys` -> `btree_apply_key_range_and_filter` -> `eval_key_filter` (`btree.c:21991`) with `bts->C_page` fixed | the leaf latch is held across the whole evaluation |
| `OEval` -> `sub_root` under `Mode = "code"` | `eval_pred_alsm5` -> `EXECUTE_REGU_VARIABLE_XASL` (`query_evaluator.c:2816`, `xasl.h:633`): a subquery linked to a regu variable (`XASL_LINK_TO_REGU_VARIABLE`, `xasl_generation.c:10018`) is skipped by the aptr pre-execution (`query_executor.c:23012`) and runs at its first evaluation | one call |
| `SubRoot` | `scan_open_index_scan` root fix (`scan_manager.c:3026`), then the descent's root fix; the two are one step here because the first is released before the second and both ask for the same page | |
| `SubFirst`, `SubUnroot`, `SubWalk`, `SubUnprev`, `SubEnd` | `btree_find_boundary_leaf` (`btree.c:20378`), next leaf fixed with the current one held (`btree.c:30992`), `btree_range_scan` exit unfix (`btree.c:31590`) | each fix / unfix one step |
| `QStart` with `opt = "preexec"` | design: the place where scalar subqueries are precomputed today (`query_executor.c:23192`, CBRD-26931) | no page is fixed yet |
| `DfUnfix` | design: the term is a data filter; `btree_range_scan` returns the key with the leaf unfixed (`btree.c:31590`), `scan_next_index_scan` evaluates it | |
| `YUnfix`, second `ORoot` | design: end the iteration (`bts->end_one_iteration`), unfix, run the subquery, `btree_range_scan_resume` (`btree.c:30768`) | |
| `SRoot`, `SLeaf` | `btree_fix_root_for_insert` (`btree.c:32904`), `btree_split_node_and_advance` with exclusive latches | |
| `SNext`, `SLink` | `btree_split_node` -> `btree_get_next_page (R)` (`btree.c:18874`, `24914` WRITE, unconditional), `btree_set_vpid_previous_vpid` | |
| `GiveUp` at `s_link` under `skip_prev_link` | `btree_get_next_page` returns NULL for "no next leaf" and for a failed fix alike (`btree.c:24908-24918`); `btree_split_node` skips the link and returns `NO_ERROR` (`btree.c:18875`) | |
| `MRoot`, `MLeaf`, `MRight` | `btree_fix_root_for_delete` (`btree.c:36485`), `btree_merge_node_and_advance`: child (`btree.c:37044`), right sibling before the merge test (`btree.c:37105`) | |
| `MDecide`, `MNext`, `MLink` | `btree_node_mergeable`, `btree_merge_node` STEP 12 `btree_get_next_page (left_pg)` (`btree.c:12890`) | |
| `GiveUp` at `m_link` under `skip_prev_link` | `btree_merge_node` skips the link when the fix fails (`btree.c:12891`) and returns `NO_ERROR` | |
| `PrevLinkCheck`: `Split`, `Merge`, `Repair` | `btree_split_node` (`btree.c:18431`), `btree_merge_node` (`btree.c:12399`): the keys, the next links and the freed page change under the WRITE latches of the leaves split or merged, in one system operation; the next leaf's link under its WRITE latch (`btree.c:18874`, `12890`) | one system operation; a scan holds its leaf READ, so no step of it falls inside |
| `PrevLinkCheck`: `Start`, `Reloc` | `btree_range_scan_start` -> `btree_locate_key` from the root (`btree.c:30650`) | the descent ends with the leaf latched |
| `PrevLinkCheck`: `Read` | `btree_range_scan` key loop over `bts->C_page` | the leaf is latched |
| `PrevLinkCheck`: `Move` | `btree_range_scan_descending_fix_prev_leaf` (`btree.c:31094`): conditional fix `31101`, move `31103-31113` (code: no check), unlatched path `31121-31150` | both leaves latched when the link is compared |
| `Finish` | `pgbuf_unfix` of the pages left / `pgbuf_unfix_all` on the error path; `log_sysop_commit` or `log_sysop_abort` | pages are independent; no decision between the unfixes |
| `subqRuns`, `subqUnneeded`, `heapBeforeFilter`, `prevStale`, `failed`, `gaveUp` | ghosts | |

Callers of the entry points (code-index `callers`): `btree_merge_node_and_advance` is the advance function of
`btree_delete_internal` (DELETE of a non-MVCC key, rollback of an insert, `btree_vacuum_object`,
`btree_vacuum_insert_mvccid`); `btree_split_node` is called from `btree_split_node_and_advance` (insert, and
the insert of an update or of an undone delete).

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | variable types | — |
| `NoReverseWait` | invariant | a waiter holds only pages before the page it waits for | C1 |
| `NoLatchAtNested` | invariant | at `nest` and `call` the query holds no page | C2 |
| `ChainConsistent` | invariant | `~prevStale` | C3 |
| `SubqAtMostOnce` | invariant | `subqRuns[q] <= 1` | C4 |
| `Finishes` | liveness, WF on each thread's own steps, `Timeouts = FALSE` | every thread reaches `done` | C5 |
| `LazySubq` | invariant, per option | `~subqUnneeded` | O1 |
| `FilterBeforeHeap` | invariant, per option | `~heapBeforeFilter` | O2 |
| `IndInv` (`LeafLatchReentry`) | inductive invariant | implies C1..C4 | C1..C4 |
| `NoWrongMove` (`PrevLinkCheck`) | invariant | `~wrongMove` | C6 |
| `Complete` (`PrevLinkCheck`) | invariant | `pc = "done" => ret = Keys` | C7 |
| `Ends` (`PrevLinkCheck`) | liveness, WF on the scan's steps, at most `MaxLatchFail` failed conditional latches | the scan reaches `done` or `error` | C8 |
| `IndInv` (`PrevLinkCheck`) | inductive invariant | implies C6, C7 | C6, C7 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | the fix failures below; other error returns release every page (`Finish`) |
| interrupt / query cancel | `GiveUp` (the interrupt branch of `pgbuf_timed_sleep` ends the wait like a timeout) |
| lock timeout, deadlock victim | not applicable: the paths take no object lock between the fixes modeled |
| latch timeout | `GiveUp`, at any wait, at most `MaxGiveUp` times |
| conditional latch failure | not applicable: every fix modeled is unconditional; the descending move to the left leaf is conditional and cannot wait (`btree.c:31101`) |
| OOM | not applicable: no allocation on the paths |
| crash / `kill -9` | not modeled: C3 is about a committed system operation; recovery of an uncommitted one is `log_sysop_abort`'s |
| spurious wakeup | not applicable: `pgbuf_timed_sleep` re-checks `resume_status` |
| concurrent DML | `Splitters`, `Mergers` |
| vacuum | `Mergers` (`btree_vacuum_object`, `btree_vacuum_insert_mvccid`) |
| checkpoint, page flush, page replacement | not applicable: fixed pages are pinned |
| HA log apply | not modeled |
| nested statement (SP SQL from the client) | `Helpers`: kind "sp" runs the nested scan on the query's helper thread (`Nest`, `Return`); the helper is not a holder of the query's pages (`pgbuf_find_thrd_holder` is per thread) |
| fairness | WF on each thread's steps; the BCB queue is first-come, and a reader that joins a READ latch behind a waiting writer is refused, so a writer is not starved |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-code-reentry-deadlock` | the subquery runs with the leaf held (the code) | deadlock | C5 |
| `mutant-code-reentry-order` | the same | `NoReverseWait` violated | C1 |
| `mutant-code-reentry-nested` | the same | `NoLatchAtNested` violated | C2 |
| `mutant-code-sp-deadlock` | a stored function of the key filter is called with the leaf held; its SQL runs on the helper thread (the code; CBRD-28380 on a heap page) | deadlock: the query waits for the helper, the helper queues behind a waiting writer, the writer waits for the query's leaf | C5 |
| `mutant-code-sp-nested` | the same | `NoLatchAtNested` violated (`NoReverseWait` holds: no thread waits out of order) | C2 |
| `mutant-code-skip-prev-link` | a failed next-leaf fix is read as "no next leaf" (the code) | `ChainConsistent` violated | C3 |
| `mutant-code` | all three (the engine at `3f4816831`) | `ChainConsistent` violated | C3 |
| `PrevLinkCheck.mutant-code-trust-link-move` | the scan moves over any link to an allocated page (the code), in a database with a stale link | `NoWrongMove` violated | C6 |
| `PrevLinkCheck.mutant-code-trust-link-answer` | the same | `Complete` violated | C7 |
| `PrevLinkCheck.mutant-restart-at-last-key` | an unconfirmed link restarts the scan at its last key | liveness: the scan comes back to the same leaf and the same link forever | C8 |
| `mutant-rerun-subq` | the key filter does not see that the precomputed subquery ran and runs it again | `SubqAtMostOnce` violated | C4 |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-all-done-clean` | every thread done with no error |
| `witness-gave-up` | a waiter gave up |
| `witness-reader-behind-writer` | a query queued for a READ-latched page behind a waiting writer |
| `witness-subq-ran` | a subquery ran |
| `PrevLinkCheck.witness-done`, `witness-error`, `witness-relocated` | the scan ends with every key; ends with the damaged-index error; starts again after a failed conditional latch |
| `witness-preexec-not-lazy` | option "preexec": the subquery ran though no key reached the filter (O1 does not hold) |
| `witness-datafilter-heap-first` | option "datafilter": a key left the leaf before the filter (O2 does not hold) |

## MergeUndo: a leaf merge that does not commit (CBRD-28426 review, 2026-11-27)

Two review questions on engine PR 8782 at `21596a7295` (`btree.c:12901`, `btree.c:31245`), modeled in `MergeUndo.tla`.
The spec is the design of the fix (engine `99f4dd5796`, coordinates below are that commit's); the engine
at `21596a7295` is the mutant `code`, its two halves `late_fix` and `early_unfix`.

trace validation: not done (the fault branches need a latch timeout and a failing `file_dealloc ()`; `## Result`).

### Claims

| # | Claim | Kind | Source |
|---|---|---|---|
| C9 | A latch that is not given on the leaf after the two leaves of a merge neither undoes the merge nor fails the removal of the key: the merge is skipped with no page changed. | safety (work not redone, cubrid-tla P83: ghost `latchLost`) | review comment 4718328406 (`btree.c:12901`): "첫 변경 전에 다음 리프를 먼저 fix 해 두면 되돌릴 일 자체가 없어집니다"; `vacuum.c:3841-3856` drops a failed removal |
| C10 | In a tree whose links were all written right, a descending scan never ends with the damaged-index error (`ER_BTREE_CORRUPT_PREV_LINK`), also while a merge is undone. | safety | review comment 4718328457 (`btree.c:31245`); C8's error is for a stale link only |
| C7 | (as above) A descending scan that ends has returned every key, with merges that commit, are skipped or are undone. | safety | |
| C8 | (as above) Every scan ends. | liveness | |

### Refinement map

| Model | Code | One step because |
|---|---|---|
| `MBegin`, `MFixL` | `btree_merge_node_and_advance` (`btree.c:36867`): the child the key leads to is fixed, a leaf with WRITE | one `pgbuf_fix` |
| `MFixR` | the right sibling fixed (`btree.c:37280`), `btree_node_mergeable` (`37299`), the parent's latch promoted (`37308-37318`); "no merge" lets the sibling go | nothing shared is written between the fix and the promotion: a descent that lands between the two sees the tree a descent before the fix sees |
| `MFixN` | design: `btree_get_next_page (right_page)` before `log_sysop_start` (`btree.c:37329`); `ER_LK_PAGE_TIMEOUT` and `ER_LK_UNILATERALLY_ABORTED` skip the merge (`37330-37335`) | one `pgbuf_fix` |
| `MMerge` | `log_sysop_start` (`37379`), `btree_merge_node` STEP 1..11 (`btree.c:12410-12886`): undo records `RVBT_COPYPAGE` of the left page (`12750`), `RVBT_NDRECORD_DEL` of the parent (`12842`), `RVBT_MARK_DEALLOC_PAGE` of the right page (`12883`). The right page's records and links are not changed | the three pages are WRITE latched from `MFixR` to the end; a scan reads none of them |
| `MLink` | STEP 12 `btree_set_vpid_previous_vpid (next_page)` (`btree.c:12902`), the next leaf unfixed by the caller (`37396`). Mutant `late_fix`: the leaf is fixed here (`21596a7295` `btree.c:12901`) | the next leaf's WRITE latch |
| `MDealloc` | `file_dealloc ()` (`btree.c:37418`), then the right page unfixed (`37424`). Mutant `early_unfix`: unfixed before it (`21596a7295` `btree.c:37405`) | no page is written; the step is the release |
| `MCommit` | `log_sysop_commit` (`37426`) runs the postponed `RVFL_DEALLOC`, which fixes and frees the right page | under the right page's WRITE latch |
| `MAbort` | `log_sysop_abort` (`btree.c:37457`), before the pages are unfixed: undo of record 3 (next leaf's link), 2 (right page's level), 1 (left page and parent), each fixing its page WRITE | one log record under its page's latch |
| `MAdvance` | the key's removal in the leaf (`btree_key_remove_object`, `btree_key_delete_remove_object`), the leaf unfixed | the leaf's WRITE latch |
| `SDescend` | `btree_range_scan_start` -> `btree_locate_key`; the merger's WRITE latch on the parent stops a descent to the two leaves it merges, not to a leaf of another parent | the descent ends with the leaf latched |
| `SRead` | `btree_range_scan` key loop over `bts->C_page` | the leaf is latched |
| `SMove` | `btree_range_scan_descending_fix_prev_leaf` (`btree.c:31208`): conditional fix (`31231`), the left leaf confirms the link or the error (`31268`); the parallel index scan's `leaf_page_dispatcher::fix_prev_leaf` (`px_scan_index_leaf_page_dispatcher.cpp:518`) makes the same check after an unconditional fix | both leaves latched when the link is compared |
| `SWait`, `SWait2` | the path after a refused conditional latch: `pgbuf_fix_if_not_deallocated` of the left leaf with nothing held (`btree.c:31298`), then the leaf it left, then the last key looked up | each `pgbuf_fix` one step |
| `latchLost`, `seen` | ghosts | |

Callers (code-index `callers`): `btree_merge_node` is called only from `btree_merge_node_and_advance` (`btree.c:37387`),
the advance function of `btree_delete_internal` (physical delete of a class without MVCC, rollback of an insert,
`btree_vacuum_object`, `btree_vacuum_insert_mvccid`) and of the online index delete (`btree.c:40355`).

### Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `NoLatchLoss` | invariant | `~latchLost` | C9 |
| `NoFalseError` | invariant | no scan is at `error` | C10 |
| `Complete` | invariant | a scan at `done` returned every key | C7 |
| `Ends` | liveness, WF on the merger's steps after `MBegin` and on each scan's steps | every scan reaches `done` or `error` | C8 |
| `IndInv` | inductive invariant (`TypeOK`, `MergerOK`, `TreeOK`, `ScanOK` and the three above) | implies C9, C10, C7 | C9, C10, C7 |

### Fault model

| Fault | Modeled as |
|---|---|
| error return | `"link"`: `btree_set_vpid_previous_vpid` fails (the abort keeps every page latched; any error of STEP 1..11 is this abort with fewer records). `"dealloc"`: `file_dealloc ()` fails. In a release build `file_dealloc ()` of a `FILE_BTREE` page appends the postpone record and returns `NO_ERROR` with no call that can fail (`file_manager.c:6140-6185`: the file header is fixed only without `NDEBUG` or for an unknown or extendible-hash type), so this fault is a debug build's (the header's latch) |
| interrupt / query cancel | `"intr"` at the next leaf's fix (`pgbuf_timed_sleep` `ER_INTERRUPTED`): the statement ends with the error, nothing is undone in the design |
| latch timeout | `"latch"` at the next leaf's fix. `pgbuf_timed_sleep` (`page_buffer.c:8030-8140`): a finite waiting time ends with `ER_LK_PAGE_TIMEOUT`; an infinite one (a vacuum worker, a session with `lock_timeout -1`) after 300 s with `ER_PAGE_LATCH_TIMEDOUT` then `ER_LK_UNILATERALLY_ABORTED` (a debug build stops at `assert (0)`); a transaction that is not active (rollback) waits again and never times out. The fault fires whoever holds the leaf, so a writer the model does not have is covered |
| lock timeout, deadlock victim | not applicable: no object lock between the fixes |
| conditional latch failure | `SMove`: the left leaf is WRITE latched, or refused for another reason at most `MaxLatchFail` times. A promotion that fails ends the merge before any change (`MFixR` "no merge") |
| OOM | `btree_merge_node` allocates `merge_buf` before its first change (`btree.c:12535`): an error with nothing logged, the `"intr"` shape |
| crash / `kill -9` | not modeled: recovery undoes the system operation with no scan running |
| spurious wakeup | not applicable: `pgbuf_timed_sleep` re-checks `resume_status` |
| concurrent DML | a second merger of the same two leaves is excluded by the parent's WRITE latch; one on other leaves and a splitter are the `"latch"` fault and `SMove`'s refused latch. Splits are `PrevLinkCheck`'s |
| vacuum | the merger is vacuum's (`btree_vacuum_object`) |
| checkpoint, page flush, page replacement | not applicable: fixed pages are pinned |
| HA log apply, nested statement | not applicable |
| fairness | WF on the merger's steps after `MBegin` and on each scan's steps; no fairness for `MBegin` |

### Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `MergeUndo.mutant-code-latch-timeout` | the engine at `21596a7295`, fault `"latch"` only | `NoLatchLoss` violated: the next leaf's latch times out at STEP 12, the merge is undone, the removal fails | C9 |
| `MergeUndo.mutant-code-dealloc-error` | the engine at `21596a7295`, fault `"dealloc"` only | `NoFalseError` violated (13 steps): `file_dealloc ()` fails with the right page unfixed; the undo restores the next leaf's link; a scan that descends to the next leaf takes the right page, still marked, and ends with the error | C10 |
| `MergeUndo.mutant-late-fix` | the next leaf fixed at STEP 12, every fault | `NoLatchLoss` violated | C9 |
| `MergeUndo.mutant-early-unfix` | the right page unfixed before `file_dealloc ()`, every fault | `NoFalseError` violated | C10 |
| `MergeUndo.mutant-timeout-error` | the next leaf fixed first, but a latch timeout returns the error instead of skipping the merge | `NoLatchLoss` violated: nothing to undo, but the removal fails | C9 |

`MergeUndo.code-no-dealloc-error` (expect pass; `NoFalseError`, `Complete`): the engine at `21596a7295` with every
fault but `"dealloc"`. The false error needs `file_dealloc ()` to fail, which a release build cannot.

### Witnesses

| cfg | Reached state |
|---|---|
| `MergeUndo.witness-commit` | a merge committed |
| `MergeUndo.witness-skip` | a merge skipped because the next leaf's latch was not given |
| `MergeUndo.witness-abort-done` | a merge undone and every scan done with every key |
| `MergeUndo.witness-relocated` | a scan started again from the root |
| `MergeUndo.witness-waited` | a scan got the left leaf after waiting, with the links unchanged |

### Counterexamples of the code (classified)

- `mutant-code-latch-timeout`: hole, reproduced at runtime. Every step maps to code at `21596a7295`; no protection
  forbids it. Release builds, `page_latch_timeout_in_msecs=10000`, `index_unfill_factor=0.5`, 4K pages, an index
  bulk loaded with 122 keys in each leaf; the 122 rows of the first leaf are deleted, a covered scan with
  `sleep (40)` in its key filter holds the third leaf for 160 s, serial values fill the log block so that vacuum
  takes it (`scratch/cbrd28421/rv6/drvVac.sh`). `21596a7295` (CI build, libcubrid `ad32de001a20`): 3 latch
  timeouts (-836, -72), 3 failed removals (`vacuum.c:3850`), 495 keys left in the index for 492 rows
  (`rv6/vac-pre2`). `99f4dd5796` (libcubrid `68ce4114d278`): 3 latch timeouts, no failed removal, 492 keys
  (`rv6/vac-fix2`).
- `mutant-code-dealloc-error`: hole in a debug build only. The step `file_dealloc ()` fails has no code path in a
  release build (fault table). No runtime reproduction: the failure cannot be produced without fault injection.
- The first run of this module did not reach the second counterexample: `SDescend` then waited for the merger's parent
  latch for every leaf, so no scan could arrive at the next leaf during the undo. A model error (the next leaf may
  have another parent, and a scan also arrives from the leaf after it); the guard now stops only descents to the two
  leaves merged.

### Bounds and limits

- TLC: 3 leaves, 6 keys, 2 scans, 2 merges, 1 refused conditional latch; scale: 4 leaves, 8 keys, 3 merges, 2 refused.
- Apalache (`MergeUndoInd.apalache-indinv.cfg`): 3 leaves, 6 keys, 2 scans, every set of faults, every `MaxOps` and
  `MaxLatchFail`.
- One merger; the parent is one page. No split, no insert, no delete of a key the scans read (the key removed is
  vacuum's garbage); a freed page is not used again (`PrevLinkCheck` has splits, reuse and stale links with an
  atomic merge).
- `own[k]` is the leaf a root descent for key k ends in. The right page keeps its records during a merge; the model
  moves `own` at `MMerge`, so a scan that held the right page between the undo of its level and of the left page
  would read no key there. In the design no scan can hold it then (it is WRITE latched).
- A merge above the leaf level takes the same steps with no next page; the root merge (`btree_merge_root`) is not
  modeled (its children are not leaves: `btree.c:36911` comment).

## Settled decisions

| Round | Decision |
|---|---|
| 1, Q1 | The split / merge defect (C3, mutant `skip_prev_link`) is filed as its own CBRD issue and fixed before CBRD-28421. |
| 2, Q2 | The uncorrelated table subquery of a key filter is precomputed before the block's scans open (option "preexec"), by widening the scalar precompute of CBRD-26931; the term stays a key filter. O1 (the subquery does not run when no key reaches the filter) is given up: the execution count of an uncorrelated subquery is 0 or 1 and not guaranteed, for table subqueries as for scalar ones (GLOSSARY "부질의 실행 횟수"). Options "datafilter" and "yield" remain as comparison cfgs. |
| 3, Q2-SP | A stored function: its block holds no page while it is called (`XASL_NO_FIXED_SCAN` in `pt_stored_procedure_to_regu`; the heap scan becomes a page copy scan, the covered scan reads its covering list), and a term that calls it is not a key filter. (Round 4: the PARALLEL_ENABLE exemption is withdrawn for both rules, row Q2-SP' and D6.) The heap part is CBRD-28380's fix, the key filter part CBRD-28421's. Accepted cost: the term is evaluated after the key leaves the leaf (measured +6..24% instructions; `runPerf-release-1`). |
| 3, Q3 | The split / merge issue: (a) a failed fix of the next leaf is an error and the system operation is aborted (C3); (b) a descending scan follows a previous-leaf link only after it has seen that the left leaf's next link names the leaf it leaves, also when the conditional latch succeeded, and otherwise locates its key again from the root (C6, `PrevLinkCheck.tla`). `checkdb` already has the check and the repair as options (`--check-prev-link`, `--repair-prev-link`; the default run skips them), found on 2026-11-26 while implementing: `runC3-base-1` detects the stale link and repairs it (descending 145 -> 300 rows). The scan's error is the existing `ER_BTREE_CORRUPT_PREV_LINK` (-1135). |
| 3, Q4 | C2 is enforced by an optdebug assert at the start of a nested statement (a linked subquery's execution, a stored function's call-out); before it is an assert, a diagnostic CTP run (`NO_ABORT_ON_CORE=1`) counts the entry paths that reach it with a page fixed (serial, index-statistics functions and whatever else). |
| 3, Q5 | C5 is claimed under: the BCB queue is first-come, every thread keeps running, no waiter gives up. The timeout cascade (unrelated sessions aborted) and the lost vacuum operation are recorded as observations, not claims. |
| 4, Q3(b)' | A descending scan that finds, with both leaves latched, that the left leaf does not confirm the previous-leaf link ends the statement with an error that names the index as damaged (`OnStale = "error"`). It neither moves over the link nor starts again at its last key (D5). "below" stays a comparison cfg. |
| 4, Q2-SP' | No stored function is exempt, PARALLEL_ENABLE or not, from the block rule or from the term rule (D6). |
| 5, Q6 | C2 also covers the holder paths the census found: the inner block of a join of heap scans (P5), CONNECT BY (P6) and a parallel scan worker (P7). Everything this spec covers is fixed as one piece of work under CBRD-28421 (user, 2026-11-26: "한번에 처리"): the key filter, the block rule with CBRD-28380's path and P5..P7, and the split / merge link defect; no separate issue is drafted, which replaces the split of rows "1, Q1" and "3, Q2-SP". P4 and P7 exist on develop only and are left out of a backport; the issue body carries a table of what each release line needs (D7..D9). |
| 5, Q7 | C2 and its assert count the pages of permanent files (heap, B-tree, overflow); a page of the query's own temp list file (P8) is outside. Checked for the one case in doubt, a parallel worker of the nested statement reading the list whose page the outer block holds: no nested statement gets a parallel scan (`px_scan_checker.cpp:1218-1246`, `1346-1349`), and `runList-base-4` shows it. |
| 5, Q8 | The Apalache inductive check is not pursued (user, 2026-11-26): the record is the TLC runs of `## Result`, and the directory has no `RESULT: OK`. |
| 6 | The work is filed as a new Correct Error issue, CBRD-28426, which fixes CBRD-28421 and CBRD-28380 together; the code change follows at once (user, 2026-11-26: "새로운 correct error issue로 ... 28421과 28380을 함께 고치는 이슈로 처리하자. 그리고 코드 수정까지 진행해"). |
| 6, review | The user's review of the first implementation is in scope of CBRD-28426 (user: "응. 고치고 같이 수정해"): the MVCC re-evaluation and the object fetch let go of the heap page before they evaluate (P9, P11), a parallel descending scan ends with the damaged-index error instead of walking the same link for ever (P14), `checkdb --repair-prev-link` restarts its retry at the root. The line for every one of them: a design that holds a page for speed stays, only the paths that can dead-latch, hang or answer wrong change. |
| 6, px | A parallel index scan keeps its leaf while its worker evaluates the leaf's rows. It is refused only where a row starts another scan or statement under the leaf: a block with a correlated subquery, a join's outer scan (`scan_ptr`), a block that calls a stored procedure or an operator that may wait. Parallel heap scans and parallel index scans without those are unchanged (user: "그 소수 케이스만 직렬화"). |
| 6, CONNECT BY | The CONNECT BY scan keeps its page (fixed) unless it is an index scan or its block waits per row; it is not turned off for every hierarchical query (user). |
| 6, handover | An uncorrelated table subquery is run once by the leader in the precompute loop, and the workers of a parallel scan only read the leader's list (user: "워커가 그걸 실행하면 안되고 ... 워커는 읽기만"). A comparison that sorts the list in place keeps the scan serial. |
| 6, per node | (lead's choice within D2: one decision, made before the block runs) Whether a row of an XASL node may start another statement or wait is decided once per node when the server unpacks it (`runs_query_per_row`), from the node's own expressions, because the compile-time block flag lands on the wrong node for the nodes plan generation makes (a hash join's inputs) and misses a subquery the node reads but does not own. The fixed scan decision asks every node of the join. Found by the assert of Q4 on the first diagnostic CTP run. |
| 6, review 2 | (user's second and third review, 2026-11-27) The covered GROUP BY visit also checks `groupby_num ()`'s predicate (reproduced on optdebug: `having groupby_num () <= fq (3)` called the function under the leaf). An ON condition's waiting term is not moved to the block: its scan loses covering instead (`a left join b on a.colb = f (b.colb) and a.cola = b.cola` gave 0 rows for 7 when moved). The two-table ON term over a covering inner did not reproduce the reported assert in 9 shapes: the planner already counts the term as a data filter. The page batch filter is left as it is (it copies the rows it keeps and lets the page go before it hands them out). A CONNECT BY scan and every inner heap scan of a parallel worker that keep no page read from a copy of the page (cached scan). |

## Design requirements from the round-4 review (verified in the code at `3f4816831`)

| # | Requirement | Code fact |
|---|---|---|
| D1 | The precompute picks its subqueries by how they were built (every XASL `pt_make_regu_subquery` links to a regu variable), not by an XASL type list, and runs each through the lazy path's own code (`EXECUTE_REGU_VARIABLE_XASL` on the owning regu), so that the result-cache execution and the single-tuple fetch (`qdata_get_single_tuple_from_list_id`) are not written twice. | The 19-line prototype lists `BUILDLIST_PROC`, `BUILDVALUE_PROC` and the three set operations and leaves out `HASHJOIN_PROC`, `MERGELIST_PROC`, `CONNECTBY_PROC`, `CTE_PROC` (`xasl.h:201-217`); it calls `qexec_execute_mainblock` / `qexec_execute_subquery_for_result_cache` itself and never fetches a single tuple (`xasl.h:633-680`). `precomp_owner_regu` also drives the parallel scan (checker `px_scan_checker.cpp:1222`, value injection `px_scan_task.cpp:130`), which reads it as "scalar": a table subquery needs its own owner field or a kind test there. |
| D2 | One predicate says "evaluating this may wait" (runs a query, calls a stored function, reads storage, a serial; not a sleep, which waits for no page or lock and keeps the scan's page as before: user decision of 2026-11-27, after the shell case cbrd_28163 that holds a heap page with `select id, sleep (1)`), and every place that evaluates a term or an expression with a page held asks it. | Four lists exist today and differ: the planner's key filter (correlated subquery only, `query_planner.c:3020`), the block's fixed scan (`XASL_NO_FIXED_SCAN`: serial, INDEX_CARDINALITY, ESTIMATED_*; no stored function), the page batch filter (`expr_regu_runs (EXPR_RUNS_QUERY)`, `expr_compile.c:3936`), the in-leaf GROUP BY (`qexec_gby_skip_regu_is_local`, `query_executor.c:29523`: serial, SLEEP, INDEX_CARDINALITY, stored function, linked XASL; ESTIMATED_* missing). |
| D3 | The term rule is applied at every producer of key filter terms and in the covering test. | Producers: `query_planner.c:3056`, `plan_generation.c:2268` (multi-range term), `plan_generation.c:2923` and `2951` (join terms pushed to the inner index scan). `query_planner.c:3073-3092` clears `index_cover` at the first remaining term that has no correlated subquery: a term moved out of the key filter must be skipped there as a correlated-subquery term is, or the scan stops being a covering scan. |
| D4 | The reader's link check fixes the left leaf in a mode that expects a deallocated page. | `pgbuf_fix (OLD_PAGE)` of a deallocated page asserts and sets `ER_PB_BAD_PAGEID` (`page_buffer.c:2585-2603`); the conditional fix at `btree.c:31101` uses `OLD_PAGE`, so a link a merge left stale aborts a debug server there today. |
| D5 | A confirmed stale link is not answered by starting again at the last key. | Prototype (`force_restart_from_root` on a mismatch): the descending query on the damaged index of `runH2-check-1` never ended (stopped by the job timeout); `PrevLinkCheck.mutant-restart-at-last-key` fails `Ends`. |
| D6 | No stored function is exempt from the block rule; PARALLEL_ENABLE only forbids SQL on the server-side connection. | `pl_execution_stack_context.cpp:54-68`; a Java function's URL connection is another transaction (CBRD-27579 body), and any call-out is a wait with the page held. |
| D7 | The fixed scan decision asks, for the block that keeps the page (the last block of the `scan_ptr` chain), what the first block is asked today: no `dptr_list`, no linked `aptr_list`, no object fetch with a subquery, no stored function. | `query_executor.c:23326-23343` reads `xasl->dptr_list` and `xasl->aptr_list` of the first block only; `qexec_execute_scan` (`query_executor.c:12853`) runs the inner block's `dptr_list` for each of its rows. `runN1-*`. All release lines that have the fixed heap scan (11.4.7 measured). |
| D8 | `qexec_execute_connect_by` opens its scan fixed only when the block may keep a page. | `query_executor.c:24635` passes `fixed = true` whatever the block's flags say. Release lines: code read on develop only. |
| D9 | A parallel scan worker starts no nested statement with its leaf or heap page held: the checker keeps such a block serial, or the worker lets the page go first. | `px_scan_task.cpp:1030` (`qexec_execute_dptr_list` in the worker), `px_scan_index_leaf_page_dispatcher.cpp:182`, `375` (the worker's leaf stays latched while its rows are evaluated); a stored function declared PARALLEL_ENABLE passes the checker (`px_scan_checker.cpp:290-300`). Develop only: the release lines have no parallel scan. |

Measured for D4/D5 (`runDesc-nocheck-1`, `runDesc-check-1`, local release builds, 400000 keys, about 1900 leaves): the link check costs 350.23M -> 350.68M server instructions for a full descending scan (+0.13%), nothing measurable for 10000 keys. `runH2-nocheck-1`: a key filter `c0 + SLEEP (14) > 0` alone (no subquery) holds the leaf long enough for the split to give up: descending 145 rows of 300.

## Options (decided: "preexec" for a subquery, round 2; "datafilter" for a stored function's term, rounds 3 and 4)

| Option | C1, C2, C5 | O1 lazy | O2 filter before heap | cfg |
|---|---|---|---|---|
| code (`reentry_under_leaf`) | violated | holds | holds | the mutants above |
| `preexec` | hold | violated | holds | `opt-preexec`, `witness-preexec-not-lazy` |
| `datafilter` | hold | holds | violated | `opt-datafilter`, `witness-datafilter-heap-first` |
| `yield` | hold | holds | holds | `opt-yield` |

## Runtime reproduction

Scratch `.git_ignored_dir/scratch/cbrd28421/` (drivers `drvA.sh`, `drvB.sh`, `drvC2.sh`; one private namespace
per run through `ns-run.sh`). Archive builds of develop `3f4816831` (debug = optdebug, release) and the release
install 11.4.7.1995; 4K pages; `page_latch_timeout_in_msecs=10000` unless stated.

| Run | Build | Result |
|---|---|---|
| `runA-debug-2` | debug | split case: `pgbuf_timed_sleep` `assert (0)`, server abort (INSERT thread in `btree_split_node` -> `btree_get_next_page`) |
| `runA-release-2` | release | split case: SELECT, the INSERT and an unrelated INSERT aborted with -836 / -72; an unrelated SELECT waited 16.5 s |
| `runA-release-default300` | release, default conf | the four sessions waited 303..309 s; four -836 / -72 |
| `runB-debug-2` | debug | vacuum case: vacuum worker `btree_vacuum_object` -> `btree_merge_node_and_advance` -> `assert (0)` |
| `runB-release-2`, `-3` | release | vacuum case: vacuum -836 first; the SELECT and two unrelated sessions aborted (run 2); 3 and 1 vacuum operations lost (`vacuum.c:3850`), index 13 and 12 keys for 10 and 11 rows |
| `runC-release-1`, `-2`, `-3` | release | split case with the left leaf full of committed keys: ascending scan 300 rows, descending scan 145 rows, also after a server restart; `checkdb` reports nothing |
| `runC-1147-2` | 11.4.7.1995 | the same: 320 / 145 rows; the INSERT whose latch timed out returned success and committed |
| `runSP-ctl-2`, `runSP-w-1` | release | `WHERE c0 >= 100299 AND f7 (c0) > 0`: the stored function term is a key filter (`iscan filtr: term[1]`); alone 8.06 s; with one single-row INSERT into the leaf 17.1 s and the INSERT aborted with -836 / -72 (`drvSP.sh`) |
| `run28380-base-1`, `run28380-proto-1` | local release builds of `3f4816831` (`~/release/CUBRID-cbrd28380-base`, `-proto`; libcubridcs `2712495e8e06` / `193e2ad54a42`, libcubrid `fb4b563a56be` both) | CBRD-28380 repro 1: base 15.6 s with the UPDATE aborted (-836); with `XASL_NO_FIXED_SCAN` set in `pt_stored_procedure_to_regu` (prototype, worktree `cbrd28380-proto`, not committed) 3.07 s, no error |
| `runAB-base-1`, `runAB-proto-1` | the same two builds | server `instructions:u`, prototype / base: heap scan calling a function for 20000 of 200000 rows 0.954 (aggregate), 0.955 (list), 0.951 (in WHERE); for 200 rows 0.886, 0.885; covered index scan 1.048 (20000 calls), 1.002 (200 calls); a block with no function 1.000 (`drvAB.sh`) |
| `runA-base-l1`, `runA-proto-l1` | the two local builds; prototype libcubrid `c151e380ed20` (19 lines in the precompute loop of `qexec_execute_mainblock_internal`: an aptr subquery linked to a regu variable with no `precomp_owner_regu` runs there too) | split case of CBRD-28421: base four -836, 20 s; prototype no error, the SELECT 5.05 s (its SLEEP), the INSERT 0.07 s |
| `runQ-base-1`, `runQ-proto-1` | the same | 10 statements (NOT IN, IN, NOT IN over a NULL, > ALL, < SOME, ALL over an empty set, two correlated to the scanning block, two correlated only to the block above it): same rows on both. A term with a subquery correlated to the scanning block is `sargs`, not `filtr`. Prototype only: a subquery no key reaches runs (0.04 s -> 4.03 s with a SLEEP inside), and so does one behind a short-circuited OR (0.04 s -> 4.03 s) (`drvQ.sh`) |
| `runPerf-release-1` | release | a key filter term against the same term as a data filter (`b + c * 0`), 100000 keys of which 99000 are rejected: 118.0M -> 137.6M instructions (+16.6%); a function term over 5000 keys: +5.8% when every key passes, +24% when every key is rejected, wall 0.358 -> 0.387 s and 0.321 -> 0.329 s |

## Census of the entry paths (decision Q4; optdebug `3f4816831` + counting patch, libcubrid `ca51dea0ab1f`)

The patch (worktree `cbrd28421-census`, not for merge) writes one line and one call stack for each (kind, call site,
pages held) of a process when a thread that holds a page starts a linked subquery (`EXECUTE_REGU_VARIABLE_XASL`), a
correlated subquery list (`qexec_execute_dptr_list`), a stored function call (`fetch.c` `TYPE_SP`), a serial, an
index-statistics function or SLEEP (`fetch_peek_arith`). Runs: CTP sql `sql-20261126T115354Z-2753929` (TC ref develop,
16 shards, 17912 cases executed; 16966 OK and 62 NOK counted, shard 11's 884 verdicts not counted: stopped by the
crash-loop watchdog at its last case on 25 `cub_cas` cores in the parser's tree walk; 7 server cores at three asserts
that are not in the patch: `resource_tracker::pop_track`, `scan_init_indx_coverage`, `fetch_op_to_number`; not
analyzed) and medium `medium-20261126T115353Z-2753928` (975/975). 19 server processes wrote 50 distinct keys.

| # | Page held (where fixed) | Nested statement | Holder path | Status |
|---|---|---|---|---|
| P1 | B-tree leaf (`btree_find_boundary_leaf`, `btree_advance_and_find_key`) | linked subquery | key filter: `eval_key_filter` <- `btree_apply_key_range_and_filter` | CBRD-28421 (C2, `mutant-code-reentry-*`) |
| P2 | B-tree leaf (same) | stored function | key filter | decision Q2-SP (term rule) |
| P3 | heap page (`heap_next_internal`, `heap_page_list_fix_next`) | stored function | fixed heap scan: select list (`qexec_end_one_iteration`), data filter (`eval_data_filter` <- `scan_next_heap_scan_rows`) | CBRD-28380 (block rule) |
| P4 | B-tree leaf or root (`btree_fix_root_with_info`, `btree_find_boundary_leaf`) | stored function | covered leaf visit: `qexec_covered_visit` <- `btree_gby_skip_visit` | block rule |
| P5 | heap page (`heap_page_list_fix_next`) | correlated subquery list, linked subquery (call sites `fetch.c:1778`, `1801`, `query_evaluator.c:2240`, `2265`, `2388`, `query_opfunc.c:5931`), object fetch with a subquery (`qexec_execute_obj_fetch`) | the inner block of a join whose scans are all heap scans: `qexec_execute_scan` runs that block's `dptr_list`, and the fixed scan decision reads `dptr_list` and the linked `aptr_list` of the first block only (`query_executor.c:23326-23343`; the index branch at `23300` does read the innermost block) | D7; `runN1-*` |
| P6 | heap page of the row looked up (`heap_prepare_object_page`) | stored function in the data filter | `qexec_execute_connect_by` opens its scan with `fixed = true` whatever the block says (`query_executor.c:24635`) | D8; code read, census 1 key |
| P7 | B-tree leaf (`px_scan_index_leaf_page_dispatcher.cpp:182`, `375`; `btree_advance_and_find_key`), heap page (`heap_next_internal`) | correlated subquery list (`px_scan_task.cpp:1030`), stored function in the output list (`qdata_collect_tuple_values`) | a parallel scan worker: it keeps its leaf (or heap page) while it evaluates the page's rows | D9, develop only (no parallel scan in the release lines); code read, not reproduced |
| P8 | temp file page of a list (`file_alloc`, `qmgr_get_old_page`, `qmgr_get_old_page_read_only`) | every kind, serial too (more than half of the keys) | the list a block writes or reads | outside C2 (decision Q7): only the query's own threads fix such a page, and a nested statement runs no parallel scan |

Not seen in CTP with a heap or B-tree page held: a serial, an index-statistics function, SLEEP. In the smoke of the
patch (`census-smoke/smoke.sh`, SA mode) SLEEP and `INDEX_CARDINALITY` in a key filter are evaluated with the leaf held
(`sleep|fetch.c:832|10@btree.c:29083`, `stat|fetch.c:829|10@btree.c:29083`): `XASL_NO_FIXED_SCAN` does not reach the
key filter (D2).

P5 at runtime (`runN1-*`, `page_latch_timeout_in_msecs=10000`; `f6` runs `SELECT SLEEP (3)` then `SELECT COUNT(*) FROM t2`):
`SELECT /*+ ordered use_nl */ a.c, (SELECT f6 () + b.c FROM db_root) FROM t3 a, t2 b WHERE b.c + 0 = a.c + 0` with
`UPDATE t2 SET c = c WHERE c = 10` started one second later.

| Build | SELECT | UPDATE | -836 in the server log |
|---|---|---|---|
| develop `3f4816831` release (`CUBRID-cbrd28380-base`) | 15.84 s, 1 row | 14.83 s, aborted (-72) | 1 |
| the same + the stored function block flag prototype (`CUBRID-cbrd28380-proto2`) | 15.82 s | 14.81 s, aborted | 1 |
| 11.4.7.1995 release | 13.82 s | 12.81 s, aborted | 1 |
| control, one table (`... FROM t2 b WHERE b.c + 0 = 1`), base and proto2 | 3.05 s, 3.04 s | 0.06 s, 0.02 s, 1 row | 0 |

The stored function sits in the subquery's block, so the block flag lands there and the join's inner block keeps its
fixed scan.

P8, the case checked for Q7 (`runList-base-1..4`, develop `3f4816831` release, `parallelism=4`; runs 3 and 4 with
`parallel_scan_page_threshold=32`; `c` is a CTE of 300000 rows, 223 list pages, read by the outer block and by the
nested statement): with the outer list scan serial (`rownum <= 1000000`), the nested scan of the same list is serial for
a subquery run at its first evaluation (`c1.a < 150000 or c1.b >= all (select c2.b from c c2 where c2.b < 5)`, 299399
rows counted, 0.22 s), for `in` (150750, 0.19 s) and for a correlated subquery (3, 0.10 s); no -836. The checker marks
every spec under a linked `aptr_list` without `precomp_owner_regu`, a `dptr_list`, `bptr_list`, `fptr_list` and
`scan_ptr` `ACCESS_SPEC_FLAG_NO_PARALLEL_SCAN`; a subquery with `precomp_owner_regu` runs before the block's scans
open. Seen beside it and not part of this spec: with the outer list scan parallel (threshold 32), the workers'
correlated subquery reads the CTE list as empty and the statement counts 0 instead of 3 (`runList-base-3` `q1`).

## Dead expressions (pass cfg)

| Line | Why never evaluated | Dead in |
|---|---|---|
| LeafLatchReentry.tla:108 | `KeepWait`: frame condition under a body listed in this table | live, main, opt-datafilter, opt-preexec-subquery, opt-yield, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:109 | `KeepScan`: frame condition under a body listed in this table | live, opt-preexec-subquery, scale-2-queries |
| LeafLatchReentry.tla:110 | `KeepScan`: frame condition under a body listed in this table | live, opt-preexec-subquery, scale-2-queries |
| LeafLatchReentry.tla:111 | `KeepGhost`: frame condition under a body listed in this table | live, main, opt-datafilter, opt-preexec-subquery, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:112 | `KeepGhost`: frame condition under a body listed in this table | live, main, opt-datafilter, opt-preexec-subquery, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:117 | `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`) | scale-2-queries |
| LeafLatchReentry.tla:118 | `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`) | scale-2-queries |
| LeafLatchReentry.tla:119 | `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`) | scale-2-queries |
| LeafLatchReentry.tla:121 | `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`) | scale-2-queries |
| LeafLatchReentry.tla:122 | `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`) | scale-2-queries |
| LeafLatchReentry.tla:123 | `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`) | scale-2-queries |
| LeafLatchReentry.tla:124 | `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`) | scale-2-queries |
| LeafLatchReentry.tla:125 | `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`) | scale-2-queries |
| LeafLatchReentry.tla:126 | `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`) | scale-2-queries |
| LeafLatchReentry.tla:135 | `Release`: the release before a nested statement (`DfUnfix`, `YUnfix`) or the handover of a path the cfg does not take | live, main, opt-datafilter, opt-preexec-subquery, opt-yield, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:138 | `Release`: the release before a nested statement (`DfUnfix`, `YUnfix`) or the handover of a path the cfg does not take | live, main, opt-datafilter, opt-preexec-subquery, opt-yield, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:140 | `Release`: the release before a nested statement (`DfUnfix`, `YUnfix`) or the handover of a path the cfg does not take | live, main, opt-datafilter, opt-preexec-subquery, opt-yield, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:141 | `Release`: the release before a nested statement (`DfUnfix`, `YUnfix`) or the handover of a path the cfg does not take | live, main, opt-datafilter, opt-preexec-subquery, opt-yield, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:142 | `Release`: the release before a nested statement (`DfUnfix`, `YUnfix`) or the handover of a path the cfg does not take | live, main, opt-datafilter, opt-preexec-subquery, opt-yield, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:143 | `Release`: the release before a nested statement (`DfUnfix`, `YUnfix`) or the handover of a path the cfg does not take | live, main, opt-datafilter, opt-preexec-subquery, opt-yield, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:144 | `Release`: the release before a nested statement (`DfUnfix`, `YUnfix`) or the handover of a path the cfg does not take | live, main, opt-datafilter, opt-preexec-subquery, opt-yield, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:149 | `Unfix`: the branch for a page the thread fixed twice: only the code mutant `reentry_under_leaf` re-fixes the outer leaf inside the subquery | live, main, opt-datafilter, opt-preexec-subquery, opt-yield, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:170 | `QStart`: the branch of an option or kind the cfg does not run (one option per cfg; `opt-*` and `Kinds`) | opt-datafilter, opt-yield |
| LeafLatchReentry.tla:171 | `QStart`: the branch of an option or kind the cfg does not run (one option per cfg; `opt-*` and `Kinds`) | opt-datafilter, opt-yield |
| LeafLatchReentry.tla:172 | `QStart`: the branch of an option or kind the cfg does not run (one option per cfg; `opt-*` and `Kinds`) | opt-datafilter, opt-yield |
| LeafLatchReentry.tla:173 | `QStart`: the branch of an option or kind the cfg does not run (one option per cfg; `opt-*` and `Kinds`) | opt-preexec-subquery |
| LeafLatchReentry.tla:174 | `QStart`: the branch of an option or kind the cfg does not run (one option per cfg; `opt-*` and `Kinds`) | opt-preexec-subquery |
| LeafLatchReentry.tla:188 | `Return`: the helper of a stored function comes back: cfgs that run kind "subquery" only | opt-preexec-subquery |
| LeafLatchReentry.tla:189 | `Return`: the helper of a stored function comes back: cfgs that run kind "subquery" only | opt-preexec-subquery |
| LeafLatchReentry.tla:190 | `Return`: the helper of a stored function comes back: cfgs that run kind "subquery" only | opt-preexec-subquery |
| LeafLatchReentry.tla:191 | `Return`: the helper of a stored function comes back: cfgs that run kind "subquery" only | opt-preexec-subquery |
| LeafLatchReentry.tla:192 | `Return`: the helper of a stored function comes back: cfgs that run kind "subquery" only | opt-preexec-subquery |
| LeafLatchReentry.tla:205 | `OEval`: the branch of `Mode = "code"` (mutants only) or of an option the cfg does not run | live, main, opt-datafilter, opt-preexec-subquery, opt-yield, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:207 | `OEval`: the branch of `Mode = "code"` (mutants only) or of an option the cfg does not run | opt-preexec-subquery, opt-yield |
| LeafLatchReentry.tla:208 | `OEval`: the branch of `Mode = "code"` (mutants only) or of an option the cfg does not run | live, main, opt-datafilter, opt-preexec-subquery, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:215 | `DfUnfix`: option "datafilter", or a stored function under "preexec": cfgs that run neither | opt-preexec-subquery, opt-yield |
| LeafLatchReentry.tla:216 | `DfUnfix`: option "datafilter", or a stored function under "preexec": cfgs that run neither | opt-preexec-subquery, opt-yield |
| LeafLatchReentry.tla:217 | `DfUnfix`: option "datafilter", or a stored function under "preexec": cfgs that run neither | opt-preexec-subquery, opt-yield |
| LeafLatchReentry.tla:218 | `DfUnfix`: option "datafilter", or a stored function under "preexec": cfgs that run neither | opt-preexec-subquery, opt-yield |
| LeafLatchReentry.tla:219 | `DfUnfix`: option "datafilter", or a stored function under "preexec": cfgs that run neither | opt-preexec-subquery, opt-yield |
| LeafLatchReentry.tla:224 | `YUnfix`: option "yield": the comparison cfg `opt-yield` only (round 2 chose "preexec") | live, main, opt-datafilter, opt-preexec-subquery, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:225 | `YUnfix`: option "yield": the comparison cfg `opt-yield` only (round 2 chose "preexec") | live, main, opt-datafilter, opt-preexec-subquery, scale-2-queries, scale-4-leaves |
| LeafLatchReentry.tla:325 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| LeafLatchReentry.tla:326 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| LeafLatchReentry.tla:327 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| LeafLatchReentry.tla:328 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| LeafLatchReentry.tla:329 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| LeafLatchReentry.tla:330 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| LeafLatchReentry.tla:331 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| LeafLatchReentry.tla:332 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| LeafLatchReentry.tla:333 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| LeafLatchReentry.tla:334 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| LeafLatchReentry.tla:335 | `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg | live, scale-2-queries |
| PrevLinkCheck.tla:86 | `Repair`: the branch of a database with no stale link (`Stale = FALSE`) or of one the cfg does not reach | healthy-code |
| PrevLinkCheck.tla:98 | `Split`: the branch that leaves the next leaf's link unrepaired: `Stale = FALSE` in the cfg | healthy-code |
| PrevLinkCheck.tla:123 | `Read`: the leaf read holds no key below the last one returned: only after the scan started again at its last key (a failed conditional latch under `OnStale` "error" or "restart"); under "below" every leaf it enters holds such a key | opt-below, opt-below-live |
| PrevLinkCheck.tla:141 | `Move`: the branch of the other `OnStale` value or of `Mutant = "trust_link"`: one value per cfg | healthy-code |
| PrevLinkCheck.tla:142 | `Move`: the branch of the other `OnStale` value or of `Mutant = "trust_link"`: one value per cfg | healthy-code |
| PrevLinkCheck.tla:153 | `Reloc`: the branch of the other `OnStale` value: `OnStale = "below"` in `opt-below*` only, "restart" in the mutant and `healthy-code` only | healthy-code, live, main, opt-below, opt-below-live, scale-5-pages |
| PrevLinkCheck.tla:154 | `Reloc`: the branch of the other `OnStale` value: `OnStale = "below"` in `opt-below*` only, "restart" in the mutant and `healthy-code` only | healthy-code, live, main, scale-5-pages |
| PrevLinkCheck.tla:155 | `Reloc`: the branch of the other `OnStale` value: `OnStale = "below"` in `opt-below*` only, "restart" in the mutant and `healthy-code` only | opt-below, opt-below-live |
| MergeUndo.tla:108 | `KeepTree`: frame condition under a body listed in this table | code-no-dealloc-error |
| MergeUndo.tla:110 | `KeepScan`: frame condition under a body listed in this table | code-no-dealloc-error |
| MergeUndo.tla:116 | `MSet`: frame condition under a body listed in this table | code-no-dealloc-error, live, main, scale-4-leaves |
| MergeUndo.tla:117 | `MSet`: frame condition under a body listed in this table | code-no-dealloc-error, live, main, scale-4-leaves |
| MergeUndo.tla:153 | `MFixN`: the design's step; the engine at `21596a7295` (`Mutant = "code"`) fixes the next leaf in `MLink` | code-no-dealloc-error |
| MergeUndo.tla:174 | `MLink`: the next leaf's latch times out at STEP 12: the code's path (`mutant-code-latch-timeout`, `mutant-late-fix`); the design holds the leaf since `MFixN` | live, main, scale-4-leaves |
| MergeUndo.tla:176 | `MLink`: the next leaf's fix is interrupted at STEP 12: the code's path; the design holds the leaf since `MFixN` | live, main, scale-4-leaves |
| MergeUndo.tla:200 | `MAbort`: the undo of the next leaf's link: only after `file_dealloc ()` failed, a fault this cfg does not have | code-no-dealloc-error |
| MergeUndo.tla:201 | `MAbort`: the undo of the next leaf's link: only after `file_dealloc ()` failed, a fault this cfg does not have | code-no-dealloc-error |
| MergeUndo.tla:269 | `SMove`: the damaged-index error: the violation of C10 (`mutant-code-dealloc-error`, `mutant-early-unfix`) | code-no-dealloc-error, live, main, scale-4-leaves |
| MergeUndo.tla:270 | `SMove`: the damaged-index error: the violation of C10 (`mutant-code-dealloc-error`, `mutant-early-unfix`) | code-no-dealloc-error, live, main, scale-4-leaves |
| MergeUndo.tla:300 | `SWait2`: the last key is no longer in the leaf the scan left (`btree.c:31406` `BTREE_KEY_BIGGER`): needs a split of that leaf, which this module does not have (`PrevLinkCheck` does); dead at the scale bound too | code-no-dealloc-error, live, main, scale-4-leaves |

## Bounds and limits

- TLC: 1 query, 1 splitter, 1 merger, 3 leaves, `MaxGiveUp = 1`; scale: 4 leaves with `MaxGiveUp = 2`, and 2 queries on 2 leaves. C1..C4 are per-thread or per-operation properties, so the second query adds interleavings, not a new kind of step.
- Apalache (`LeafLatchReentryInd.apalache-indinv.cfg`, `PrevLinkCheckInd.apalache-indinv.cfg`): written for 2 queries, 1 splitter, 1 merger, 3 leaves, every `MaxGiveUp`, and for 4 pages, 6 keys, every `MaxOps`; neither check ends (`## Result`).
- The tree shape is fixed: a split or merge changes no page set; C3 is the ghost `prevStale`, and what a stale link
  does to a descending scan is shown at runtime (`runC-*`), not in the model.
- Latch promotion (`pgbuf_promote_read_latch`) is not modeled: the splitter and a merging traversal take the root
  WRITE from the start (the restart path), a merge-testing traversal takes it READ.
- The outer scan holds one leaf and moves to no other leaf; the subquery scans left to right from the first leaf and
  may stop in any leaf.
- The page a query holds at the evaluation is a leaf; the heap page of a fixed heap scan (CBRD-28380) and the leaf of a covered leaf visit are the same shape (a page held READ, a writer queued for it, the helper reading it) and are not modeled apart. A stored function is called once per query here.
- A serial or an index-statistics function in a key filter is not modeled.
- `PrevLinkCheck`: 4 pages, 6 keys, 3 splits or merges, 1 failed conditional latch (scale: 5 pages, 7 keys, 4, 2); every key stays in the tree (no insert or delete, only splits and merges move keys); the root descent for key k ends in `own[k]`; `healthy-code` shows the code is right while no link is stale.

## Result

미완 (2026-11-26), closed so by decision Q8. No whole-directory `RESULT: OK`: every TLC cfg gives its expected result, the Apalache
inductive check of neither module ends.

- TLC 1.8.0, per-module runs after each module's last edit (cubrid-tla P76), 0 failed:
  - `LeafLatchReentry.tla` (sha256 `b361a2c7ff28`), 21 cfgs: runs `CBRD-28421-20261126-212019-2891181` (main),
    `CBRD-28421-20261126-212043-2891947` (19 cfgs) and `CBRD-28421-20261126-212739-2900909` (`scale-2-queries`,
    after its `uncovered-ok` line). Main 641096 states / 256076 distinct, depth 32; `live` (`Finishes`)
    268983/114497; `scale-4-leaves` 2510726/983352, depth 34; `scale-2-queries` 3069509/1023858, depth 44; options
    `opt-preexec-subquery` 428969/172089, `opt-datafilter` 394892/157068, `opt-yield` 619794/248058. Mutants
    rejected: `mutant-code-reentry-deadlock` and `mutant-code-sp-deadlock` (deadlock, depth 14),
    `mutant-code-reentry-order` (`NoReverseWait`), `mutant-code-reentry-nested` and `mutant-code-sp-nested`
    (`NoLatchAtNested`), `mutant-code-skip-prev-link` and `mutant-code` (`ChainConsistent`), `mutant-rerun-subq`
    (`SubqAtMostOnce`). Seven witnesses reached.
  - `PrevLinkCheck.tla` (sha256 `3ac27100ed91`; rewritten on 2026-11-26 with `own`, the leaf of each key, in place
    of a set of keys per leaf, and no CHOOSE: the same distinct-state counts as before), 12 cfgs: run
    `CBRD-28421-20261126-212734-2900352`. Main 11506/4436, depth 15; `scale-5-pages` 638923/193414; `opt-below`
    13899/5789; `healthy-code` 4906/2120. Mutants rejected: `mutant-code-trust-link-move` (`NoWrongMove`),
    `mutant-code-trust-link-answer` (`Complete`), `mutant-restart-at-last-key` (liveness `Ends`). Three witnesses
    reached.
  - IndInv is in the INVARIANTS of every pass cfg, so it holds on every state TLC reached at these bounds.
- Apalache 0.62.4, IndInv inductive: **not obtained**.
  - `LeafLatchReentryInd.apalache-indinv`: the four conjunct groups each ran into the 1500 s limit with 2 queries
    (runs `CBRD-28421-split-20261126-204443-26998{08,10,12,14}-*`), and into 1200 s with 1 query (scratch copy);
    none got past the checks of the first state.
  - `PrevLinkCheckInd.apalache-indinv`: both groups ran into 1500 s (runs `...-2699816-1of1`, `...-2699820-1of1`),
    stopping at one conjunct of `ScanOK` after `Start`; the rewritten module stops at the same conjunct.
  - `--smt-encoding=funArrays` answers in about a minute, but its counterexample's first state violates `KeysOK`
    (keys in no leaf), so its verdicts are not used.
- TLAPS 요청 없음.
- Engine: develop `3f4816831` archive builds (debug, release), local release builds of the same sha (`## Runtime
  reproduction`), release install 11.4.7.1995, optdebug build with the counting patch (`## Census of the entry paths`).

### MergeUndo (2026-11-27)

TLC and Apalache: every cfg of `MergeUndo*` gives its expected result. Trace validation: not done, so the module
is 미완 by cubrid-tla P50 (the two fault branches need a latch timeout and a failing `file_dealloc ()`; the
latch-timeout branch is covered by the runtime reproduction above instead).

- Run `CBRD-28421-20261127-222746-2530778` (`tools/tla/tla-check --only 'MergeUndo*'`, started after the last edit of the module and its
  cfgs, 0 failed). `MergeUndo.tla` sha256 `d21eee26981f`, `MergeUndoInd.tla` `18e34baa2eaa`.
- TLC 1.8.0: main 76101 states / 31650 distinct, depth 36; `scale-4-leaves` 1770016 / 644780, depth 49; `live`
  (`Ends`) 11890 / 5051; `code-no-dealloc-error` 45387 / 18569. Mutants rejected: `mutant-code-latch-timeout`,
  `mutant-late-fix`, `mutant-timeout-error` (`NoLatchLoss`), `mutant-code-dealloc-error`, `mutant-early-unfix`
  (`NoFalseError`, depth 13). Five witnesses reached. IndInv is in the INVARIANTS of the main and scale cfgs.
- Apalache 0.62.4: `MergeUndoInd.apalache-indinv` passed in 566 s: IndInv is inductive for 3 leaves, 6 keys, 2 scans,
  every fault set, every `MaxOps` and `MaxLatchFail`.
- TLAPS 요청 없음.
- Engine: `99f4dd5796` (optdebug libcubrid `818b60b221fc`, release `68ce4114d278`).

## NextLeafRelease: a parallel index scan whose workers hold no leaf (CBRD-28426, 2026-12-01)

Decision of 2026-12-01 (user): an index scan whose block starts another scan or statement for a row (the outer scan
of a join, a block with a correlated subquery or a stored procedure call) is no longer kept serial. It stays
parallel, and its workers let their leaf go before a row leaves them. `NextLeafRelease.tla` is the ascending walk of
the dispatcher without the latched frontier leaf; the descending walk already walked without it (`PrevLinkCheck`).

### Claim and sources

| Id | Claim | Kind | Source |
|---|---|---|---|
| C11 | An ascending parallel walk that lets its leaves go hands every key the snapshot sees to exactly one worker, with splits, merges, inserts and vacuum between two leaves. | safety | user decision 2026-12-01 ("병렬로 하되 래치를 놓고 밑으로 평가하러 가게"); serial resume `btree_range_scan_resume ()` |
| C12 | The walk fixes as its next leaf only a page that is a leaf of the index then. | safety | `leaf_page_dispatcher::dispatch_next_leaf ()` comment "the frontier is still latched by its worker, so vacuum cannot merge this right leaf into it and free it" (what the release mode gives up) |
| C13 | The walk ends. | liveness | CBRD-28421 "Expected Result" |

### Refinement map (model -> code, engine worktree CBRD-28426 after `fdc9af9246`)

| Model | Code | One step because |
|---|---|---|
| `HandOut(p, K)` | `leaf_page_dispatcher::dispatch_next_leaf ()` under `m_leaf_mutex` (fix of the leaf, `save_last_leaf ()`, `m_current_leaf_vpid`), then `leaf_slot_walker::read_leaf ()` of the worker | the leaf is READ latched from the dispatcher's fix to the end of `read_leaf ()`, so no writer changes it between the two; the worker's rows leave it after the unfix |
| `lastPg`, `lastVer`, `lastKey`, `cur` | `m_last_leaf_vpid`, `m_last_leaf_lsa`, `m_last_key`, `m_current_leaf_vpid` | written under `m_leaf_mutex` only |
| `ver[p]` | the page LSA (`pgbuf_get_lsa ()`) | every change of a leaf is logged on it; `pgbuf_dealloc_page ()` logs `RVPGBUF_DEALLOC` on the freed page |
| `WalkLink` | `leaf_page_dispatcher::fix_next_leaf ()` | the last leaf is fixed READ, its LSA compared, and the right leaf fixed before it is unfixed: a split or merge needs the last leaf's WRITE latch to change its right link |
| `WalkResume` | `leaf_page_dispatcher::resume_after_last_key ()` (`btree_locate_key_from_saved_leaf ()`, or `descend_to_first_leaf ()` when no key was handed out) | the leaf found is READ latched when its slot is read |
| `Split`, `Merge` | `btree_split_node ()`, `btree_merge_node ()` | under the WRITE latches of the leaves they change |
| `Change(k)` | insert of a key, vacuum of a key the snapshot does not see | under the leaf's WRITE latch |

A key with an overflow chain is not in this model: its objects are read by claims that find the key again and go on
after the last object handed out (`overflow_drain_fsm::read_key_chain ()`, `btree_ovf_locate_after_oid ()`), the
serial scan's way for a key it did not finish (`btree_range_scan_select_visible_oids ()`, CBRD-27401).

### Properties, mutants, witnesses

| Cfg | Expect | Shows |
|---|---|---|
| `NextLeafRelease.cfg` | pass | `NoDup`, `Complete` (C11), `NoBadPage` (C12), `IndInv` on every reachable state |
| `NextLeafRelease.live.cfg` | pass | `Ends` (C13) |
| `NextLeafRelease.scale-5-pages.cfg` | pass | 5 pages, 6 keys, 5 changes |
| `NextLeafRelease.mutant-trust-link-skips.cfg` | violation `Complete` | the saved right link without the LSA check passes the leaf a split put before it |
| `NextLeafRelease.mutant-trust-link-freed.cfg` | violation `NoBadPage` | ... and reads a page a merge freed |
| `NextLeafRelease.mutant-resume-at-key.cfg` | violation `NoDup` | a resume at the saved key, not after it, hands the key out twice |
| `NextLeafRelease.witness-done.cfg` | violation `NotDone` | a walk ends |
| `NextLeafRelease.witness-resumed.cfg` | violation `NotResumedWithKeys` | a walk that found its key again ends with every key |

### Dead expressions (pass cfgs)

| Line | Why never evaluated | Dead in |
|---|---|---|
| NextLeafRelease.tla:117 | `HandOut` under `WalkResume` with keys after the saved key: the leaf handed out holds a key there, so the branch of a leaf with no key is not taken at that call | main, live, scale-5-pages |
| NextLeafRelease.tla:136 | `WalkLink`: the saved right link names a page that is no leaf: only under `Mutant = "trust_link"` | main, live, scale-5-pages |
| NextLeafRelease.tla:137 | `WalkLink`: the same branch | main, live, scale-5-pages |

### Bounds and limits

- 4 pages, 5 keys of which 2 the snapshot sees, 4 splits, merges, inserts or removals (scale: 5, 6 of which 3, 5).
- One dispatcher step hands a leaf out and has it read; the workers' rows are outside the model (they hold no page).
- TLC only. No Apalache inductive cfg and no trace validation were written for this module; `IndInv` is checked on
  reachable states.

### Result (2026-12-01)

- TLC 1.8.0, `tools/tla/tla-check --only 'NextLeafRelease*'`, run `CBRD-28421-20261201-170351-2446720`, after the
  module's last edit (sha256 `703f7a376951`): `RESULT: PARTIAL`, 0 failed of 8 cfgs. Main 252536 states / 129175 distinct,
  depth 11; `live` (`Ends`) 24345/13784; `scale-5-pages` 13966123/6705984, depth 13. Mutants rejected:
  `mutant-trust-link-skips` (`Complete`), `mutant-trust-link-freed` (`NoBadPage`), `mutant-resume-at-key` (`NoDup`).
  Witnesses reached: `witness-done`, `witness-resumed`.
- Not done: an Apalache inductive cfg and trace validation of this module; the whole directory was not run again.
- Runtime (engine worktree after `fdc9af9246`, optdebug libcubrid `b8a16da62902`, release `ae942148f9d6`;
  `.git_ignored_dir/scratch/cbrd28421/rv13/`): `h/drvPxRel4.sh` (16 statements, parallel = no_parallel_scan; 7 reader
  sessions against 6 writer sessions for 60 s, no result differs) and `h/drvRing.sh` (a parallel index scan joined to
  its own index against INSERTs that split its leaves: -836 15 on the merge base `f638ca0958`, 0 on this build), also
  with `use_system_malloc=yes` and `MALLOC_CHECK_=3`.
