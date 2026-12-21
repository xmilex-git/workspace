# PeekReprFetch — a scan reads rows it peeked while a representation fetch may let go of their page

Code: develop `260f0ef2c6` (worktree `~/dev/cubrid-worktree/cbrd-29127`, branch `CBRD-29127`); PR 9307 head
`ab302581c6` (CBRD-29097: the statistics scans' copy and fault injection 900001). Issue: CBRD-29127.
Implementation: PR CUBRID/cubrid#9349, head `73655b60a3` (the fix 3b3f3cf12e, 70664e624f, 02350cfc9d and develop
e8ea193be6). Trace validation ran on that head (section Trace validation); its divergences from the design model are
Finding F6.
Review fix (shparkcubrid, 2026-12-21): the producer copies only before a fetch whose cache lookup misses, and the readers
get the record to read back as a return value (Decisions `InCall`, Finding F7); trace validation was recorded again on it.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | No read of a row's record or values goes through a pointer into the heap page after this thread let the page go, unless the page is back in the same frame with the same LSA (no stale read; no crash on a moved record). | CBRD-29127 Description and Actual Result (`heap_classrepr_get_from_cache` assert on a moved record); `page_buffer.c:13404-13409` (pgbuf_ordered_fix Note2: "caller is responsible to check this flag"); `expr_batch.h:97-101` (a chunk whose page was let go is handed back) |
| C2 | The heap scan (row path, batch) returns each row the filter keeps exactly once and no other row, whatever let-go, page change, frame move, fallback or restart happens. | CBRD-29127 Expected Result ("SELECT가 6행을 반환한다"); `docs/tla/CBRD-27361-page-batch-walk` C1. Round 1 Q5/Q6 widened it to the index scan's heap step; withdrawn 2026-12-18, the index heap step reads a COPY (Findings F4) |
| C3 | A record is copied for its read only when that read's lookup misses the class representation cache, so that its fetch reads the class record (no per-row copy, none on a cache hit). | design (cpp-perf-rules ALLOC-01, MEM: the copy is paid per representation switch, not per row); PR 9307 body ("나머지 행은 지금처럼 PEEK로 읽는다"); narrowed to a miss by shparkcubrid's review of PR 9349 (2026-12-21, inline on `heap_file.c`: "캐시만 보는 조회를 먼저 하고 miss일 때만 복사") |
| C4 | The row path redoes a row (and evaluates its filter again) only when its page changed or moved while it was let go. | develop behavior: `scan_manager.c:6396,6601` and `px_scan_slot_iterator.cpp:137,159` restart only on `PGBUF_IS_PAGE_CHANGED`. Round 1 Q6 / round 2 Q8's index part withdrawn 2026-12-18 (Findings F4) |
| C5 | A chunk handed back to the row path (EXPR_BATCH_FALLBACK) leaves nothing of the chunk anywhere: no row of it went out before. | `expr_batch.h:270-273` ("a FALLBACK from any node leaves nothing of the chunk anywhere") |
| C6 | The representation cache references the batch plan holds are all released when the execution ends, on a normal end, an error, an interrupt and a session kill alike. | orchestrator round 1 answer Q3 (2026-12-18): the condition of option `hit`; wording confirmed in round 2 Q9; runtime check: optdebug CS, the class's cache entry `fcnt` back to 0 after each path |

## Decisions

