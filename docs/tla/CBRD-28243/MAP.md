# ListLatch — the readers of a list file shared by the workers of a parallel scan ask for the READ latch only

CBRD-28243. Engine read at develop `9bbc50d325` (worktree `cubrid-worktree/develop`); runtime probes on the develop
release archive build `9f39f237da`. The spec is the design of the fix; the engine as it is appears as the mutants
`code` (all four modes WRITE) and its parts `reset-w`, `subq-w`, `ovf-w`, `main-w`.

trace-exempt: design of a fix that is not implemented yet; the code mutants `code` and `subq-w` are reproduced on the release build of `9f39f237da` (`## Runtime reproduction`)

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A thread that only reads a list file never waits for a page latch of that list because of another thread that only reads it: every read of a tuple page or of an overflow continuation page asks for READ. | safety | CBRD-28243 body "읽기만 하는데도 WRITE 래치라 워커 둘이 서로를 기다립니다", Expected Result "두 질의가 같은 결과를 바로 반환합니다"; `query_list.h:616` `is_read_only` "when set, does not latch write"; CBRD-26522 (`a4b37fd802`) opens the inner list scan of a parallel scan's worker read-only (`px_scan_task.cpp:331`) |
| C2 | A parallel scan whose workers read one list file more than once (the scanned list again as the inner list of a join, by position as a hash list scan, in a subquery of the row) ends: no worker waits until the latch timeout. | liveness | CBRD-28243 Expected Result; comment 2026-12-03 (the hash list scan of a view referenced twice) |

## Refinement map (model -> code)

| Model | Code (develop `9bbc50d325`) | One step because |
|---|---|---|
| `pmode`, `cnt`, `wantP`/`wantM`/`wantC`/`qpos`, `Fix` | `pgbuf_latch_bcb_upon_fix` (`page_buffer.c:6972`): idle page granted; READ on READ granted with no waiter or to a holder (`7051-7073`); a holder of WRITE granted again (`7081`); a holder of READ asking for WRITE promoted when it is the only holder (`7090`), else its fixes are given up and added to the request (`7107-7110`, `7222-7224`); otherwise `pgbuf_block_bcb` (`7279`) | under the BCB mutex |
| `Release`, `Unfix` | `pgbuf_unfix` -> `pgbuf_wakeup_reader_writer`: the first waiter is granted; with a reader first, every waiting reader | under the BCB mutex |
| `nextp`, `WClaim` | `input_handler_list::get_next_page_with_fix` (`px_scan_input_handler_list.cpp:92`): `next_sector_index.fetch_add` and the worker's own sector bitmap | one atomic add; the bitmap is the worker's |
| `WFix` | the same function, `qmgr_get_old_page_read_only` (`:137`, READ) | one `pgbuf_fix` |
| `WPage` with `outer = 0` | a continuation page of an overflow tuple is let go (`:145-149`) | one `pgbuf_unfix` |
| `WInner`, `WScanNext`, `WGot` (`join_seq`, `subq_seq`) | `qfile_scan_next` (`list_file.c:5412`): the first page (`5422-5429`); the next page fixed (`5461-5467`) before the current one is let go (`5474`) | each `pgbuf_fix` / `pgbuf_unfix` one step |
| `WInner`, `WScanNext`, `WGot` (`join_jump`) | `scan_hash_probe_next` -> `qfile_jump_scan_tuple_position` (`list_file.c:5697`): the page of the saved position fixed (`5709-5716`, `5731-5737`) before the current one is let go (`5723`) | each `pgbuf_fix` / `pgbuf_unfix` one step |
| `InnerMode`, first row of a join | `parallel_scan::task::initialize` opens the inner list scan with `is_read_only = true` (`px_scan_task.cpp:327-331`); `scan_start_scan` copies it into the list scan id (`scan_manager.c:4618`) | the scan id is the worker clone's |
| `reset`, `ModeReset` | `qexec_next_scan_block_iterations` -> `scan_reset_scan_block` (`query_executor.c:13040`, `scan_manager.c:4835-4845`): `qfile_open_list_scan` sets `is_read_only = false` (`list_file.c:5831`) and the flag is not copied again. Design: the list scan id keeps the scan's `is_read_only` | the scan id is the worker clone's |
| `ModeSubq` | `task::row_body` -> `qexec_execute_dptr_list` (`px_scan_task.cpp:1113`) and the subqueries of the row's expressions -> `qexec_open_scan` -> `scan_open_list_scan (..., false)` (`query_executor.c:12318`). Design: READ | |
| `WOvfFix`, `WOvfUnfix`, `ModeOvf` | `qfile_assemble_overflow_tuple` (`list_file.c:5325`): each continuation page by `qmgr_get_old_page` (WRITE, `5367`), the one before it let go first (`5357`); the scan's own page stays fixed. Design: READ | each `pgbuf_fix` / `pgbuf_unfix` one step |
| `WScanEnd` | `qfile_end_scan_fix` / `qfile_close_scan` (`scan_manager.c:4836-4837`), `scan_end_scan` | one `pgbuf_unfix` |
| `WNext` | `task::execute`'s page loop: the next tuple of the outer page, then `qmgr_free_old_page` of the page | one `pgbuf_unfix` |
| `WErr` | `task::join_rows` / `row_body` error exits (`px_scan_task.cpp:1081`, `1116`), interrupt in `qmgr_get_old_page*` (`query_manager.c:2685`): the task ends its scans and `pgbuf_unfix_all` | pages are independent; no decision between the unfixes |
| `MJoin`, `MainHolds`, `ModeMain` | the thread that opened the parallel scan waits for the workers (`parallel_scan::manager`); a serial list scan of that thread on the same list (`qexec_open_scan`, `is_read_only = false`) keeps its current page fixed with WRITE meanwhile. Design: READ | |
| `row`, `kind`, `jumps`, `tgt`, `cur`, `ovfUsed`, `ret` | the worker clone's scan ids (`QFILE_LIST_SCAN_ID.curr_pgptr`, `curr_vpid`) | thread-local |

