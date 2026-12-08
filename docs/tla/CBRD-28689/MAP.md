# WaveStopRelease — a phase 2 worker that stops early holds no page while it waits for the leader

CBRD-28689 (regression of CBRD-28627, reported by youngjinj): a LIMIT query on a parallel hash join holds a heap page in
a phase 2 worker that stopped early and waits at the wave barrier; a sibling worker queues for the page behind a writer,
the writer waits for the stopped worker, the leader waits for the sibling. Code read on develop `328cd2326e` (worktree
`~/dev/cubrid-worktree/CBRD-28689`).

trace-exempt: grill-with-tla design spec; the develop behaviour it models is tied to the code by the runtime probes in
`## Runtime evidence` (the reporter's thread dumps and our load runs), and the implementation will be tied to it by the
fail-before / pass-after load run and an optdebug assert, not by trace validation (round 1 Q3, settled 2026-12-08)

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | The phase 2 workers of a parallel hash join, its leader and a writer of a page the workers' inner scans read never wait for each other in a ring. | safety (TLC deadlock check) | JIRA CBRD-28689 Expected Result ("9506a1b 의 결과처럼 멈추지 않는다", -836 0) |
| C2 | A phase 2 worker that waits for the leader at the wave barrier (wave_cv) holds no heap page, whatever ended its wave: the scan's end, LIMIT, an error, a latch timeout. | safety | JIRA Root Cause (A holds R[h3] at `wave_cv.wait`); Additional Information (the error path `set_worker_error ()` not yet checked) |
| C4 | A worker that ends a wave without stopping early holds no page at its end: the inner scan's S_END let it go. | safety | CBRD-28627 C5 (`scan_handle_single_scan` S_END arm) |

## Refinement map (model -> code, develop 328cd2326e)

| Model | Code | One step because |
|---|---|---|
| `WWake` | `query_hash_join.c:8815` `wave_loop`: `wave_cv.wait (lk, wave_gen != my_gen \|\| stage_done)`, then `my_gen = wave_gen` | one wait on `wave_mu`; the wake reads both fields under it |
| `WRec` | `run_large_pages_wave`: interrupt check (`m_ctx->interrupt`), `next_page.fetch_add`, then per record (`(t & 63) == 0` interrupt check) `probe_one_normal` -> `emit_row` -> `emit_row_work`: `qexec_reset_sa_inner_scan_block` (`scan_reset_scan_block`) | the record counter is one atomic; the reset touches only the worker's own scan |
| `IFix` | index: `scan_next_index_lookup_heap` -> `heap_get_visible_version` -> `heap_prepare_object_page` (page held reused, else `pgbuf_ordered_fix` READ); heap: `scan_next_heap_scan` (fixed scan: next page fix) | one fix; a wait is the latch's queue |
| `IRow` | `heap_get_visible_version (COPY)`; `heap_clean_get_context` keeps the page in `scan_cache.page_watcher` when `cache_last_fix_page` (`scan_manager.c:7120`, from `keep_heap_page`, `px_scan_pre_execution_info.cpp:222`), else unfixes; a fixed heap scan keeps its page (`px_scan_pre_execution_info.cpp:147` `fixed_scan = !IS_ANY_INDEX_ACCESS`) | the row is a copy; the page is kept or let go inside the lookup |
| `IFail` | `qexec_execute_scan_ptr` returns `S_ERROR` (heap or filter error); `join_rows` (`query_hash_join.c:8011`): `set_worker_error`, `return false` (8013) | a return code read by the worker's own thread; the page stays held |
| `IWrite` | `list_rh->write` / `bv_rh->write`; ATOMIC_DRAW (`px_scan_result_handler.cpp:1183..1199`): the row past the quota is skipped and `INST_NUM_SATISFIED` is raised by CAS from `NO_INTERRUPT` | one atomic draw, one CAS |
| `IChk` | `join_rows` (`query_hash_join.c:8001..8007`): `!ok \|\| interrupt != NO_INTERRUPT` -> `return false`; else the next `qexec_execute_scan_ptr` | reads the interrupt code once (atomic) |
| `IEnd` | `scan_handle_single_scan` `end:` (`scan_manager.c:9672..9684`): S_END unfixes a kept index page / a fixed heap scan's page | before the caller sees S_END |
| `WStop` | `join_rows` returns false to `emit_row_work` -> `probe_one_*` -> `run_large_pages_wave` (`stop = true`) | the worker's own call chain; option "at_stop" adds the unfix here |
| `WEnd` | `run_one_wave` returns to `wave_loop` (8823) | option "at_barrier" adds the unfix here, before taking `wave_mu` |
| `WBar` | `wave_loop` 8828..8834: `wave_pending--` under `wave_mu`, `done_cv.notify_one` at 0 | one critical section of `wave_mu` |
| `WFin` | `finalize`: `scan_end_scan` (8896) -> `heap_scancache_end` unfixes a kept page | after `stage_done` only |
| `LDisp` | `hjoin_p2_px_dispatch_wave` (9313..9320): `wave_pending = num_workers; wave_gen++` under `wave_mu`, `notify_all`; the caller stops dispatching on `stop_early` or an error (9326..9337) | one critical section |
| `LWait` | `done_cv.wait (wave_pending == 0)` (9324) | one wait on `wave_mu` |
| `LFin` | `hjoin_p2_px_finish`: `stage_done = true` under `wave_mu` (9400), `notify_all` | one critical section |
| `LJoin` | `worker_manager->wait_workers ()` (9406) | waits for every worker to end |
| `UFix`, `UUnfix` | UPDATE: `heap_update_logical` -> `heap_get_record_location` -> `pgbuf_ordered_fix` WRITE (the 132b68bc7f stack in `## Runtime evidence`); unfix after the update | one page at a time |
| `Fix1`, `Release`, `GiveUp` | `page_buffer.c:pgbuf_latch_bcb_upon_fix` (READ joins READ only without waiters), `pgbuf_wakeup_reader_writer`, `pgbuf_timed_sleep_error_handling` (latch timeout -836) | per-BCB latch, as in `docs/tla/CBRD-28627` |

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| deadlock check | TLC | no reachable state in which some thread is not `done` and none can move | C1 |
| `BarrierNoPage` | invariant | a worker at `w_idle` (wave_cv wait) holds no page | C2 |
| `EndWaveNoPage` | invariant | a worker at `w_rec`, `w_end`, `w_bar` with no interrupt holds no page | C4 |
| `IndInv` | inductive invariant: `TypeOK`, `LatchOK`, `WaitOK`, `WPlace`, `LPlace`, `UPlace`, `IrqOK` and the claims' invariants (for "revert_barrier", and the compared "at_barrier", "at_stop") | implies C2, C4 | C2, C4 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `IFail`: the inner scan returns S_ERROR with the page held; an error in the probe itself (`probe_one_normal` before `emit_row`) is raised with no inner page held (the chain is at S_END or never started), the same as `WRec` seeing the interrupt |
| interrupt / query cancel | `logtb_is_interrupted_tran` in `run_large_pages_wave` raises the interrupt between records (no page held); a worker inside `join_rows` sees it at `IChk`: the same path as LIMIT |
| lock timeout, deadlock victim | not applicable: the worker's scans take no row locks (SELECT); a scan that locks rows keeps no page (`mvcc_select_lock_needed`, CBRD-28627) |
| conditional latch failure | not applicable: the inner scans fix unconditionally |
| OOM | the write's allocation failure: `!ok` in `IChk` -> `set_worker_error` -> the same stop |
| crash / `kill -9` | not applicable: READ latches only, nothing durable |
| spurious wakeup | `wave_cv` and `done_cv` waits re-check their predicates (the lambda forms); not modeled |
| latch timeout | `GiveUp` (cfg `faults-timeout`): a worker's lookup returns S_ERROR and stops; a writer's transaction aborts |
| concurrent DML | `UFix`/`UUnfix`: a writer of the page, one page at a time |
| vacuum | a heap page writer like `UFix` |
| checkpoint, page flush, page replacement | not applicable: a fixed page is not replaced |
| HA log apply | not applicable: read-only workers |
| nested statement (SP SQL from the client) | not applicable: a block that starts a statement per row keeps no page (`qexec_block_waits_per_row`, CBRD-28426) and is not a phase 2 worker chain that keeps |
| several waves | `NWaves = 2` in the scale cfg; the batched NL flush at the end of a wave (`qexec_nl_batch_flush_worker` -> `join_rows`, 8738) is one more record of the same shape |

Fairness: none; no liveness claim. The deadlock check needs none.

## Census of the cross-thread waits of parallel query threads

Every place a parallel worker or its leader waits for another thread, and whether its own scans can hold a page there
(develop 328cd2326e):

| Wait | Code | A page held there? |
|---|---|---|
| p2 worker, wave barrier | `query_hash_join.c:8815` `wave_cv.wait` | **yes** after an early stop (this ticket) |
| p2 leader, wave end | `query_hash_join.c:9324` `done_cv.wait` | no: phase 2 starts after the probe input's scans ended; the leader's upstream scans are not the innermost scan (no keep, no fixed scan) |
| exchange worker, next buffer | `query_hash_join.c:11032` `work_q->pop` | no: between upstream rows the inner chain ended at S_END; after a stop the worker aborts both queues and goes to `finalize` (`scan_end_scan`) without waiting |
| exchange producer (leader) | `query_hash_join.c:11558, 11607` `free_q->pop` | no: the probe side's scans are not innermost (no keep, no fixed scan) |
| parallel scan worker (`px_scan_task`) after LIMIT | `px_scan_task.cpp:finalize` | no wait between the stop and `qexec_clear_xasl` (only `m_px_lock_mutex`, `writer_results_mutex`) |
| parallel scan worker, bitmap index step | `px_scan_input_handler_index.cpp:101` `m_bm_cv.wait_for` | no: between the index step and the heap step, no row in hand; 10 ms timed, checks the interrupt |
| parallel index scan, overflow chain | `px_scan_index_overflow_chain_pool.cpp:152, 211, 319, 375` | heap: no (the walker keeps no heap page, CBRD-28627 C7); leaf: CBRD-28426's design (not this ticket) |
| parallel query jobs | `px_query_job.hpp:85` `m_cv.wait` (`px_query_executor.cpp:209`) | no: `run_jobs` runs in `qexec_execute_mainblock_internal` (`query_executor.c:26895`) before the block's scans open (27148, 27175); an outer block that runs this block per row keeps no page (`qexec_block_waits_per_row`: `dptr_list`) |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-develop` | Fix "none" (develop: the page goes only in `finalize`) | `BarrierNoPage` violated | C2 |
| `mutant-develop-ring` | the same, index lookup inner, only `TypeOK` | deadlock: A holds P at the barrier, U waits P, B waits P behind U, L waits B | C1 |
| `mutant-develop-heap-ring` | the same with a fixed heap scan inner (before CBRD-28627 too) | deadlock | C1 |
| `mutant-develop-error-ring` | the same, no LIMIT stop (limit 4 = every row), the error path | deadlock | C1, C2 |
| `mutant-option-no-keep-heap-ring` | the revert of CBRD-28627 alone (no barrier release), fixed heap scan inner | deadlock | C1 |
| `mutant-revert-only` | the same, only `BarrierNoPage` | `BarrierNoPage` violated | C2 |
| `mutant-no-end-release` | the chosen design with a heap scan inner that reaches S_END with the page held | `EndWaveNoPage` violated | C4 |

Compared options the user did not pick (claims' invariants only, cubrid-tla P76): `option-at-barrier` (the barrier
release without the revert) and `option-at-stop` (the release at `join_rows`' false return) both pass.

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-stop-holding` | a worker stops early holding P (the state every option starts from) |
| `witness-sibling-behind-writer` | a worker's READ queues behind a writer's WRITE while another worker holds P |
| `witness-writer-behind-keep` | a writer waits for P a worker keeps between two rows (the keep's accepted cost) |
| `witness-limit-done` | every thread ends after LIMIT |
| `witness-failed-done` | every thread ends after an error |

## Dead expressions

Option-only and mutant-only branches in the main cfg (Fix "at_barrier", Mutant "none"):

In the main cfg (`Fix = "revert_barrier"`, Mutant "none") and the other pass cfgs:

- `WaveStopRelease.tla:121`, `WaveStopRelease.tla:122`, `WaveStopRelease.tla:123`, `WaveStopRelease.tla:124`, `WaveStopRelease.tla:125`, `WaveStopRelease.tla:126` (`Release`) as called through `RelIf` from `WStop`'s "at_stop" arm (option `option-at-stop` only) and from
  `WFin`: in the chosen design a worker reaches `finalize` with no page, because `WEnd` let it go before the barrier
  (`WPlace`: a worker at `w_idle` or `w_fin` holds nothing). `WFin`'s release fires only under Fix "none"
  (`mutant-develop*`), the develop path where `scan_end_scan` (8896) is the one release.
- `WaveStopRelease.tla:128` (`Goto`) as called from `IEnd`'s mutant arm (`no_end_release`), from `RelIf` inside
  `WStop`'s "at_stop" arm, and from `WEnd`'s ELSE arm (the options without the barrier release: "none", "no_keep").
- `WaveStopRelease.tla:140` (`Raise`) as called from `GiveUp`, and `WaveStopRelease.tla:282`, `WaveStopRelease.tla:283`, `WaveStopRelease.tla:284`, `WaveStopRelease.tla:285`, `WaveStopRelease.tla:286`, `WaveStopRelease.tla:287`, `WaveStopRelease.tla:288`, `WaveStopRelease.tla:289`, `WaveStopRelease.tla:290`, `WaveStopRelease.tla:291`, `WaveStopRelease.tla:292` (`GiveUp`): the latch timeout fault, which
  `faults-timeout.cfg` enables (its dead lines are the `Release` and `Goto` lines above only).

## Bounds

Main (`Fix = "revert_barrier"`): 2 workers, 1 leader, 1 writer (`MaxW = 1`), 2 probe records of 2 rows on P, 1 wave,
every LIMIT 1..4 (4 = no stop), both inner kinds (after the revert only the heap scan keeps P), one `error` fault. Scale (`scale-3-workers`): 3 workers, 3 records, 2 waves, `MaxW = 2`,
LIMIT 1..13. Faults (`faults-timeout`): `error` and `timeout`, 2 faults.

## Runtime evidence

- Reporter (JIRA body, attachment `cbrd28689_analysis_20261207-1742.html`): index lookup inner, release, default conf,
  10 min x 8 query + 4 UPDATE sessions: 87306c1 2/2 runs stalled (-836 25, 26), 9506a1b 0/1; gdb-ordered run 9506a1b
  0.014 s, a8e4ab7 305.06 s, 87306c1 306.99 s; thread dump at the stall: 22 p2 workers READ-waiting and 2 UPDATEs
  WRITE-waiting on h3's only page, 6 p2 workers in `wave_cv.wait`, 7 leaders in `hjoin_p2_px_dispatch_wave`.
- Ours, heap scan inner on develop before CBRD-28627 (`132b68bc7f` release, `11.5.0.3226-132b68b`): the reporter's data
  without `i3_k`, query `... use_nl(h3) ... using index p3.ip3_a limit 400000` (trace: `TABLE SCAN (dba.h3)` under the
  hash join, `spill: parallel workers: 4`), 8 query + 4 UPDATE sessions, 240 s, default conf with
  `page_latch_timeout_in_msecs=30000`: 1 stall; all 12 sessions stopped together for 34.3..35.6 s; the UPDATE got -836
  `LATCH ON PAGE(1|20929)` (h3's only heap page, `SHOW HEAP HEADER` Header_page_id 20929) in
  `heap_update_logical` -> `pgbuf_latch_bcb_upon_fix`, transaction aborted; 0 query errors.
  Run dir `.git_ignored_dir/scratch/cbrd28689/probe/heap-132b-1/`. No thread dump (gdb never attaches to a live
  server): the attribution to the phase 2 barrier is by code (`fixed_scan = true` for the chain's innermost heap scan)
  and by the stall shape.
- Ours, the issue's index lookup inner on develop `328cd2326e` release (`11.5.0.3275-328cd23`, libcubrid
  `54ce0ba7ddd1`), same harness, 240 s: no stall (-836 0, longest query 3.2 s, longest UPDATE 0.1 s; trace
  `INDEX SCAN (dba.h3.i3_k)` under the hash join, `spill: parallel workers: 4`); `probe/index-base-1/`. The ring is
  intermittent (the reporter's stalls came 20 s and ~4 min into 10-minute runs).
- Ours, the same index lookup inner on `328cd2326e` release, 600 s (`probe/index-base-2/`): 4 stalls (starting about
  120, 170, 450 and 585 s in), each freezing all 12 sessions for 39..42 s; 37 x -836 `LATCH ON PAGE(1|20929)` (h3's only
  heap page); 22 session errors (aborted UPDATEs and queries). This is the pre-fix baseline of the index path.
- Ours, the heap scan inner on `328cd2326e` release, 600 s (`probe/heap-base-1/`, trace `TABLE SCAN (dba.h3)`,
  `spill: parallel workers: 4`): 14 x -836 `LATCH ON PAGE(1|20929)`; long waits in about 13 ten-second windows spread
  over the run (all 12 sessions in most of them), 14 session errors. The heap path stalls more often than the index
  path on the same build: the pre-fix baseline of the barrier release.
- Before and after the fix, same harness, 600 s each, release builds of the fix's parent `e228a2a9d0` (libcubrid
  `c28259ad44c7`) and the fix `4664dbeb42` (`dd0b1f22f324`), runs side by side on a host at load 45..168:

  | Build | Inner scan | -836 on h3's page | aborted sessions | queries | UPDATEs | run dir |
  |---|---|---|---|---|---|---|
  | e228a2a | index lookup | 26 | 13 | 541 | 22,222 | `probe/index-base2-1/` |
  | e228a2a | heap scan | 28 | 16 | 564 | 22,279 | `probe/heap-base2-1/` |
  | 4664dbe | index lookup | 0 | 0 | 748 | 28,449 | `probe/index-fix-1/` |
  | 4664dbe | heap scan | 0 | 0 | 676 | 26,453 | `probe/heap-fix-1/` |

  The longest statement of the fix runs took 21.6 s and 27.5 s (host load), under the 30 s latch timeout. Every run's
  server log also holds `-1066 Session expired` from csql sessions ending (825..1661 per run, before and after alike).
- The 12 isolation statements of cubrid-testcases#4812 (`probe/drv-iso.sh`, the #4812 review's cases; another session's
  DML started after the TC's delay, its wait measured): base optdebug `e228a2a9d0` (libcubrid `281fbd3d5c17`) original
  statements 1.8..29.1 s, correlated-subquery forms 0.0..0.7 s (`probe/iso-base-1/`); fix optdebug `4664dbeb42`
  (`06628419a6f0`) original statements 0.0..0.4 s, the two forms' values equal in all 12 (0 differing lines after the
  column header and timing lines; `probe/iso-fix-1/`), no assertion in the server log.

## Settled decisions

| Source | Decision |
|---|---|
| User, 2026-12-08 (round 1 Q1, relayed by the orchestrator) | (c): revert CBRD-28627's keep of the inner index lookup (neither cached nor fixed: the lookup lets its heap page go after each row, as before 87306c1) **and** let the chain's pages go at the wave barrier (`wave_loop`, after `run_one_wave`, before `wave_pending--`). Model: `Fix = "revert_barrier"`. The revert alone leaves the fixed heap scan's ring (`mutant-option-no-keep-heap-ring`, measured on 132b68bc7f). Accepted cost: CBRD-28627's gain goes (JOB 3a/3b/3c instructions:u -6.9/-4.0/-7.2 % against 9506a1b) and the JOB slowdown of the CBRD-28426 comment (13d/3a/3b/3c) comes back; written into the JIRA body as accepted cost. #4812's 12 isolation TCs go back to their original statements in this issue's TC PR after a check on the fixed build. No backport: release/11.4 has no `query_hash_join.c` |
| Orchestrator for the user, 2026-12-08 (round 1 Q2) | C1, C2, C4 are the specification; C3 (the keep's fix count) is dropped with the revert |
| Orchestrator for the user, 2026-12-08 (round 1 Q3) | Trace validation is exempt, as in CBRD-28627; the implementation is tied to the model by the two load probes run before and after the fix (before: a stall; after: -836 0) and an optdebug assert `!pgbuf_holds_heap_or_btree_page ()` right before `wave_cv.wait` |

| Orchestrator by rule from (c), 2026-12-08 (round 2 Q1) | `87306c1252` is reverted whole with `git revert` (decision sites, the three release sites, `keep_heap_page` back to `bitmap_keep_page`, `scan_index_nl_batch_keep_first`); the barrier release and the optdebug assert before `wave_cv.wait` are a separate commit on top |
| Orchestrator by rule, 2026-12-08 (round 2 Q2) | private-ex `shell/_40_guava/cbrd_28627` (#5467) is deleted in this issue's private-ex TC PR: the behaviour it pinned (keep within one OID set) leaves the engine, and its result checks go back to the TCs that covered the 9506a1b path; the reason goes into the TC PR body |
| Orchestrator by rule, 2026-12-08 (round 2 Q3) | `docs/tla/CBRD-28627/MAP.md` gets a superseded line at the top; ADR 0069 line 49 gets "superseded by CBRD-28689" with the reason, this directory and its `RESULT: OK` run; GLOSSARY `리프에서 받는 커버링 스캔` and `OID 묶음` lose their CBRD-28627 clauses (a key-order index scan holds no heap page between rows) |
| Orchestrator by rule, 2026-12-08 (round 2 Q4) | Comments on CBRD-28627 (reverted by CBRD-28689) and on CBRD-28426's JOB thread (the follow-up that took the cost back is reverted) are drafted and go up for confirmation with this issue's body draft; nothing is posted before the user's OK |

| Orchestrator for the user, 2026-12-08 (round 3 Q1) | TCs: the 12 isolation TCs of cubrid-testcases#4812 go back to their original statements (the revert's deterministic TC: other-session DML waits 0.0 s on the fixed build, checked with the #4812 two-session smoke). The barrier release gets one private-ex shell TC (heap scan inner, small data, low `max_hash_list_scan_size` / `parallel_hash_join_page_threshold`, short `page_latch_timeout_in_msecs`, judged by -836 = 0) only when the pre-fix build fails 3 of 3 within 180 s and the fixed build passes 3 of 3 containerized CTP runs; otherwise no ring TC: test.md's before/after load probes and the optdebug assert before `wave_cv.wait` stand in, and the JIRA body says why. No sql TC (the ring needs concurrent sessions). Documents: GLOSSARY staged hunk by hunk, the other session's uncommitted "OOS 파일" entry left alone |
| Orchestrator for the user, 2026-12-08 (round 4, after a per-item measurement of 87306c1252) | Option A stands: the whole revert plus the barrier release (ad9e40c570, c93073a05f, gated as recorded above). Measured with the two CBRD-28627 decision sites switched off one at a time (probe builds only): the JOB 3a/3b/3c gain (instructions:u -6.4/-3.8/-6.6%, release, data_buffer_size=512M, parallelism=4) comes 100% from the parallel worker decision (`open_inner_scan` `keep_heap_page`) and 0% from the serial decision (`qexec_execute_mainblock_internal`); the #4812 waits come from the serial decision; both off equals the revert within 0.1%. Declined: D (revert only the serial decision, keep the worker keep, release the index lookup page at the barrier too; the model's `option-at-barrier` passes it) and E (copy the rows of one page in one fix and let it go; a new mechanism outside a regression fix). Pre-CBRD-28426 speed came from the worker opening the innermost index lookup as a fixed scan (`cache_last_fix_page` + PEEK across rows, keys and leaves; f638ca0958 13d movie_info fetch parallel 1,377,638 vs serial 4,583,157). After the revert the worker's innermost fixed heap scan still keeps its page between rows, as before CBRD-28426; the barrier release breaks the ring. The shell ring TC is not adopted: the pre-fix optdebug build passed it 3 of 3 in containerized CTP (shell-20261208T054847Z-713471, shell-20261208T055314Z-825382, shell-20261208T055910Z-931563) |

## Open decisions

None: the frontier is empty (2026-12-08).

## Result

`tools/tla/tla-check docs/tla/CBRD-28689/` printed `RESULT: OK` (2026-12-08, run dir
`.git_ignored_dir/scratch/tla/CBRD-28689-20261208-142113-4154841`), on `WaveStopRelease.tla` sha256 `bbb0db8d50fa2220…`
and `WaveStopReleaseInd.tla` sha256 `f064b7492149827d…`:

- main (`Fix = "revert_barrier"`): 63,496 states (26,782 distinct), depth 41, no deadlock, `BarrierNoPage`,
  `EndWaveNoPage`, IndInv; `faults-timeout` (error and latch timeout, 2 faults): 90,190 (38,287), depth 41; scale
  (`scale-3-workers`: 3 workers, 3 records, 2 waves, 2 writes, LIMIT 1..13): 19,059,972 (5,844,636), depth 103.
- compared options: `option-at-barrier` 62,360 (26,976) and `option-at-stop` 61,134 (26,176) pass the claims.
- the 7 mutants fail as expected (4 deadlocks: develop index, heap and error paths, the revert alone; 2 x
  `BarrierNoPage`; `EndWaveNoPage`); the 5 witnesses are reached.
- IndInv is inductive (Apalache `WaveStopReleaseInd.apalache-1`, 1423 s, two workers, one leader, one writer, every
  value of the integer constants, every subset of the faults and inner kinds).
- TLAPS: 요청 없음. Trace validation: exempt (round 1 Q3); the implementation (engine `ad9e40c570` revert,
  `c93073a05f` barrier release, on develop `cc83b86d2a`) is tied to the model by the before/after load probes and the
  optdebug assert in `## Runtime evidence`.