| Constant | Settled value | Round | Struck (kept as mutants) |
|---|---|---|---|
| `InCall` | `producer`: `heap_attrinfo_read_dbvalues` copies a peeked record (`area_size < 0`) before a fetch, into memory its attribute cache owns, and reads the copy. Since the review of 2026-12-21 only before a fetch whose lookup misses: `heap_attrinfo_recache_record` first asks the cache alone (`heap_classrepr_get_from_cache (..., cached_only)`), which fixes a representation it holds under the hash and entry mutexes with no page fix and hands that fix to `heap_attrinfo_recache` (one lookup on a hit; a miss costs a second lookup and the copy) | 1 (Q1); review 2026-12-21 | `caller` (PR 9307's shape; adopting sites only), `none` (develop), `copy_every_fetch` (head 73655b60a3: the copy on a hit too), `unpinned_lookup` (a lookup that fixes nothing decides the copy; the entry may be reused before the fetch) |
| `RowCheck` | `frame_lsa`: the row path and the px slot iterator redo a row when the watcher's frame pointer or the page LSA changed since the peek | 1 (Q2) | `lsa` (develop; `mutant-opt-producer-lsa`), `flag` (`mutant-opt-producer-flag`) |
| `BatchFix`, `PlanFilter` | `hit`, TRUE: the plan keeps a reference to every representation it learns until `expr_batch_plan_free`, refuses one the cache does not keep (`idx_incache < 0`), and every plan filters the walk by representation | 1 (Q3) | `resume` (`mutant-opt-resume-*`), `whole` (`mutant-opt-whole`), `none` (develop) |
| `FI` | `miss`: an own fault injection, number 900002 (PR 9307's 900001 is merged into it at rebase if 9307 lands first), at the two miss branches of `heap_classrepr_get_from_cache` that read the class record with no class page held. Implemented 2026-12-18 by arming the thread's next `pgbuf_ordered_fix` (`pgbuf_fi_ordered_letgo`): the class record's fix takes the path of a failed conditional latch and holds after letting go, so only ordered pages are let go, as in the real race; `pgbuf_ordered_callback` (900001's way) asserts when an unordered permanent page stays fixed, e.g. the B-tree leaf the px key-order walker holds | 1 (Q4) | `recache` (PR 9307's placement; fires on a hit: `mutant-opt-hit-fi-recache`) |
| ~~`IndexFix`~~ | withdrawn 2026-12-18: settled `reget` in round 2 (Q7) on F4, which was wrong; the index heap step reads a COPY, so no index-path change and no index actions in the model | 2 (Q7) | removed with the index path (`mutant-develop-index`, `mutant-producer-only-index`, `mutant-opt-index-restart`, `mutant-opt-index-precopy`, `witness-regot`, `lock-reread`: commit 5c3c8833) |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `frame`, `lsa` | the BCB holding the heap page; `pgbuf_get_lsa (page)` | written by other threads only while this thread does not hold the page |
| `fixed`, `flag` | `scan_cache.page_watcher.pgptr` (NULL while let go), `page_watcher.page_was_unfixed` (`page_buffer.c` ordered fix unfix loop) | single owner (the scanning thread) |
| `ccache` | `heap_Classrepr` cache entry of the class: `cache_entry->repr[reprid]` (`heap_file.c:2592` `heap_classrepr_get_from_cache`) | under the entry mutex; a slot once filled stays while the entry is pinned (see fault table: decache) |
| `acache` | `HEAP_CACHE_ATTRINFO.read_classrepr` of `pred_attrs.attr_cache`, `rest_attrs.attr_cache`; last = `last_classrepr` | single owner |
| `StartRead` | the call of `heap_attrinfo_read_dbvalues[_lazy]` (`heap_file.c:14086`); option `caller`: the copy into the scan cache area before it (PR 9307 `read_peeked_row`) | no page access between the copy and the call |
| `RdHdr` | `OR_GET_MVCC_REPID (recdes->data)` (`heap_file.c:14114`) and the recache decision (`14117`, `heap_attrinfo_recache` `12604-12646`); option `producer`: `heap_attrinfo_recache_record`'s lookup `heap_classrepr_get_from_cache (..., cached_only)`: a hit fixes the entry (`fcnt++`) and `heap_attrinfo_recache` takes it, the read goes on to its values; a miss copies a peeked record (`area_size < 0`) before `heap_classrepr_get` | under the held page; the hit's check and fix are one step under the entry mutex, and no page is fixed in it |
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
| `BCollect` | one `scan_batch_collect_chunk` call (`scan_manager.c:10469`) -> `heap_page_collect_visible` (`heap_file.c:9864`) from `rowStart`: records peeked (`area_size = -1`), the walk stops before a representation outside `repids`; rows collected: the chunk `cs..coll` goes out (`qexec_batch_scan_chain`, `query_executor.c:19034`) and the next call meets the record first; nothing collected: `b_lrn`; `PlanFilter` FALSE = a plan without `repid_set`: `n_repids = 0` turns the filter off | the walk runs under the page's read latch |
| `BLearnHeld`, `BLearnLetGo`, `BLearnRefix`, `Learned` | with nothing collected, `scan_batch_collect_chunk` -> `expr_batch_plan_learn_repr` (`scan_manager.c:10519`, `expr_batch.c:7593`) -> `heap_classrepr_get`; kept (`hit`: the plan keeps the reference, `pins`, freed in `expr_batch_plan_free`), the walk goes on through the record (`b_learn`); refused (an `idx_incache < 0` representation under `hit`, or `Undecodable`: a column or key that does not read as the plan's, `expr_batch.c:7652`), `S_DOESNT_FIT` and the row path takes the page from that record (`RowFrom (rowStart)`, `query_executor.c:19099`) | release and re-fix are two steps |
| `BEval`, `BEvChk` | `eb_run_chunk` row kids: `heap_attrinfo_read_dbvalues_lazy (pred_attr_cache)` per row of the chunk; `EvalCheck`: a test of `page_was_unfixed` after it (option `resume`) | |
| `BPost` | `expr_batch_run`: `page_was_unfixed` -> `eb_fallback` (`expr_batch.c:6593-6610`) | |
| `BProj`, `BPChk1`, `BPChk2`, `BEmit` | `scan_batch_project_consume` (`scan_manager.c:10673`) -> `scan_batch_row_values` (predicate cache, then rest cache) -> `expr_batch_proj_row` (pointed vectors) -> `st->emit`; `ProjReads` FALSE: `expr_batch_proj_needs_values ()` false, the row's values come from the vectors and nothing is read; the checks are option `resume`/`whole` | one row per step |
| `Fallback`, `RowFrom`, `AfterChunk` | `expr_batch_run` (`expr_batch.c:6599`): `page_was_unfixed` -> `eb_fallback`, then `qexec_batch_scan_chain` `scan_batch_page_rowmode (s_id, true, chunk_start)` (`query_executor.c:19099`): the row path from the chunk's first row `cs`; px `m_slot_iterator.resume_after (chunk_start)` (`px_scan_task.cpp`); `AfterChunk`: the next `scan_batch_collect_chunk` call, or the page's end (`S_END`) | |
| `Abort` | an error (a read's: header underflow, an OOS read, `heap_classrepr_get`, the ordered fix's re-fix; a filter's or an output column's evaluation) or an interrupt (`KILL QUERY`, a session kill: the re-fix after a let-go raises `ER_INTERRUPTED`, `page_buffer.c` ordered fix restore loop), at any step: the scan returns S_ERROR | |
| `Cleanup` | `qexec_clear_xasl` -> `qexec_clear_access_spec_list` (`query_executor.c:2326`) -> `scan_batch_keep_free` (`scan_manager.c:10425`) -> `expr_batch_plan_free` (`expr_batch.c:4383`): the plan's references go back; the plan never outlives one execution ("nothing of the batch outlives the execution", `scan_manager.c:10420`; P70 not applicable) | runs on every end of the execution |
| `EnvEvict` | `heap_classrepr_entry_alloc` reuses an entry whose `fcnt` is 0; the attribute caches hold it through a cached `last_classrepr` (`LastCached`) or a `read_classrepr` other than the last, the plan through `pins` | under the hash and entry mutexes |
| `EnvDecache` | `heap_classrepr_decache` -> `heap_classrepr_decache_guessed_last` (`heap_file.c:1769`): the entry leaves the hash chain though pinned; excluded by `EnvNoDecacheUnderClassLock` | |
| `stale`, `emitted`, `copies`, `misses`, `badRestart`, `fbAfterEmit`, `chunkEmitted`, `aborted` | ghosts | |

## Properties

| Name | Kind | Claim |
|---|---|---|
| `TypeOK` | invariant | — |
| `NoStaleRead` | invariant | C1 |
| `ExactlyOnce` | invariant (at `ended` without an abort) | C2 |
| `CopyOnlyOnMiss` | invariant (outside the step between the caller's copy and the decision): `copies <= misses`, the reads whose lookup missed | C3 |
| `NoNeedlessRestart` | invariant | C4 |
| `FallbackLeavesNothing` | invariant | C5 |
| `PinsReleased` | invariant (at `ended`) | C6 |
| `IndInv` | inductive invariant (`PeekReprFetchInd.apalache-indinv`, Apalache over every `MaxEnv`, both values of `EvalReads`, `Cacheable`, `LastCached`, `NeedsVec`, `Faults`, `FI` none/miss); its conjunct `IClaims` holds C1, C3-C6 and `IEmit` C2; in the main cfg's INVARIANTS | C1-C6 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| ordered-fix let-go on this thread | `RdFetchLetGo`/`RdRefix` (a read's fetch), `BLearnLetGo`/`BLearnRefix` (learning); a filter term that runs a query is declined by the batch (`expr_batch.c:2445-2456`) and is outside this model's row path (pre-existing, see Findings) |
| concurrent DML on the page | `EnvModify`, only while let go (a read latch is held otherwise) |
| page replacement | `EnvMove`, only while let go |
| MVCC: the row's visible version | fixed: `repr`, `qual`, the values never change for the snapshot; a COPY re-read reads the same version (`heap_next` with the same snapshot) |
| vacuum | not applicable: the page holds a row the snapshot sees (CBRD-27361 C3); vacuum never removes the visible version |
| decache of the class representation cache | environment assumption `EnvNoDecacheUnderClassLock` (ASSUME in the spec; accepted round 1 Q3): `heap_classrepr_decache` has one caller, `tx_transient_class_registry::decache_heap_repr`, run at the end of a transaction (`log_cleanup_modified_class_list`) or system operation (`log_sysop_abort`) that changed the class record; such a change holds SCH_M on the class, which the scan's IS/S class lock excludes. `mutant-decache` (EnvDecache) shows `hit` depends on it |
| reuse of an unpinned cache entry | `EnvEvict`, both paths (until 2026-12-21 batch only; the row path's caches that read the last representation again hold no other, and since the copy follows the lookup's hit the reuse matters to it too); `LastCached` FALSE in the main cfg |
| index scans | not applicable: an index scan's heap step reads every row as a COPY. `qexec_execute_mainblock_internal` sets `specp->fixed_scan = (xptr == fixed_scan_xasl && !IS_ANY_INDEX_ACCESS (specp->access))` (`query_executor.c:28097`), the px index manager is constructed with `is_fixed` false (`px_scan.cpp:1570`), and both `scan_next_index_lookup_heap` and `lookup_heap_row` pass `scan_id->fixed` (COPY) to `heap_get_visible_version`; the bitmap heap step reads from its own copy of the page (`scan_bitmap_copy_home`). Run 2026-12-18 on develop + FI 900002: the serial index scan never held a heap page at the class record fix, and the px key-order walker held it but read its copied row correctly (Findings F4) |
| index build (`btree_sort_get_next`, `btree_sort_get_next_parallel`), checkdb's unique check | not modeled: a filtered or function index reads each record through the filter's or the function's attribute cache before the key's, and the producer copy is the reading cache's own (Findings F5). Since 70664e624f the build reads the record as COPY in that case (`btree_sort_peeks_record`); the key alone still peeks, one reader, which the producer copy covers. Run 2026-12-18 with FI 900002: develop + FI, a filtered index missed row 5 and a function index asserted in `heap_classrepr_get_from_cache` on a representation id read from another page; fix, 6 keys each, the build held 5 s |
| cache full | `Cacheable` FALSE: a loaded representation is not kept (`heap_classrepr_get_from_cache` returns a disk representation, `idx_incache = -1`) |
| error return, interrupt (query cancel, session kill), OOM | `Abort` at every step of the scan (`Faults` TRUE in the pass cfgs): a read's error, a filter's or an output column's (division by zero in `traces/batch-err`, `row-err`), an interrupt the re-fix after a let-go raises (`row-intr`, `batch-intr`, `batch-intr3`, `batch-kill`, `batch-kill3`); the scan ends and `Cleanup` runs; the producer copy's allocation failure is one such error (`ER_OUT_OF_VIRTUAL_MEMORY`, ALLOC-06). Until trace validation the model had `Abort` at a read's steps only (F6) |
| a representation the plan cannot decode | `Undecodable`: the plan refuses it as it refuses one the cache does not keep, and the row path takes the page from that record (`traces/batch-refuse*`; F6); empty in the pass cfgs |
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
| `mutant-copy-always` | the producer copies every peeked read | `CopyOnlyOnMiss` | C3 |
| `mutant-copy-every-fetch` | head 73655b60a3: the producer copies before every fetch, a hit included | `CopyOnlyOnMiss` | C3 |
| `mutant-unpinned-lookup` | the copy decided by a lookup that fixes nothing; the fetch, a later step, may find the entry reused and let go of the page | `NoStaleRead` | C1 |
| `mutant-develop-batch-evict` | develop batch, the last representation uncached: the entry is reused between learning and the projection's fetch | `NoStaleRead` | C1 |
| `mutant-no-pins` | `hit` without the plan's references | `NoStaleRead` (the same reuse) | C1 |
| `mutant-keep-pins-on-error` | the error path keeps the plan's references | `PinsReleased` | C6 |
| `mutant-decache` | the environment assumption dropped | `NoStaleRead` | C1 (assumption) |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-letgo-changed` | the page changed or moved during a read and rows still went out |
| `witness-restart` | the row path restarted a row as a COPY |
| `witness-rejected` | the plan refused a representation the cache cannot keep (option `hit`) |
| `witness-aborted-with-pins` | an error ended the scan while the plan held references |

## Other pass cfgs

| cfg | What it varies |
|---|---|
| `full-cache` | `Cacheable` FALSE: the plan refuses; the rest read lets go right after the predicate read |
| `fi-miss` | `FI` miss: every miss lets go (the TC's fault injection) |
| `last-cached` | `LastCached` TRUE: no entry reuse |
| `scale-4-3reprs` | N = 4, three representations |
| `proj-vectors` | `ProjReads` FALSE: the projection takes every value from vectors and reads nothing |

The round 1 comparison cfgs `opt-caller`, `opt-resume-fi-recache-c1c2` and `develop-batch-common` (Finding F3) are in commit a1e63df4 and its run `.git_ignored_dir/scratch/tla/CBRD-29127-20261218-142101-3932968`; removed with their options struck.

## Findings

- F1 (C1, develop): the row path and the px slot iterator read a row's values after the predicate or rest cache's fetch let go of the page; the LSA check comes after the read (`mutant-develop-row`).
- F4 (withdrawn 2026-12-18): round 1 read `scan_next_index_lookup_heap` and `finish_heap_row` as peeking the row, so that the rest read would read the record the predicate read let go. They read a COPY: an index spec is never a fixed scan (fault table, "index scans"). The round 1 Q5 widening and round 2 Q7/Q8 rested on this reading; the index actions, `IndexFix`, `LockReread`, `IndexFilterOnce` and their cfgs are removed. The removed model is in commit 5c3c8833.
- F2 (C1, develop and any producer-only fix): `PGBUF_IS_PAGE_CHANGED` compares the LSA of the frame the watcher holds now; a page let go and read into another frame unchanged passes the check while the row's record and peeked values point into the old frame (`mutant-opt-producer-lsa`). Pre-existing for every let-go under `eval_data_filter` (a filter subquery) too.
- F5 (C1 outside the model, found by the TC code reading 2026-12-18): the producer copy serves the attribute cache that fetched; a consumer that reads one peeked record through attribute caches more than once with no page check between the reads reads the record where it was once the first read's fetch let the page go. Enumerated over the 65 caller functions of the 8 readers against every PEEK heap read: the index build with a filter or an index function (`btree_sort_get_next`, `btree_sort_get_next_parallel`) and checkdb's unique-index check (`locator_check_unique_btree_entries`, filter then values then key) are the only ones; the scans check the page between their reads (`RowCheck`, C1), the batch pins (C3), DML reads a COPY or a record built in memory, catalog readers read once. Both now read COPY (70664e624f, 02350cfc9d). Under FI 900002 before: filtered index missed row 5, function index and checkdb asserted in `heap_classrepr_get_from_cache` (checkdb exit 254); after: 6 keys, checkdb exit 0. Rejected: the producer rewriting the caller's RECDES to its copy (65 callers would follow the attribute cache buffer's lifetime, and a caller that changes the record in its page would change the copy).
- F3 (C1, develop batch): the batch learns each representation with nothing collected, so the projection's and the row kids' fetches hit the cache, except for a plan without `repid_set` (`mutant-develop-batch-nofilter`), a cache that cannot keep the representation (`mutant-develop-batch-fullcache`) and an entry reused between learning and the fetch when the last representation is uncached (`mutant-develop-batch-evict`). The issue's batch stack comes from 900001 firing on a cache hit (`mutant-develop-batch-fi-recache`; `develop-batch-common` passes). It also breaks CBRD-27361's environment assumption ("an ordered fix on this thread under the blocking node is excluded by eligibility", `docs/tla/CBRD-27361-page-batch-walk/MAP.md` mutant `tail-drop`): a read's representation fetch is such a fix.

- F6 (trace validation, 2026-12-18, head `73655b60a3`; the model, not the code): the recorded runs took four steps the design model did not have. (1) The model's batch learned every representation before its first collect; the code collects up to the first record of an unknown representation, sends that chunk out, and learns with nothing collected, so a page has several chunks (`batch-normal`: chunk of rows 1-4, learn A, chunk of rows 5-6). (2) A chunk handed back went to the row path from row 1; the code starts from the chunk's first row (`batch-fi`: row path from row 5). (3) The plan refused only a representation the cache does not keep; it also refuses one whose columns do not read as its own (`batch-refuse`: A has no `zz`, which the filter reads). (4) `Abort` was only inside a read; the scan also stops on a filter's or an output column's error and on the interrupt the re-fix of a learn's let-go raises (`batch-err`, `batch-intr`). A projection that takes every value from vectors reads nothing (`ProjReads`). The model now has `cs`, `b_lrn`, `Learned`, `Undecodable`, `ProjReads` and `Abort` at every step; IndInv's batch conjuncts follow the chunk (`cs`). Every claim, mutant and witness checks as before (Result). None of the four is a defect: the learn still runs with nothing collected, so no peeked row of a chunk outlives a let-go.
- F7 (review of PR 9349 by shparkcubrid, 2026-12-21; cost, not safety): the producer copied a peeked record before every fetch, a cache hit included, and the readers handed it the record's address (`&recdes`). The review measured `instructions:u` on 1M-row tables (release, row path): +0.45 % / +0.57 % on tables whose rows are all in one representation (no copy; the address alone kept `heap_attrinfo_read_dbvalues` from holding `recdes` in a register) and +1.42 % / +0.94 % on a table whose old and new rows alternate (a copy at every switch). Since `dfceb44548` the reader first asks the cache alone (`heap_classrepr_get_from_cache (..., cached_only)`), which fixes a representation it holds under the hash and entry mutexes with no page fix and hands the fix to `heap_attrinfo_recache`; only a miss copies and goes on to the fetch, and the record to read comes back as the return value. The model's `RdHdr` takes a hit's fix in the same step (`hit`), C3 counts copies against misses (`CopyOnlyOnMiss`), and `EnvEvict` runs on both paths, since whether a read copies now depends on what the cache holds at its lookup. `mutant-copy-every-fetch` (the head before) violates C3; `mutant-unpinned-lookup` (a lookup that only checks, the fix taken by the later fetch) lets the entry be reused in between and reads the moved record (C1): the hit's check and fix must be one step.

## Trace validation

Build: a scratch worktree of `73655b60a3` with TLATRACE events added (149 added lines, no line removed or changed; the script and the raw logs are in the session scratch), optdebug, libcubrid `952f6e2172634c35`. Events at the steps: `RPeek`, `RChk1`, `RChk2`, `ROut` (`scan_next_heap_scan_rows`); `RdStart`, `RdHdr`, `RdFetchDone`, `RdVal` (`heap_attrinfo_read_dbvalues[_lazy]`, `heap_attrinfo_recache_record`, `heap_attrinfo_recache`); `LetGo`, `Refix`, `RefixFail` (`pgbuf_ordered_fix`'s unfix and restore loops); `BCollect`, `BLearn`, `BPost`, `BEmit` (`scan_batch_collect_chunk`, `expr_batch_plan_learn_repr`, `expr_batch_run`, `scan_batch_project_consume`); `Cleanup` (`expr_batch_plan_free`, the plan's held references); `Fcnt` (every change of a class representation cache entry's fix count). `traces/convert.py` takes the scanning thread's events from its `Open` of `dba.t`, maps slots to rows, repids to L/A/B, frame and LSA changes to the model's counters, and folds a learn's re-fix into `BLearnRefix`.

Runs (one fresh table of 6 rows of 2000 characters, rows 1-4 in the last representation and 5-6 in an older one; the `*3` runs rows 1-2, 3-4, 5-6 in three representations; fault injection 900002 where named, another session growing rows 1-4 during the hold where named `fi`):

| run | statement, fault | events | cfg |
|---|---|---|---|
| `row-normal` | `where k + 0 = 7` (row path) | 62 | accepted |
| `row-fi` | same, 900002, growth: the predicate read lets go, the page comes back moved and changed, the row restarts as COPY | 68 | accepted |
| `row-intr` | same, 900002, `KILL QUERY` during the hold | 45 | accepted |
| `row-err` | `10/(id-5)` in the list (the error after `ROut` of row 5) | 52 | accepted |
| `batch-normal` | `where k = 7` (batch) | 51 | accepted |
| `batch-fi` | same, 900002, growth: the learn lets go, the next chunk is handed back from row 5 | 58 | accepted |
| `batch-eval`, `batch-eval-fi` | `where k = 7 and v like '%'` (row kids read the predicate cache per row) | 69, 76 | accepted |
| `batch-refuse`, `batch-refuse-fi` | `where k = 7 or zz = 'x'` (A refused: `Undecodable`) | 55, 56 | accepted |
| `batch-err` | `10/(id-5)`, the error at row 5's output | 45 | accepted |
| `batch-intr`, `batch-kill` | `where k = 7`, 900002, `KILL QUERY` / `cubrid killtran` during the learn's hold | 34, 34 | accepted |
| `batch-intr3`, `batch-kill3` | three representations, 900002: A learned and held, then `KILL QUERY` / `cubrid killtran` during B's hold in the row path | 49, 49 | accepted |
| `reject-row-fi-no-restart` | `row-fi` with the restart after the moved page flipped to none | 47th event | refused |
| `reject-batch-fi-no-fallback` | `batch-fi` with the hand-back flipped to none | 35th event | refused |
| `reject-batch-intr3-pins` | `batch-intr3` with the plan's held references at the cleanup flipped from 1 to 0 | 49th event | refused |

Every action of the refinement map is in an accepted run except `EnvEvict` (the reuse of a cache entry needs all 8192 entries held, model-only), `EnvDecache` (excluded by `EnvNoDecacheUnderClassLock`), `RChk2`'s restart (the rest read lets go only when the cache cannot keep the representation, model-only, `full-cache`) and the row path's `Cleanup` (no plan: unlogged, hidden). `EnvModify` and `EnvMove` are unlogged and fixed by the next `Refix`'s frame and LSA.

C6 at runtime: the class's cache entry fix count goes back to 0 after the execution in every run, normal (`row-normal`, `batch-normal`, `batch-eval`), fault injection (`row-fi`, `batch-fi`, `batch-eval-fi`, `batch-refuse-fi`), error (`row-err`; `batch-err`: one reference held at the cleanup), query cancel (`row-intr`; `batch-intr`: none held; `batch-intr3`: one held) and session kill (`batch-kill`: none held; `batch-kill3`: one held); at most 4 fixes during a run.

Recorded again on the review fix (2026-12-21): a scratch worktree of `dfceb44548` with the same events (149 added lines, none removed), optdebug, libcubrid `1545595a78416185`; `RdHdr` also logs `hit` (the cache's own lookup fixed the representation) and the trace spec maps `fetch = 1, hit = 0` to `rd_fetch`, `hit = 1` to a read that goes on to its values. The same 15 runs: every one accepted, the 3 corrupted ones refused at their corrupted event. The rest cache's read of row 5 now logs `fetch=1 hit=1 pcopy=0` followed by `RdVal src=page` (no copy, no `RdFetchDone`), the predicate cache's first read of an old row `fetch=1 hit=0 pcopy=1` (24 hit events over the runs); C6's fix count is back to 0 after every run, as before.

## Bounds

N = 3 rows, ReprSet = {L, A}, MaxEnv = 2 (Modify or Move); scale N = 4, ReprSet = {L, A, B}. One page, one scanning thread; the px slot iterator = the row path's steps.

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

Index path withdrawn (2026-12-18, Findings F4): `tools/tla/tla-check --final docs/tla/CBRD-29127/` → `RESULT: OK`, run `.git_ignored_dir/scratch/tla/CBRD-29127-20261218-163043-629798`:

| cfg | result |
|---|---|
| `PeekReprFetch` (main, IndInv in INVARIANTS) | pass, 57 472 states / 45 094 distinct, depth 58 |
| `fi-miss`, `full-cache`, `last-cached` | pass, 51 356 / 134 422 / 57 472 states |
| `scale-4-3reprs` | pass, 2 240 740 states / 1 730 924 distinct, depth 81, 32 s |
| `PeekReprFetchInd.apalache-indinv` | pass, Apalache 47 s |
| 16 mutants | each violates its expected property |
| 4 witnesses | each reached |

Spec sha256: `PeekReprFetch.tla` 0df27da3…, `PeekReprFetchInd.tla` 0ee31b1a…, `PeekReprFetch.cfg` 5a9a471a…. The run above (`-145246-4164324`) is the record of the model with the index path.

Trace validation (2026-12-18, Finding F6; the model revised to the code's batch walk): `tools/tla/tla-check --final docs/tla/CBRD-29127/` → `RESULT: OK`, run `.git_ignored_dir/scratch/tla/CBRD-29127-20261218-215601-2161894`:

| cfg | result |
|---|---|
| `PeekReprFetch` (main, IndInv in INVARIANTS) | pass, 87 236 states / 61 352 distinct, depth 59 |
| `fi-miss`, `full-cache`, `last-cached`, `proj-vectors` | pass, 78 590 / 171 578 / 87 236 / 85 092 states |
| `scale-4-3reprs` | pass, 4 418 498 states / 3 102 000 distinct, depth 80, 42 s |
| `PeekReprFetchInd.apalache-indinv` | pass, Apalache 43 s (also `ProjReads` both values, `Undecodable` {} and {A}) |
| 16 mutants | each violates its expected property |
| 4 witnesses | each reached |
| 15 `PeekReprFetchTrace.witness-trace-*` | each recorded run accepted (`TraceNotDone` violated at its last event) |
| 3 `PeekReprFetchTrace.reject-*` | each corrupted run refused at the corrupted event |

Spec sha256 (from the run's summary): `PeekReprFetch.tla` 4445b424…, `PeekReprFetchInd.tla` 8c81c3c8…, `PeekReprFetch.cfg` 7c0d4b67…, `PeekReprFetchTrace.tla` 4b2893c7…, `PeekReprFetchTraceData.tla` 47e54bde…. TLAPS 요청 없음. Engine: `73655b60a3`, the instrumented optdebug build libcubrid `952f6e2172634c35`. The run `-163043-629798` above is the record of the design model before F6.

Review fix (2026-12-21, Finding F7; trace recorded again on `dfceb44548`): `tools/tla/tla-check --final docs/tla/CBRD-29127/` → `RESULT: OK`, run `.git_ignored_dir/scratch/tla/CBRD-29127-20261221-135226-3918625`:

| cfg | result |
|---|---|
| `PeekReprFetch` (main, IndInv in INVARIANTS) | pass, 91 776 states / 62 950 distinct, depth 54 |
| `fi-miss`, `full-cache`, `last-cached`, `proj-vectors` | pass, 82 766 / 171 578 / 81 632 / 89 976 states |
| `scale-4-3reprs` | pass, 4 686 896 states / 3 221 618 distinct, depth 73, 50 s |
| `PeekReprFetchInd.apalache-indinv` | pass, Apalache 53 s |
| 18 mutants (`copy-every-fetch` and `unpinned-lookup` added) | each violates its expected property |
| 4 witnesses | each reached |
| 15 `PeekReprFetchTrace.witness-trace-*` | each recorded run of `dfceb44548` accepted |
| 3 `PeekReprFetchTrace.reject-*` | each corrupted run refused |

Spec sha256 (from the run's summary): `PeekReprFetch.tla` a4754f20…, `PeekReprFetchInd.tla` 88475f97…, `PeekReprFetch.cfg` 1616a2e7…, `PeekReprFetchTrace.tla` 2773866d…, `PeekReprFetchTraceData.tla` e4ef893b…. TLAPS 요청 없음. Engine: `dfceb44548` (PR head after the develop merge: `249f27e999`), the instrumented optdebug build libcubrid `1545595a78416185`. The run `-215601-2161894` above is the record of the model before F7.