Callers of `qmgr_get_old_page` (code-index `callers`, 34 sites in 24 functions). Readers of a list another thread may
read at the same time: `qfile_scan_next`, `qfile_scan_prev`, `qfile_jump_scan_tuple_position`,
`qfile_start_scan_fix` (each already branches on `is_read_only`), `qfile_assemble_overflow_tuple` (always WRITE),
`sector_page_iterator::get_next_page` (`list_file.c:3811`, `3866`, WRITE: the parallel sort's input
`qfile_sort_get_next_parallel`, the parallel hash join's split and probe tasks, `qexec_gby_px_split_list`; each
holds one page of the list at a time and asks for no other page of it, so it can wait but not forever — the shape of
`opt-ovf-w`). Writers of a list (`qfile_add_overflow_tuple_to_list`, `qfile_append_list`,
`qfile_connect_list`, `qfile_copy_list_pages`, `qfile_set_tuple_column_value`, `qfile_overwrite_tuple`,
`qexec_*_put_next`, `scan_bitmap_marks::write`) and the result fetch (`xqfile_get_list_file_page`,
`sqmgr_execute_query`) run on a list no other thread reads: fault table, "concurrent writer".

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | variable types | — |
| `NoWait` | invariant | no thread is in a latch queue | C1 |
| `Finishes` | liveness, WF on each thread's own steps, `Faults = FALSE` | every thread reaches `done` | C2 |
| (deadlock check) | TLC | no state without a step before every thread is `done` | C2 |
| `IndInv` | inductive invariant (`TypeOK`, `NoWait`, `NoWaitInv`, `ReadOnlyInv`, `CountInv`, `MainInv`, `WorkerInv`) | implies C1 | C1 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `WErr` at every step of a worker that is not waiting: the worker lets every page go and ends |
| interrupt / query cancel | `WErr` (`qmgr_get_old_page*` returns NULL with `ER_INTERRUPTED` for a memory buffer page; the task ends) |
| lock timeout, deadlock victim | not applicable: no object lock is asked for between the fixes modeled |
| latch timeout | not modeled: it is the symptom (300 s, -72); C1 leaves no wait to time out. The mutants show the wait as a deadlock |
| conditional latch failure | not applicable: every fix modeled is unconditional |
| OOM | `WErr` (the tuple buffer of `qfile_assemble_overflow_tuple`, `list_file.c:5336`) |
| crash / `kill -9` | not applicable: a list file is a temporary file; nothing of it is recovered |
| spurious wakeup | not applicable: `pgbuf_timed_sleep` re-checks `resume_status` |
| concurrent DML, vacuum, HA log apply | not applicable: a temporary file's pages are read and written only by the query that owns the list |
| concurrent writer of the list | assumption A1: while more than one thread reads a list file, no thread writes it. The list a parallel list scan reads is complete before the scan opens (`scan_open_parallel_list_scan` reads `list_id->page_cnt` and the sector table once); the connect-by list, which its producer still appends to, is never scanned in parallel (`query_executor.c:12300`) |
| checkpoint, page flush, page replacement | not applicable: a fixed page is pinned; a page let go and read again is fixed again |
| nested statement (SP SQL from the client) | not modeled: it runs on another thread with its own lists |
| fairness | WF on each thread's steps; the BCB queue is first-come. With C1 no thread queues, so C2 needs no fairness of the latch |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-code-deadlock` | the engine: every mode WRITE; rows read the scanned list again in order | deadlock (17 steps): two workers each hold an outer page READ; each asks for WRITE on the other's page | C2 |
| `mutant-code-wait` | the same | `NoWait` violated | C1 |
| `mutant-code-hash-deadlock` | the engine; rows read the list by position (hash list scan) | deadlock | C2 |
| `mutant-reset-w-deadlock`, `mutant-reset-w-wait` | only the inner scan of a join asks for WRITE from its second outer row on | deadlock; `NoWait` violated | C2, C1 |
| `mutant-subq-w-deadlock` | only a subquery's list scan asks for WRITE (a fix that keeps the flag over the reset and nothing else) | deadlock | C2 |
| `mutant-main-w-deadlock` | only the thread that waits for the workers holds its page of the list with WRITE | deadlock: the workers queue for that page, the thread waits for the workers | C2 |
| `mutant-ovf-w-wait` | only the continuation pages of an overflow tuple are asked for with WRITE | `NoWait` violated | C1 |

