# PeekReprFetch — a scan reads rows it peeked while a representation fetch may let go of their page

Code: develop `260f0ef2c6` (worktree `~/dev/cubrid-worktree/cbrd-29127`, branch `CBRD-29127`); PR 9307 head
`ab302581c6` (CBRD-29097: the statistics scans' copy and fault injection 900001). Issue: CBRD-29127.

trace-exempt: design rounds before the fix exists; the implementation's trace validation (cubrid-tla step 8) replaces this line before landing

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | No read of a row's record or values goes through a pointer into the heap page after this thread let the page go, unless the page is back in the same frame with the same LSA (no stale read; no crash on a moved record). | CBRD-29127 Description and Actual Result (`heap_classrepr_get_from_cache` assert on a moved record); `page_buffer.c:13404-13409` (pgbuf_ordered_fix Note2: "caller is responsible to check this flag"); `expr_batch.h:97-101` (a chunk whose page was let go is handed back) |
| C2 | The heap scan (row path, batch) and the fixed index scan's heap step return each row the filter keeps exactly once and no other row, whatever let-go, page change, frame move, fallback, restart or re-get happens. | CBRD-29127 Expected Result ("SELECT가 6행을 반환한다"); `docs/tla/CBRD-27361-page-batch-walk` C1; widened to the index path by round 1 Q5/Q6 (2026-12-18) |
| C3 | A record is copied for its read only when that read fetches a representation (no per-row copy). | design (cpp-perf-rules ALLOC-01, MEM: the copy is paid per representation switch, not per row); PR 9307 body ("나머지 행은 지금처럼 PEEK로 읽는다") |
| C4 | The row path redoes a row (and evaluates its filter again) only when its page changed or moved while it was let go; the index path gets a row again only then, and evaluates each row's filter once, as develop does (the lock path's own re-evaluation aside). | develop behavior: `scan_manager.c:6396,6601` and `px_scan_slot_iterator.cpp:137,159` restart only on `PGBUF_IS_PAGE_CHANGED`; `scan_next_index_lookup_heap` evaluates the filter once; widened to the index path by round 1 Q6; the index wording confirmed in round 2 Q8 (2026-12-18) |
| C5 | A chunk handed back to the row path (EXPR_BATCH_FALLBACK) leaves nothing of the chunk anywhere: no row of it went out before. | `expr_batch.h:270-273` ("a FALLBACK from any node leaves nothing of the chunk anywhere") |
| C6 | The representation cache references the batch plan holds are all released when the execution ends, on a normal end, an error, an interrupt and a session kill alike. | orchestrator round 1 answer Q3 (2026-12-18): the condition of option `hit`; wording confirmed in round 2 Q9; runtime check: optdebug CS, the class's cache entry `fcnt` back to 0 after each path |

## Decisions