Comparison (an option, not the design): `opt-ovf-w` and `opt-ovf-w-live` run the design with `ModeOvf = "W"` and
expect pass with `TypeOK`, the deadlock check and `Finishes`: a WRITE latch on continuation pages alone makes
workers wait for each other but never forever, because a thread that holds a continuation page asks for nothing
before it lets the page go.

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-all-done` | every thread done |
| `witness-shared` | a page fixed by two threads at once |
| `witness-reset-scan` | the inner scan of a join reading after its first reset |
| `witness-ovf-read` | a continuation page fixed with the scan's pages held |

## Decisions

| # | Decision | Settled | In the spec |
|---|---|---|---|
| D1 | C1 is "no wait", not "no deadlock": continuation pages of an overflow tuple are read with READ too | round 1 Q1, 2026-12-03 | `ModeOvf = "R"` in the design cfgs; `mutant-ovf-w-wait`; `opt-ovf-w` is the option not taken |
| D2 | The latch mode is decided once: a list scan is read-only unless it states that it updates tuples in place (ADR 0077). Not per call site | round 1 Q2 | every `Mode*` is "R"; `mutant-reset-w-*`, `mutant-subq-w-deadlock`, `mutant-main-w-deadlock` are the call sites a per-site fix can miss |
| D3 | Assumption A1 (no writer while more than one thread reads the list) is accepted; an optdebug assert guards it in the implementation | round 1 Q3 | fault table "concurrent writer of the list"; the model has no writer |
| D4 | The readers behind `sector_page_iterator::get_next_page` (parallel sort input, GROUP BY split) are in scope and read with READ; the hash join split kept WRITE until the develop merge 6776a8391a removed that path (below) | round 2 Q4, 2026-12-03 | not a model action: one page held at a time, the shape of `opt-ovf-w`; C1 covers it as "every read" |
| D5 | No environment gate: the change is the latch mode of an existing path, and a gate would leave -72 at the default | round 2 Q5 | — |

In-place updaters found by code-index `callers` of `qfile_set_tuple_column_value` / `qfile_overwrite_tuple`
(the only functions that write through a scan's page): `parallel_scan::renumber_instnum_lists`
(`px_scan_instnum.cpp:333-344`) and `qexec_recalc_tuples_parent_pos_in_list` (`query_executor.c:31231-31354`).
A write that calls neither function (found in review of PR #8912, 2026-12-04): the hash join split writes the hash key
into the tuple of its input page (`hjoin_update_tuple_hash_key`; `hjoin_split_qlist` and
`parallel_query::hash_join::split_task::execute`). Both keep WRITE on that page: the serial scan sets
`is_read_only = false`, the split's `sector_page_iterator::get_next_page (..., for_update)` probes with READ and takes
WRITE only on a tuple page, which no other thread fixes (a sector belongs to one worker), so C1 is not affected; an `rg`
over `OR_PUT_*` on tuple pointers in `src/query` finds no other writer.
Superseded 2026-12-04 (develop merge 6776a8391a): CBRD-28345 (PR #8863) deleted `hjoin_update_tuple_hash_key` and
`px_hash_join_task_manager.cpp`; the new hash join reads its input with `qmgr_get_old_page_read_only` and dirties only
pages from `qmgr_get_new_page`, so `for_update` and the split's `is_read_only = false` were removed with the merge.

## Runtime reproduction

develop release archive build `9f39f237da` (`CUBRID 11.5.0.3205-9f39f23`), CS mode, one private server per probe
(`tools/fast-gate/fast-cs-csql.sh`), `parallelism=8`, `parallel_scan_page_threshold=8`, table `dl_t` of the issue
(40000 rows). Scripts and outputs: `.git_ignored_dir/scratch/cbrd28243/{sql,out1,out2}`.

| Probe | Statement | Serial (`NO_PARALLEL_SCAN`) | Parallel | Mutant |
|---|---|---|---|---|
| `p0_join` | the issue's `c c1 left join c c2 on c2.i = c1.v` | 40000 / 1980000 in 0.47 s | not ended at 150 s (job timeout) | `code`, `reset-w` |
| `p1_subq`, `p1l_subq` | `select count(*), sum((select /*+ NO_PARALLEL_SCAN */ c2.v from c c2 where c2.i = c1.v + 1)) from c c1` | 40000 / 1980000 in 0.88 s | "unilaterally aborted" after 313 s; server log `page_buffer.c` `ERROR CODE = -72` (3 lines) | `subq-w` |
| `p2_main`, `p2t_main` | serial outer `c c1` (hint) with a correlated `count(*)` subquery over `c` without the hint | 3 in 0.08 s | 3 in 0.05 s: the trace shows the subquery's scan without parallel workers | `main-w` not reproduced: no statement found in which the thread that waits for the workers holds a page of the list they read |

Not run: the hash list scan shape of the 2026-12-03 comment (`code-hash`), an overflow tuple in the shared list
(`ovf-w`).

## Dead expressions

TLC counts an operator's body once per call site, so a line is listed when one of its call sites never runs it.

| Lines | Why never evaluated in a pass cfg |
|---|---|
| `ListLatch.tla:106`, `ListLatch.tla:107`, `ListLatch.tla:108`, `ListLatch.tla:109`, `ListLatch.tla:110`, `ListLatch.tla:111`, `ListLatch.tla:112`, `ListLatch.tla:113` | the queueing branch of `Fix`: with every mode READ no request waits (C1). It fires in every mutant cfg and, for `WOvfFix` and the fixes behind it, in `opt-ovf-w` |
| `ListLatch.tla:95`, `ListLatch.tla:134` | `Unfix` of a page the thread fixed twice, at the call sites where it has one fix: the continuation page (`WPage`, `WOvfUnfix`). The branch fires at `WGot`, `WScanEnd` and `WNext` (the inner scan on the worker's own outer page) |
| `ListLatch.tla:120`, `ListLatch.tla:123`, `ListLatch.tla:124`, `ListLatch.tla:125`, `ListLatch.tla:126`, `ListLatch.tla:127`, `ListLatch.tla:128`, `ListLatch.tla:129`, `ListLatch.tla:130`, `ListLatch.tla:144`, `ListLatch.tla:244`, `ListLatch.tla:245`, `ListLatch.tla:246`, `ListLatch.tla:247` | `Release` and the rest of `WErr` in the cfgs run with `Faults = FALSE` (`live`, `scale-3-workers`, `opt-ovf-w`, `opt-ovf-w-live`); they fire in the main cfg and in `scale-3-pages` |
| `ListLatch.tla:96`, `ListLatch.tla:234`, `ListLatch.tla:235` | the second row of an outer page in `scale-3-workers`, run with `Rows = 1` to bound the third worker's states; it fires in every cfg with `Rows = 2` |

## Result

2026-12-03, round 1 (decisions Q1-Q3 open: the design cfg is the recommended answers, C1 with every mode READ).
`tools/tla/tla-check docs/tla/CBRD-28243` -> `RESULT: OK`, run dir
`.git_ignored_dir/scratch/tla/CBRD-28243-20261203-170829-1980178` (52 cfgs passed, 0 failed).

| cfg | Result |
|---|---|
| `ListLatch` (2 workers, 2 tuple pages + continuation page, 2 rows, 1 jump, faults) | pass, 924241 states / 211862 distinct, depth 31 |
| `ListLatch.scale-3-pages` | pass, 8638395 / 1754318, depth 41 |
| `ListLatch.scale-3-workers` (1 row, no faults) | pass, 718401 / 231030, depth 30 |
| `ListLatch.live` (`Finishes`) | pass, 511637 / 174346, depth 33 |
| `opt-ovf-w`, `opt-ovf-w-live` | pass, 5072013 / 1549548 depth 41; 511637 / 176294 depth 33 |
| 8 mutants | each the expected deadlock or `NoWait` violation (depth 7 to 17) |
| 4 witnesses | each reached |
| `ListLatchInd.apalache-*` (34 cfgs) | pass: `IndInv => C'` for each conjunct C of IndInv; `NoWait`, `NoWaitInv`, `MainInv`, `WorkerInv` over all 29 transitions at once, `TypeOK` and `CountInv` in 8 transition parts, `ReadOnlyInv` in 6 parts and 8 single transitions (parts 1 and 4 timed out at 1500 s as groups of four) |

IndInv is inductive by Apalache for 2 workers, 3 tuple pages and the continuation page, every natural `Rows >= 1`
and `MaxJump`. Liveness holds inside TLC's bounds only. TLAPS 요청 없음. Trace validation: trace-exempt (no
implementation yet). Engine sha read: develop `9bbc50d325`; runtime probes: release archive build `9f39f237da`.

Spec sha256 (`summary.txt` of the run):

```
4b7ad1b5f7b619a9e4989bb0f07c6a31be7955078887e9d437c6a534b4ef11af  ListLatch.tla
b3387167e76e7edf4561e9b2a01724fcbbb5dc75fd7e0120fd813e759947837f  ListLatchInd.tla
e2961679a8eeb2699d86187f884cd8befd275ecfe94a87e37c83356b621f3b9f  ListLatch.cfg
```