| Constant | Settled value | Round | Struck (kept as mutants) |
|---|---|---|---|
| `InCall` | `producer`: `heap_attrinfo_read_dbvalues` copies a peeked record (`area_size < 0`) before a fetch, into memory its attribute cache owns, and reads the copy | 1 (Q1) | `caller` (PR 9307's shape; adopting sites only), `none` (develop) |
| `RowCheck` | `frame_lsa`: the row path and the px slot iterator redo a row when the watcher's frame pointer or the page LSA changed since the peek | 1 (Q2) | `lsa` (develop; `mutant-opt-producer-lsa`), `flag` (`mutant-opt-producer-flag`) |
| `BatchFix`, `PlanFilter` | `hit`, TRUE: the plan keeps a reference to every representation it learns until `expr_batch_plan_free`, refuses one the cache does not keep (`idx_incache < 0`), and every plan filters the walk by representation | 1 (Q3) | `resume` (`mutant-opt-resume-*`), `whole` (`mutant-opt-whole`), `none` (develop) |
| `FI` | `miss`: an own fault injection, number 900002 (PR 9307's 900001 is merged into it at rebase if 9307 lands first), at the two miss branches of `heap_classrepr_get_from_cache` that read the class record with no class page held | 1 (Q4) | `recache` (PR 9307's placement; fires on a hit: `mutant-opt-hit-fi-recache`) |
| `IndexFix` | `reget`: the index path (`scan_next_index_lookup_heap`, px `finish_heap_row`) checks the frame and LSA after the predicate read and after the rest read; on a change it gets the row again as a COPY and reads the predicate values from it (`scan_reread_locked_pred_values`), without evaluating the filter again | 2 (Q7) | `restart` (`mutant-opt-index-restart`), `precopy` (`mutant-opt-index-precopy`), `none` (develop; `mutant-develop-index`) |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `frame`, `lsa` | the BCB holding the heap page; `pgbuf_get_lsa (page)` | written by other threads only while this thread does not hold the page |
| `fixed`, `flag` | `scan_cache.page_watcher.pgptr` (NULL while let go), `page_watcher.page_was_unfixed` (`page_buffer.c` ordered fix unfix loop) | single owner (the scanning thread) |
| `ccache` | `heap_Classrepr` cache entry of the class: `cache_entry->repr[reprid]` (`heap_file.c:2592` `heap_classrepr_get_from_cache`) | under the entry mutex; a slot once filled stays while the entry is pinned (see fault table: decache) |
| `acache` | `HEAP_CACHE_ATTRINFO.read_classrepr` of `pred_attrs.attr_cache`, `rest_attrs.attr_cache`; last = `last_classrepr` | single owner |
| `StartRead` | the call of `heap_attrinfo_read_dbvalues[_lazy]` (`heap_file.c:14086`); option `caller`: the copy into the scan cache area before it (PR 9307 `read_peeked_row`) | no page access between the copy and the call |
| `RdHdr` | `OR_GET_MVCC_REPID (recdes->data)` (`heap_file.c:14114`) and the recache decision (`14117`, `heap_attrinfo_recache` `12604-12646`); option `producer`: the copy of a peeked record (`area_size < 0`) before `heap_classrepr_get` | under the held page |
| `RdFetchHeld` | `heap_classrepr_get` (`heap_file.c:12660`): a hit, or a miss whose conditional class-page fix succeeds (`heap_file.c:2655`) | no heap page released |
| `RdFetchLetGo`, `RdRefix` | a miss: `heap_classrepr_get_from_record` -> `heap_get_class_record` (`heap_file.c:37192`) -> `pgbuf_ordered_fix` of the class record page; its conditional latch fails, the heap page (later in VPID-group order) is unfixed, the class page fixed unconditionally, the heap page fixed again (`page_was_unfixed = true`); FI 900001 (`heap_attrinfo_recache_hold`, PR 9307) does the same through `pgbuf_ordered_callback` | release and re-fix are two steps; the environment runs between them |
| `RdVal` | `heap_attrinfo_read_dbvalues_with_oos_prefetch` (`heap_file.c:14134`) and `attr_info->inst_chn = or_chn (recdes)` (`14145`) | under the held page; OOS reads use `pgbuf_fix`, never an ordered fix (`oos_file.cpp`), so they release nothing |
| `EnvModify` | another transaction's update or insert on the page (`spage_*` compaction moves records; LSA advances) | under the page's write latch, only while this thread does not hold it |
| `EnvMove` | page replacement of the unfixed BCB and a later read into another BCB; the watcher's `pgptr` is the new frame | while unfixed (the ordered fix sets `prevent_dealloc`, not a pin) |
| `RPeek` | `scan_next_heap_scan_rows`: `heap_next`/`heap_prev` (PEEK or COPY), `LSA_COPY (&ref_lsa, ...)` (`scan_manager.c:6340-6383`); px: `heap_next_1page`, `m_ref_lsa` (`px_scan_slot_iterator.cpp:114-125`) | one record under the latch |
| `RPred`, `RChk1` | `eval_data_filter` (`scan_manager.c:6389`; px `:132`) then the check (`6395-6401`; px `:136-142`) | the filter's read is the model's read; no fix between it and the check |
| `RRest`, `RChk2` | rest read `scan_manager.c:6595` and its check `6600-6606`; px `:154-165` | as above |
| `ROut` | `fetch_val_list (rest_regu_list, PEEK)` (`6610`) and the tuple the caller builds from `val_list` | no fix between the read and the tuple |
| `Restart` | `is_peeking = COPY; COPY_OID (&curr_oid, &retry_oid); goto restart_scan_oid` | |
| `BLearnHeld`, `BLearnLetGo`, `BLearnRefix` | `scan_batch_collect_chunk` -> `expr_batch_plan_learn_repr` (`expr_batch.c:7568`) -> `heap_classrepr_get` (`7596`), with nothing collected (`scan_manager.c:10500-10529`); `hit`: the plan keeps the reference (`pins`; `heap_classrepr_free` in `expr_batch_plan_free`, not at `7690`) and refuses an `idx_incache < 0` representation | release and re-fix are two steps |
| `BCollect` | `heap_page_collect_visible` (`heap_file.c:9846`): records peeked (`area_size = -1`), stops at a representation outside `repids` (`10027-10044`); `PlanFilter` FALSE = a plan without `repid_set` (`expr_batch.c:4357`): `n_repids = 0` turns the filter off (`heap_file.c:9859`) | the walk runs under the page's read latch |
| `BEval`, `BEvChk` | `eb_run_chunk` row kids: `heap_attrinfo_read_dbvalues_lazy (pred_attr_cache)` per row (`expr_batch.c:5976`); `EvalCheck`: a test of `page_was_unfixed` after it (option `resume`) | |
| `BPost` | `expr_batch_run`: `page_was_unfixed` -> `eb_fallback` (`expr_batch.c:6593-6610`) | |
| `BProj`, `BPChk1`, `BPChk2`, `BEmit` | `scan_batch_project_consume` (`scan_manager.c:10671`) -> `scan_batch_row_values` (`10780`: predicate cache `10793`, rest cache `10806`) -> `expr_batch_proj_row` (pointed vectors) -> `st->emit`; the checks are option `resume`/`whole` | one row per step |
| `Fallback`, `RowFrom`, `AfterChunk` | `qexec_batch_scan_chain` `scan_batch_page_rowmode (s_id, true, chunk_start)` (`query_executor.c:19099`); px `m_slot_iterator.resume_after (chunk_start)` (`px_scan_task.cpp`) | |
| `IPeek` | `scan_next_index_lookup_heap` `heap_get_visible_version`/`heap_scan_get_visible_version` (`scan_manager.c:8974-8984`; PEEK when `scan_id->fixed`, the scan cache keeps the record's page); px `lookup_heap_row` (`px_scan_index_leaf_slot_walker.cpp:521-527`); `ref` = the watcher's frame and LSA after it | one record under the latch |
| `IPred`, `IFilt` | `eval_data_filter` (`scan_manager.c:9024`; px `finish_heap_row` `:567`) and `update_logical_result` | the filter's read is the model's read |
| `ILock`, `ILock2` | `mvcc_select_lock_needed`: `locator_lock_and_get_object_with_evaluation` gets the row again (PEEK) and `scan_reread_locked_pred_values` (`scan_manager.c:9049-9069`); `ref` taken again | |
| `IChk1`, `IChk2`, `IRp1`, `IRp2`, `IRr2` | option `reget`: before the rest read (`9204`; px `:584`) and after it, a frame or LSA change since `ref` gets the row again as a COPY and reads the predicate values from it (`scan_reread_locked_pred_values`), then the rest | |
| `IRest`, `IOut` | rest read `scan_manager.c:9204` / px `:584`; `fetch_val_list (PEEK)` and the tuple | |
| `Abort` | an error any read raises (header underflow, an OOS read, `heap_classrepr_get`, the ordered fix's re-fix) or an interrupt (query cancel; a session kill interrupts the query): the scan returns S_ERROR | |
| `Cleanup` | `qexec_clear_xasl` -> `qexec_clear_access_spec_list` (`query_executor.c:2326`) -> `scan_batch_keep_free` (`scan_manager.c:10425`) -> `expr_batch_plan_free` (`expr_batch.c:4383`): the plan's references go back; the plan never outlives one execution ("nothing of the batch outlives the execution", `scan_manager.c:10420`; P70 not applicable) | runs on every end of the execution |
| `EnvEvict` | `heap_classrepr_entry_alloc` reuses an entry whose `fcnt` is 0; the attribute caches hold it through a cached `last_classrepr` (`LastCached`) or a `read_classrepr` other than the last, the plan through `pins` | under the hash and entry mutexes |
| `EnvDecache` | `heap_classrepr_decache` -> `heap_classrepr_decache_guessed_last` (`heap_file.c:1769`): the entry leaves the hash chain though pinned; excluded by `EnvNoDecacheUnderClassLock` | |
| `stale`, `emitted`, `copies`, `fetches`, `badRestart`, `fbAfterEmit`, `chunkEmitted`, `ifilt`, `regets`, `aborted` | ghosts | |

## Properties

| Name | Kind | Claim |
|---|---|---|
| `TypeOK` | invariant | — |
| `NoStaleRead` | invariant | C1 |
| `ExactlyOnce` | invariant (at `ended` without an abort) | C2 |
| `CopyOnlyOnFetch` | invariant (outside the step between the caller's copy and the decision) | C3 |
| `NoNeedlessRestart` | invariant | C4 |
| `IndexFilterOnce` | invariant | C4 (index path) |
| `FallbackLeavesNothing` | invariant | C5 |
| `PinsReleased` | invariant (at `ended`) | C6 |
| `IndInv` | inductive invariant (`PeekReprFetchInd.apalache-indinv`, Apalache over every `MaxEnv`, both values of `EvalReads`, `Cacheable`, `LastCached`, `NeedsVec`, `Faults`, `FI` none/miss); its conjunct `IClaims` holds C1, C3-C6 and `IEmit`/`IFilter` C2 and C4's index part; in the main cfg's INVARIANTS | C1-C6 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| ordered-fix let-go on this thread | `RdFetchLetGo`/`RdRefix` (a read's fetch), `BLearnLetGo`/`BLearnRefix` (learning); a filter term that runs a query is declined by the batch (`expr_batch.c:2445-2456`) and is outside this model's row path (pre-existing, see Findings) |
| concurrent DML on the page | `EnvModify`, only while let go (a read latch is held otherwise) |
| page replacement | `EnvMove`, only while let go |
| MVCC: the row's visible version | fixed: `repr`, `qual`, the values never change for the snapshot; a COPY re-read reads the same version (`heap_next` with the same snapshot) |
| vacuum | not applicable: the page holds a row the snapshot sees (CBRD-27361 C3); vacuum never removes the visible version |
| decache of the class representation cache | environment assumption `EnvNoDecacheUnderClassLock` (ASSUME in the spec; accepted round 1 Q3): `heap_classrepr_decache` has one caller, `tx_transient_class_registry::decache_heap_repr`, run at the end of a transaction (`log_cleanup_modified_class_list`) or system operation (`log_sysop_abort`) that changed the class record; such a change holds SCH_M on the class, which the scan's IS/S class lock excludes. `mutant-decache` (EnvDecache) shows `hit` depends on it |
| reuse of an unpinned cache entry | `EnvEvict` (batch only: the row and index paths hold the representation in an attribute cache between its fetch and its use); `LastCached` FALSE in the main cfg |
| cache full | `Cacheable` FALSE: a loaded representation is not kept (`heap_classrepr_get_from_cache` returns a disk representation, `idx_incache = -1`) |
| error return, interrupt (query cancel, session kill), OOM | `Abort` at every step of a read (`Faults` TRUE in the pass cfgs); the scan ends and `Cleanup` runs; the producer copy's allocation failure is one such error (`ER_OUT_OF_VIRTUAL_MEMORY`, ALLOC-06) |
| conditional latch failure | is the let-go itself |
| crash, HA apply, checkpoint | not applicable: read-only scan; no durable write |
| nested statement | not applicable: the filter terms that start a statement are declined by the batch; the row path's are pre-existing (Findings) |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-develop-row` | develop: no copy, LSA check | `NoStaleRead`: the predicate read lets go, the page changes, the values are read from the moved record | C1 |
| `mutant-develop-batch-fi-recache` | develop batch with 900001 as PR 9307 places it | `NoStaleRead` (the issue's stack) | C1 |
| `mutant-develop-batch-nofilter` | develop batch, a plan without `repid_set`, no fault injection | `NoStaleRead` | C1 |
| `mutant-develop-batch-fullcache` | develop batch, the cache cannot keep the learned representation | `NoStaleRead` | C1 |
| `mutant-producer-only-develop-checks` | the producer's copy alone, develop's checks | `NoStaleRead` | C1 |
| `mutant-opt-producer-lsa` | Q2 option `lsa` | `NoStaleRead`: the page moved to another frame with its LSA unchanged; the rest read reads the old frame | C1 |
| `mutant-opt-producer-flag` | Q2 option `flag` | `NoNeedlessRestart` | C4 |
| `mutant-opt-hit-fi-recache` | Q3 `hit` under 900001 as PR 9307 places it | `NoStaleRead`: the fault injection lets go on a cache hit, which the code cannot | C1 |
| `mutant-opt-resume-fi-recache` | Q3 `resume` | `FallbackLeavesNothing` | C5 |
| `mutant-opt-resume-no-evalcheck` | Q3 `resume` without the row-kid check | `NoStaleRead` | C1 |
| `mutant-opt-whole` | Q3 `whole` | `ExactlyOnce` (rows emitted before the let-go go out again) | C2 |
| `mutant-copy-always` | the producer copies every peeked read | `CopyOnlyOnFetch` | C3 |
| `mutant-develop-index` | develop's index path | `NoStaleRead`: the predicate read lets go, the rest read reads the moved record | C1 |
| `mutant-producer-only-index` | the producer copy without a check on the index path | `NoStaleRead` | C1 |
| `mutant-develop-batch-evict` | develop batch, the last representation uncached: the entry is reused between learning and the projection's fetch | `NoStaleRead` | C1 |
| `mutant-no-pins` | `hit` without the plan's references | `NoStaleRead` (the same reuse) | C1 |
| `mutant-keep-pins-on-error` | the error path keeps the plan's references | `PinsReleased` | C6 |
| `mutant-decache` | the environment assumption dropped | `NoStaleRead` | C1 (assumption) |
| `mutant-opt-index-restart` | Q7 option `restart` | `IndexFilterOnce` | C4 |
| `mutant-opt-index-precopy` | Q7 option `precopy` | `CopyOnlyOnFetch` (a row the filter drops is copied because the rest cache would fetch) | C3 |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-letgo-changed` | the page changed or moved during a read and rows still went out |
| `witness-restart` | the row path restarted a row as a COPY |
| `witness-rejected` | the plan refused a representation the cache cannot keep (option `hit`) |
| `witness-regot` | the index path got a row again as a COPY |
| `witness-aborted-with-pins` | an error ended the scan while the plan held references |

## Other pass cfgs

| cfg | What it varies |
|---|---|
| `full-cache` | `Cacheable` FALSE: the plan refuses; the rest read lets go right after the predicate read |
| `fi-miss` | `FI` miss: every miss lets go (the TC's fault injection) |
| `last-cached` | `LastCached` TRUE: no entry reuse |
| `lock-reread` | `LockReread` TRUE: SELECT ... FOR UPDATE's re-get |
| `scale-4-3reprs` | N = 4, three representations, lock path |

The round 1 comparison cfgs `opt-caller`, `opt-resume-fi-recache-c1c2` and `develop-batch-common` (Finding F3) are in commit a1e63df4 and its run `.git_ignored_dir/scratch/tla/CBRD-29127-20261218-142101-3932968`; removed with their options struck.

## Findings

- F1 (C1, develop): the row path and the px slot iterator read a row's values after the predicate or rest cache's fetch let go of the page; the LSA check comes after the read (`mutant-develop-row`).
- F4 (C1, develop index path): `scan_next_index_lookup_heap` and `finish_heap_row` read the rest cache from the record the predicate read may have let go (`mutant-develop-index`), and nothing checks between them.
- F2 (C1, develop and any producer-only fix): `PGBUF_IS_PAGE_CHANGED` compares the LSA of the frame the watcher holds now; a page let go and read into another frame unchanged passes the check while the row's record and peeked values point into the old frame (`mutant-opt-producer-lsa`). Pre-existing for every let-go under `eval_data_filter` (a filter subquery) too.
- F3 (C1, develop batch): the batch learns each representation with nothing collected, so the projection's and the row kids' fetches hit the cache, except for a plan without `repid_set` (`mutant-develop-batch-nofilter`), a cache that cannot keep the representation (`mutant-develop-batch-fullcache`) and an entry reused between learning and the fetch when the last representation is uncached (`mutant-develop-batch-evict`). The issue's batch stack comes from 900001 firing on a cache hit (`mutant-develop-batch-fi-recache`; `develop-batch-common` passes). It also breaks CBRD-27361's environment assumption ("an ordered fix on this thread under the blocking node is excluded by eligibility", `docs/tla/CBRD-27361-page-batch-walk/MAP.md` mutant `tail-drop`): a read's representation fetch is such a fix.

## Bounds

N = 3 rows, ReprSet = {L, A}, MaxEnv = 2 (Modify or Move); scale N = 4, ReprSet = {L, A, B}. One page, one scanning thread; the px slot iterator = the row path's steps; the px index leaf walker = the index path's steps.

## Result

Round 1 (2026-12-18): run `.git_ignored_dir/scratch/tla/CBRD-29127-20261218-142101-3932968` (commit a1e63df4), 22 TLC cfgs as expected.
Round 2 (2026-12-18): run `.git_ignored_dir/scratch/tla/CBRD-29127-20261218-143756-4025509` (commit fdd3d7d3).

Design verified 2026-12-18: `tools/tla/tla-check --final docs/tla/CBRD-29127/` → `RESULT: OK`, run `.git_ignored_dir/scratch/tla/CBRD-29127-20261218-145246-4164324`:

| cfg | result |
|---|---|
| `PeekReprFetch` (main, IndInv in INVARIANTS) | pass, 78 384 states / 61 168 distinct, depth 58 |
| `fi-miss`, `full-cache`, `last-cached`, `lock-reread` | pass, 69 924 / 172 512 / 78 384 / 81 408 states |
| `scale-4-3reprs` | pass, 3 416 804 states / 2 621 114 distinct, depth 81, 48 s |
| `PeekReprFetchInd.apalache-indinv` | pass, Apalache 88 s (MaxEnv over every natural; EvalReads, Cacheable, LastCached, NeedsVec, Faults both values; FI none and miss) |
| 20 mutants | each violates its expected property |
| 5 witnesses | each reached |

Spec sha256 (from the run's summary): `PeekReprFetch.tla` 0b68d040…, `PeekReprFetchInd.tla` f4f39f87…, `PeekReprFetch.cfg` d64d2889…. TLAPS 요청 없음. Trace validation: exempt until the fix exists (the line at the top); the implementation's instrumented run replaces it before landing.
