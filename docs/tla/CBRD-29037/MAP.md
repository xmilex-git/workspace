# CBRD-29037 — counting data page disk reads (grill-with-tla, 2026-12-17)

Model `IoRead.tla`: the page buffer's miss path (`pgbuf_claim_bcb_for_fix`) and the two readers of a
data page disk read count — statdump's `Num_data_page_ioreads` (`PSTAT_PB_NUM_IOREADS`) and the batched
nested-loop join's miss signal (`scan_next_index_lookup_heap`, CBRD-28887). Two threads of one
transaction (the leader `L`, a parallel worker `W`) look up heap pages; a third thread `H` (a daemon such
as a vacuum worker, a request that is not a query, or a helper borrowing the transaction index) reads one
page of its own; a statdump of another transaction watches, and may stop and start again (`Watch`).
`Design` is the counting design under decision. Engine sha: develop `ac6dd56b81` (the counting code is as
merged by CBRD-28887, `69ce4d29d3`; unchanged to `a777976d7c`).

trace-exempt: design under decision (D3, round 1): no implementation of the chosen design exists yet;
develop's counting is two adjacent statements in one function (`page_buffer.c:9324`, `:9328`) and the
wait branch (`:9257`), and the CS run below measured its one runtime consequence (thread entry counter
sum = disk reads + waits). The chosen design gets trace validation when it is implemented.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | `Num_data_page_ioreads` rises by the number of data page physical reads made while someone watches statistics, each read once, as the reads happen. | CBRD-29037 Specification Changes ("statdump 의 Num_data_page_ioreads ... 지금과 같습니다"); develop adds a read to the global value only while `perfmon_is_perf_tracking ()` (`perf_monitor.h:1017`, `:1575`: `n_watchers > 0`) and only on the holder path (`page_buffer.c:9328`) |
| C2 | A heap lookup in `scan_next_index_lookup_heap` signals a miss (`nl_miss_notify`) exactly when its page fix did not find the page in the buffer: the thread read it, or waited for another thread's read of it. Another thread's reads never make it signal. | CBRD-28887 PR #9217 ("영구 볼륨 페이지의 버퍼 miss(디스크 읽기 또는 다른 스레드의 읽기 대기)"); `thread_entry.hpp:257` comment; CBRD-29037 AC2 |
| C4 | A data page disk read writes no global (shared) counter: the read path adds to fields of its own thread entry only. | owner 2026-12-17 via the orchestrator ("돌릴때는 글로벌에 안쓰니 CAS연산 부담이 적어서 좋잖아"), D3 |

## Open claims (round 1, the owner's)

| # | Claim | Source | State |
|---|---|---|---|
| C1r | C1 weakened to rest: once every reader's reads have been added (each query ended and folded, every other reader folded), `Num_data_page_ioreads` equals the physical reads made while watched. | the owner's fold-at-query-end design (D3) does not keep C1 (`mutant-fold-end-now`) | asked in Q1 |

## Dropped claims

| # | Claim | Source | State |
|---|---|---|---|
| C3 | A data page physical read raises one counting mechanism: the thread entry counter or perfmon, not both. | CBRD-29037 AC1 | restored by D2, dropped again by D3 (both counters stay) |
| C2b | A heap lookup signals exactly when its own fix read the page from disk. | round 1 of D2, option (b) | moot with D3 (the join keeps `pgbuf_io_read_cnt`, C2) |

## Decisions (grill-with-tla, 2026-12-17)

| # | Decision | Settled in the spec | Struck options |
|---|---|---|---|
| D1 | superseded by D2. Was: the two counters stay, AC1 dropped, no engine change. | — | — |
| D2 | superseded by D3. Was: the owner reduced the two counters to one (C3). | — | the one-counter options of the D2 round (table below) |
| D6 | Q4 (owner 2026-12-18, "걍 k1으로 진행"): k1. The page buffer's own fix and unfix counts (`pgbuf_fix_req_cnt`, `pgbuf_pg_unfix_cnt`, the flush daemon's inputs) and perfmon's fetch and unfix statistics both stay as in develop, and the flush daemon keeps zeroing the entries; FixCount `two` is the design, `witness-reset-race` stays a known develop behavior of a heuristic input. | FixCount.cfg, FixCount.witness-reset-race.cfg, round 3 measurements | m (one never-zeroed count, FixCount.compare-one-mono), m' (FixCount.mutant-one-reset), k2 (daemon keeps the last sum) |
| D5 | Q3 (2026-12-17, decided by the owner's condition "성능이 빨라진다면"; put on hold 12-17 by the owner, "왜 느려져?", answered by round 3, confirmed 12-18): perfmon's page fix/unfix counters stay as in develop; the 64-shard prototype `23b60bb981` is not part of the change (round 2 measurements: warm −5.6 %, cold equal, OLTP +4.8 % inside the overlap). | Round 2 measurements | S (thread-index shards) |
| D4 | Q1 of round 1 (owner 2026-12-17, "g 로 해 그럼"): option (g). A data page disk read made while someone watches raises `THREAD_ENTRY::pgbuf_io_read_watched_cnt` (the check is `perf->is_perf_tracking`, read once at the fix start); `xperfmon_server_copy_global_stats` adds the sum over every thread entry and the main entry to `Num_data_page_ioreads`; the watched transaction's row and a traced thread's row take the read as before; `pgbuf_io_read_cnt` stays for the join (C2). Implemented on branch `CBRD-29037` `c864638219` (on develop `6951d57c28`; a read with a NULL `thread_p` counts in the caller's own entry, and a watched read of a thread without a transaction adds only to the sum, as develop's `perfmon_add_at_offset` range check did). | `compare-pull` | (f) `mutant-fold-end-*`, (h0) `mutant-pull-no-watch-check`, (h1) per-watch-change walks, (a) `mutant-develop-global-on-read` |
| D3 | The owner (2026-12-17, third direction): both counters stay; the thread-side counter is a field of the thread entry (`THREAD_ENTRY`), not a TLS variable; `Num_data_page_ioreads` is not raised by each read in the global statistics but added from the thread side ("질의 끝날때 통합", when statistics are on) — C4. | `mutant-develop-global-on-read` (develop writes the global value on each read) | develop's per-read global add as the end state |

## Round 1 options (Q1: how the thread side feeds `Num_data_page_ioreads`, D3)

| Option | Design / cfg | Read path | `Num_data_page_ioreads` | TLC |
|---|---|---|---|---|
| (a) develop | `develop`, `IoRead.cfg`, `compare-develop-watch` | `pgbuf_io_read_cnt++`, and while watched `ATOMIC_INC_64` on the global value (plus the plain add to the watched transaction's row) | current at every moment | C1, C2 pass (also with the watch stopping and starting, NW 2); C4 violated (`mutant-develop-global-on-read`) |
| (f) fold at query end (the owner's words) | `fold_end`, `compare-fold-end-rest` | `pgbuf_io_read_cnt++` (misses, join) and a second field of disk reads (all volumes); no global write | the query end (L: end of execution, W: end of its task) adds the thread's reads when someone watches then | C2, C4 pass; C1 violated mid-query (`mutant-fold-end-now`: 0 while the query runs); C1r violated by a reader with no fold point (`mutant-fold-end-query-only`) and by a watch that stops before the fold (`mutant-fold-end-watch`); C1r passes only with a fold point for every reader and a watch that does not change (`compare-fold-end-rest`, Fold own, NW 0) |
| (h1) pull, no watch check, sums at watch changes (the owner's second question) | `pull_snap`, `compare-pull-snap` | `pgbuf_io_read_cnt++` and the disk-read field on every read, no check | statdump shows the sum kept at the last watch stop plus (while watched) the sum now minus the sum taken at the watch start; each change of `n_watchers` across 0 walks every thread entry | C1, C2, C4 pass with the watch stopping and starting (NW 2) |
| (h0) pull, no watch check, no sums at watch changes | `pull` with Mutant `pull_all`, `mutant-pull-no-watch-check` | as (h1) | the sum since the server started | C1 violated: reads made while nobody watched are counted (`statdump -c` and the hit ratio computed from it change) |
| (g) pull at statdump | `pull`, `compare-pull` | `pgbuf_io_read_cnt++` and, when `perfmon_is_perf_tracking ()` (the check develop makes now), a second field of watched disk reads; no global write | the statdump copy (`xperfmon_server_copy_global_stats` → `perfmon_get_peek_stats`) sums that field over every thread entry (`pgbuf_monitor_sum_fix_req`'s walk) | C1, C2, C4 pass with the watch stopping and starting (NW 2); counting the field without the watch check violates C1 (`mutant-pull-no-watch-check`) |

## Performance rules per option (cpp-perf-rules, read 2026-12-17 after the owner's question)

| Rule | (a) develop | (f) | (g) | (h1) | (h0) |
|---|---|---|---|---|---|
| GLOB-09 / A27 (shard global counters, sum on read) | violates: one global counter all readers `ATOMIC_INC_64` while watched | keeps (thread shard), merges per query | keeps (thread shard, sum on statdump read) | keeps, but sums on every watch change too | keeps |
| COH-04 / COH-01 (one writer per line) | violates: c2c line `NUM_FETCHES`+`NUM_IOREADS` 13 HITM (ioread offset 9 of 787 HITM) | keeps | keeps (owner writes; statdump only reads) | keeps | keeps |
| PAR-01 (no atomic per item) | violates (atomic per read) | keeps | keeps | keeps | keeps |
| GLOB-01 / A21 (global read once into a local) | keeps: `perf.is_perf_tracking` read once per fix (`page_buffer.c:2353`) and passed by `&perf` | keeps | keeps: reuses `perf->is_perf_tracking` | no check | no check |
| GLOB-02 / A22 (hot global alone on its line) | keeps: `pstat_Global` 56 B at `0x1614d00`, line shared only with `perfmon_Num_retired_blocks` (written on table growth); c2c 245 loads, 0 stores, 0 HITM | same | same | same | same |
| GLOB-05 / A24 (TLS in hot path) | keeps: `thread_p` passed, no `tl_Entry_p` lookup | keeps | keeps | keeps | keeps |
| usage protocol 3 (correctness > performance) | — | violates C1 (`mutant-fold-end-*`) | — | — (cost moves to watch changes: 2 walks of 4,235 entries, ~43–45 µs each cold, per query when the slow query log watches each execution) | violates C1 |

## Superseded options of the D2 round (reduce to one counter)

| Option | Design / cfg | TLC |
|---|---|---|
| (b) perfmon only, own reads | `perfmon_always`, `compare-perfmon-one` (ArrMode always, Rows stable, Borrow array) | C1, C2b, C3 pass; C2 violated (`mutant-perfmon-always-arr`); a worker with no array (`mutant-perfmon-always`), a row that moves on `perfmon_expand_tran_stats` (`mutant-perfmon-rows-move`), a borrowed thread adding to the leader's row (`mutant-perfmon-borrow-row`) violate C2b |
| (b') thread entry only, own reads | `fold_read`, `compare-fold-read` | C1, C2b, C3 pass; C2 violated (`mutant-fold-read`) |
| (c) one counter of misses | `fold_wait`, `perfmon_wait` | C2, C3 pass; C1 violated (`mutant-fold-wait`, `mutant-perfmon-wait`) |
| (e) perfmon reads plus its page lock waits | `perfmon_lockwait`, `compare-perfmon-lockwait` | C1, C2, C3 pass; a moving row violates C2 (`mutant-perfmon-lockwait-rows-move`) |

## Refinement map (model -> code)

| Model | Code (develop `ac6dd56b81`) | One step because |
|---|---|---|
| `buf[p]` | the BCB of the page in the hash chain (`"in"`), the page's entry in the buffer lock chain `hash_anchor->lock_next` while its holder reads it (`"loading"`), neither (`"out"`) | `hash_anchor->hash_mutex` guards both chains |
| `Start(t)` | `scan_next_index_lookup_heap` (`scan_manager.c:8970`) reads `io_before = thread_p->pgbuf_io_read_cnt` (perfmon designs: `perfmon_get_from_statistic (thread_p, PSTAT_PB_NUM_IOREADS)`) | the thread's own field, single writer; a perfmon read is a plain load of the current row |
| `Fix(t)` hit | `pgbuf_fix` finds the BCB in the hash chain | under `hash_mutex` |
| `Fix(t)` read | `pgbuf_claim_bcb_for_fix`: `pgbuf_lock_page` returns `PGBUF_LOCK_HOLDER` (`page_buffer.c:8905`), `pgbuf_allocate_bcb`, `pgbuf_io_read_cnt++` (`:9324`), `perfmon_inc_stat_for_trace (PSTAT_PB_NUM_IOREADS)` (`:9328`, `perfmon_add_at_offset`: `global_stats` by `ATOMIC_INC_64`, `m_px_stats` for a worker that has one, global only for one that has none, `perf_monitor.h:1061-1087`), then `dwb_read_page`; L's row pointer `pstat_Global.tran_stats[tran_index]` is loaded here | the holder entry in the lock chain makes this thread the page's only reader; the thread entry counter and the worker array are this thread's own, the global value atomic |
| `Store(t)` | the plain add `pstat_Global.tran_stats[tran_index][offset] += amount` (`perf_monitor.h:1084`) through the pointer loaded in `Fix`: develop when the transaction is watched or traced (`wArr`), the perfmon designs always | a plain read-modify-write outside any lock; `perfmon_expand_tran_stats` can publish a new block in between |
| `Fix(t)` wait | `pgbuf_lock_page` finds the page in the lock chain and `pgbuf_sleep`s (`:8847`) | `hash_mutex` released by the sleep |
| `ReadDone(t)` | the holder's `pgbuf_unlock_page` after the read: the BCB enters the hash chain, waiters are woken | under `hash_mutex` |
| `Wake(t)` | `pgbuf_lock_page` returns `PGBUF_LOCK_WAITER` (woken or interrupted; `perfmon_inc_stat (PSTAT_LK_NUM_WAITED_ON_PAGES)` at `:8888`/`:8896`); `pgbuf_claim_bcb_for_fix` does `pgbuf_io_read_cnt++` when `fetch_mode != NEW_PAGE` on a permanent volume (`:9257`), sets `*try_again`, the caller looks the page up again | the thread's own field; the perfmon adds of `perfmon_wait`/`perfmon_lockwait` are taken as one step because their cfgs keep rows in place (Rows stable) or grow no table |
| `End(t)` | `scan_manager.c:8985`: the counter `!= io_before` → `nl_miss_notify` (`qexec_nl_batch_note_miss`, `query_executor.c:14170`: batching becomes active for the rest of the statement) | the thread's own field |
| `Merge` | `perfmon_add_values_to_local` of the worker's array by the leader after it joined the worker (`px_scan_trace_handler.cpp:119`, `px_query_executor.cpp:301,320`, `query_hash_join.c:9440,11915`, `px_merge_join.cpp:94`), not inside a heap lookup | leader thread only |
| `Expand` | `perfmon_expand_tran_stats` (`perf_monitor.c:3370`, from `logtb_expand_trantable` when `logtb_allocate_tran_index` finds the table full): `memcpy` of every row to a new block, then the new `tran_stats` is published; an add through a pointer loaded before lands in the retired block ("A daemon that still writes to an old array loses that update", `perf_monitor.c:3366`) | the copy and the publish are taken as one step: an add between them is lost like one after both |
| `Evict(p)` | page replacement of an unfixed BCB | under the BCB and hash mutexes |
| `ForeignRead` | H's `pgbuf_claim_bcb_for_fix` read: a vacuum worker (`vacuum_worker_task`, `vacuum.c:946`), log recovery at restart (`log_recovery`, `log_recovery.c:781`), a request that is not a query (`xlocator_fetch`, `xstats_update_statistics`, `xbtree_load_index`, `xqfile_get_list_file_page`, loaddb), or a helper that borrows the transaction index (`qexec_gby_px_worker`, `query_executor.c:8426`; the sort and hash join helpers) | as `Fix` read, H's own thread entry |
| `FoldEnd(t)` | `fold_end` only: L at the end of `xqmgr_execute_query` (`query_manager.c:1463`), W at the end of its task, adding the thread's disk-read field to the global value when `perfmon_is_perf_tracking ()` | one atomic add |
| `FoldH` | `fold_end` with Fold = "own": H's fold point at the end of its loop or request (`css_internal_request_handler`, `server_support.c:531`; the vacuum worker task; the end of recovery) | one atomic add |
| `Watch` | `perfmon_start_watch` / `perfmon_stop_watch` (`perf_monitor.c:3514`, `:3548`) moving `n_watchers` across 0: statdump starting or ending, `SET @collect_exec_stats`, the slow query log of one execution (`net_exec_log_start`, `network_interface_sr.cpp:6832`, when `sql_trace_slow_msecs >= 0`) | `ATOMIC_INC_32` |
| `tcnt[t]` | develop, `fold_end`, `pull`: `thread_p->pgbuf_io_read_cnt`; `fold_read`/`fold_wait`: the one counter of that design | single writer |
| `tphys[t]`, `hcnt` | `fold_end`: a new thread entry field of disk reads (all volumes, as `PSTAT_PB_NUM_IOREADS` counts them); `pull`: the same field raised only while `perfmon_is_perf_tracking ()`; `hcnt` is H's (and the fold designs' third counter) | single writer, plain add |
| `watch`, `nw` | `pstat_Global.n_watchers > 0`; watch changes so far | |
| `fdone`, `hfold` | the fold of L/W and of H done | |
| `gstat`, `tstat`, `wstat` | `pstat_Global.global_stats`, `pstat_Global.tran_stats[tran]`, the worker's `m_px_stats`, at `PSTAT_PB_NUM_IOREADS` | |
| `tlw`, `wlw` | `tran_stats[tran]` and `m_px_stats` at `PSTAT_LK_NUM_WAITED_ON_PAGES` (`Num_page_locks_waits`) | read only by `perfmon_lockwait` |
| `wArr` | `perfmon_parallel_stats_needed` at the worker's start (`perf_monitor.c:3646`: on trace or `is_watching[tran]`); develop's leader writes `tran_stats` under the same condition; `ArrMode = "always"`: every worker gets its own array | decided once per statement |
| `pend`, `nx` | L's add between `Fix` and `Store` (`"cur"`; `"stale"` once `Expand` published a new block); expansions so far | |
| `Sig(t)` | develop, `fold_*`: the thread entry counter; perfmon designs: `perfmon_get_from_statistic (thread_p, PSTAT_PB_NUM_IOREADS)` (`perf_monitor.h:1466`: a worker with no array returns 0 after `assert (false)`), plus `PSTAT_LK_NUM_WAITED_ON_PAGES` for `perfmon_lockwait` | |
| `GView` | statdump's global value (`xperfmon_server_copy_global_stats`); `fold_read`/`fold_wait`: the sum of the thread entry counters; `pull`: the sum of the watched-read fields over every thread entry, taken in `perfmon_get_peek_stats` (`perf_monitor.c:4327`); `pull_snap`: `gacc` + (while watched) that sum minus `snap` | |
| `gacc`, `snap` | `pull_snap`: the value kept at the last `perfmon_stop_watch` that took `n_watchers` to 0, the sum taken at the `perfmon_start_watch` that took it from 0 | under a lock taken by both (watch changes are rare except with the slow query log) |
| `Design` | `develop`: as merged. `fold_read`: one thread entry counter of physical reads, perfmon's value derived from it. `fold_wait`: the same counter also counting waits. `perfmon_always`: `PSTAT_PB_NUM_IOREADS` counted in the thread's own values whether or not anyone watches, the thread entry counter removed. `perfmon_wait`: the same, the waits also counted there. `perfmon_lockwait`: `perfmon_always`, and the join adds `PSTAT_LK_NUM_WAITED_ON_PAGES`, also counted in the thread's own values always. `fold_end`: D3 as worded, fold at the query end. `pull`: D3 with the sum taken when statdump reads. `pull_snap`: the owner's second question, no watch check, sums at watch changes | the option under decision |
| `Rows` | `"move"`: develop's `perfmon_expand_tran_stats` (one block, copied); `"stable"`: a row keeps its address when the table grows | the option under decision for the perfmon designs |
| `before`, `ev`, `missed`, `own`, `pr`, `phys`, `wphys`, `sigErr`, `sigOwn`, `twoMech`, `waited`, `wmiss`, `rdg`, `hr` | ghosts | not code |

Callers: `pgbuf_claim_bcb_for_fix` is the one place a data page is read into the buffer
(`pgbuf_fix` → hash miss); the other `PSTAT_PB_NUM_IOREADS` increment (`page_buffer.c:5355`) is inside
`#if defined(ENABLE_UNUSED_FUNCTION)`. The miss signal has the one reader `scan_next_index_lookup_heap`;
its notifier is set for the serial join (`query_executor.c:12337`, `:17726`) and for the inner scans of a
parallel heap scan's workers (`px_scan_pre_execution_info.cpp:221`). SA mode has no waits: `pgbuf_lock_page` is
`SERVER_MODE` only. `perfmon_parallel_stats_needed` has 11 callers (px scan, px query, px merge join,
hash join, external sort, btree load, heap file); the perfmon designs need an array for every worker
that runs a heap lookup with a notifier (px scan, px query task).

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `StatCountsReads` | invariant | `GView = wphys` (reads made while watched) | C1 |
| `StatCountsReadsAtRest` | invariant | `AtRest => GView = wphys` | C1r (open) |
| `NoGlobalOnRead` | invariant | no read step wrote the global value | C4 |
| `SignalIffMiss` | invariant | no lookup ended with signal ≠ missed | C2 |
| `SignalIffOwnRead` | invariant | no lookup ended with signal ≠ own read | C2b (open) |
| `OneMechanism` | invariant | no physical read raised both the thread entry counter and perfmon | C3 (dropped by D3) |
| `IndInv` | inductive invariant | `TypeOK`, develop constants, `LookupCount`, `Holder`, `OneHolder`, `PageSet`, `LookupIdx`, `PhysSplit`, `WatchAll`, `WStat`, `TStat`, `LockWaits`, `Pend`, `MergedDone`, `TwoMechReads`, `StatCountsReads`, `SignalIffMiss` | C1, C2 (develop) |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `dwb_read_page` / `pgbuf_allocate_bcb` failure: both counters are already raised before the read (`:9324`, `:9328`) in develop, so a failed read counts as a read in both; not modeled: it moves every counter of every design the same way and no claim separates them |
| interrupt / query cancel | an interrupted wait returns `PGBUF_LOCK_WAITER` like a woken one (`:8849-8897`): `Wake` covers both |
| lock timeout, deadlock victim | not applicable: no lock |
| conditional latch failure | not applicable: the counting is before the latch |
| OOM | the worker array's `calloc` (`perf_monitor.c:3586`) failing leaves the worker with no array: `ArrMode = "any"` (`mutant-perfmon-always`) is that state for the perfmon designs |
| crash / `kill -9` | not applicable: counters are memory only |
| spurious wakeup | `Wake` is enabled only once the holder finished (`buf # "loading"`); a wake before that is the interrupt row |
| concurrent DML, vacuum | not applicable: the claims are about counts, not row versions |
| checkpoint, flush, page replacement | `Evict` (bounded by `NE`), so a page can miss again |
| HA log apply | not applicable |
| nested statement (SP SQL), slow query log | `perfmon_start_watch` of a nested statement or of `net_exec_log_start` (`network_interface_sr.cpp:6832`) `memset`s `tran_stats` on the leader thread between its heap lookups (`perf_monitor.c:3537`); no lookup window contains it, so C2/C2b are not affected in any design; not modeled |
| transaction table growth | `Expand` (bounded by `NX`): enabled (NX = 1) only in the `perfmon_always`/`perfmon_lockwait` cfgs, where a claim reads L's `tran_stats` row; develop and the fold designs read no row in any claim (NX = 0, P96); `perfmon_wait` cfgs keep NX = 0 since that option already fails C1 |
| other threads of L's transaction | every thread that shares the transaction index while L runs a lookup is a parallel worker with `m_uses_px_stats` (its adds go to its own array or to the global value only), so no third writer of L's row is modeled |
| statdump starting or stopping | `Watch` (bounded by `NW`): NW = 2 in `compare-develop-watch`, `compare-pull`, `mutant-pull-no-watch-check`, NW = 1 in `mutant-fold-end-watch`; NW = 0 elsewhere, where every claim reads one watch window |
| reads outside a query | `ForeignRead` (H): enabled (Borrow array) in the fold and perfmon option cfgs, where C1/C1r count every reader; develop's main cfg keeps two threads (IndInv), and `compare-develop-watch` enables it |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-no-wait-count` | develop without `pgbuf_io_read_cnt++` on the wait branch (`:9257`) | `SignalIffMiss` violated | C2 |
| `mutant-wait-counts-stat` | develop also counting `PSTAT_PB_NUM_IOREADS` on the wait branch | `StatCountsReads` violated | C1 |
| `mutant-fold-read` | option (b') | `SignalIffMiss` violated: the waiter's lookup missed and its counter did not move | C2 |
| `mutant-fold-wait` | option (c), thread entry store | `StatCountsReads` violated: a wait counts as a read | C1 |
| `mutant-perfmon-always` | option (b), a worker with no array (develop's `perfmon_parallel_stats_needed`) | `SignalIffOwnRead` violated: the worker reads 0 before and after its own read | C2b |
| `mutant-perfmon-always-arr` | option (b), every worker with an array | `SignalIffMiss` violated: the wait case | C2 |
| `mutant-perfmon-rows-move` | option (b), develop's `perfmon_expand_tran_stats` | `SignalIffOwnRead` violated: L's add lands in the retired block | C2b |
| `mutant-perfmon-wait` | option (c), perfmon store | `StatCountsReads` violated | C1 |
| `mutant-perfmon-lockwait-rows-move` | option (e), develop's `perfmon_expand_tran_stats` | `SignalIffMiss` violated | C2 |
| `mutant-perfmon-borrow-row` | option (b), a borrowed thread without an array adding to the leader's row | `SignalIffOwnRead` violated | C2b |
| `mutant-fold-end-now` | option (f) read mid-query | `StatCountsReads` violated: statdump 0 while the query read 1 | C1 |
| `mutant-fold-end-query-only` | option (f), H without a fold point | `StatCountsReadsAtRest` violated: H's read never added | C1r |
| `mutant-fold-end-watch` | option (f), the watch stops before the fold | `StatCountsReadsAtRest` violated: a read made while watched dropped | C1r |
| `mutant-develop-global-on-read` | develop's per-read `ATOMIC_INC_64` on the global value (`perf_monitor.h:1061`), the step D3 removes | `NoGlobalOnRead` violated | C4 |
| `mutant-pull-no-watch-check` | option (g) raising the field on every read | `StatCountsReads` violated: reads made while nobody watched counted | C1 |

## Comparison cfgs (options, claims each keeps)

| cfg | Keeps |
|---|---|
| `compare-fold-read` (b') | C1, C2b, C3 |
| `compare-fold-wait` (c) | C2, C3 |
| `compare-perfmon-one` (b), ArrMode always, Rows stable, NX 1 | C1, C2b, C3 |
| `compare-perfmon-wait` (c) | C2, C3 |
| `compare-perfmon-lockwait` (e), ArrMode always, Rows stable, NX 1 | C1, C2, C3 |
| `compare-fold-end-rest` (f), Fold own, Borrow array, NW 0 | C1r, C2, C4 |
| `compare-pull` (g), Borrow array, NW 2 | C1, C2, C4 |
| `compare-pull-snap` (h1), Borrow array, NW 2 | C1, C2, C4 |
| `compare-develop-watch` (a), Borrow array, NW 2 | C1, C2 |
| `IoRead.cfg` (develop) | C1, C2 (`witness-two-mechanisms`: not C3) |

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-wait` | a lookup waits for another thread's read of its page |
| `witness-worker-miss` | the worker's lookup misses |
| `witness-diverged` | the sum of the thread entry counters differs from `Num_data_page_ioreads` (the two count different events) |
| `witness-two-mechanisms` | develop raises both mechanisms for one read (C3 does not hold on develop) |

## Dead expressions

Explained inline in `IoRead.tla` with `\* dead-ok:`.

## Bounds

Main K = 2 lookups per thread, NP = 1 page, NE = 1 replacement, NX = 0 (develop) or 1 (perfmon options),
NW = 0 (develop main) or up to 2 (watch cfgs), one H read; scale K = 3, NP = 2, NE = 2. Apalache checks IndInv
inductive for every K ≥ 1 and NE ≥ 0 at NP = 2, NX = 0, NW = 0 (CInit).

## Result


- 2026-12-17, round 1: `tools/tla/tla-check --final docs/tla/CBRD-29037` → `RESULT: OK`, run dir
  `.git_ignored_dir/scratch/tla/CBRD-29037-20261217-190658-3997825`.
- `IoRead` (develop) 1,482 distinct states, depth 21; `scale-3` 110,208, depth 34.
- Comparison: `compare-fold-read` 1,220 (C1, Q-C3 hold), `compare-fold-wait` 1,382 (C2, Q-C3 hold),
  `compare-perfmon-always` 1,308 (C1, Q-C3 hold).
- Mutants: `mutant-no-wait-count`, `mutant-fold-read`, `mutant-perfmon-always`,
  `mutant-perfmon-always-arr` violate `SignalIffMiss`; `mutant-wait-counts-stat`, `mutant-fold-wait`
  violate `StatCountsReads`. `mutant-fold-read`'s trace: L becomes the page's holder and reads it
  (`tcnt[L]` 1); W's lookup finds the page loading and sleeps; L's read ends; W wakes, retries, hits;
  W's counter did not move, so its lookup does not signal though it missed.
  `mutant-perfmon-always`'s trace (depth 7): W has no array (statement not traced or watched), reads
  the page; `perfmon_get_from_statistic` returns 0 before and after; no signal.
- Witnesses: `witness-wait`, `witness-worker-miss`, `witness-diverged` (develop: `tcnt` sum 2,
  `Num_data_page_ioreads` 1 after one read and one wait), `witness-two-mechanisms`.
- Apalache: `apalache-indinv` passes (IndInv inductive, develop, every K ≥ 1 and NE ≥ 0, NP = 2).
- TLAPS 요청 없음. Trace validation: trace-exempt (above).
- 2026-12-17, after D1 (MAP.md only; spec unchanged): `tools/tla/tla-check --final docs/tla/CBRD-29037` →
  `RESULT: OK`, run dir `.git_ignored_dir/scratch/tla/CBRD-29037-20261217-191248-4017725`, same states and sha256.
- Runtime (CS, develop release `7722adcd0c` = 11.5.0.3505-7722adc, a copy of `~/release/CUBRID-develop-7722adcd0c`,
  libcubrid sha256 `9819fd11a7f15683…`; `data_buffer_size=512M`, `parallelism=1`; table of 1,000,000 rows
  in 3,297 data pages; each run on a freshly restarted server, `statdump -i 1 -c` watching, N csql
  sessions running `select count(*) from t where pad <> 'y'` at once; the thread entry counter sum read
  by gdb over all 4,235 `cubthread::Manager` entries before and after):

  | sessions | Δ sum `pgbuf_io_read_cnt` | `Num_data_page_ioreads` | `Num_page_locks_waits` |
  |---:|---:|---:|---:|
  | 1 | 3,297 | 3,297 | 0 |
  | 2 | 4,276 | 3,297 | 979 |
  | 4 | 9,220 | 3,297 | 5,923 |

  In every run the counter sum equals disk reads + waits; with one session the two agree, as the
  ticket's SA measurement did. Scripts and output `.git_ignored_dir/scratch/cbrd29037/` (deleted at
  the end of the session).
- spec sha256 `8b4b7fbe580831d5d5e6979c5e72374f7d18cba68dda36bd8f08bfbd596db6a6  IoRead.tla`.
- 2026-12-17, D2/D3 round 1 (spec extended: `Store`, `Expand`, `ForeignRead`, `FoldEnd`, `FoldH`, `Watch`;
  designs `perfmon_*`, `fold_end`, `pull`): `tools/tla/tla-check --final docs/tla/CBRD-29037` → `RESULT: OK`,
  run dir `.git_ignored_dir/scratch/tla/CBRD-29037-20261217-201327-241588`. `IoRead` (develop) 2,821 states / 1,585 distinct, depth 23; `scale-3` 336,636 /
  138,800, depth 37; `compare-pull` 69,968 / 26,872; `compare-develop-watch` 62,526 / 22,844;
  `compare-fold-end-rest` 15,790 / 6,312. Apalache `apalache-indinv` passes (develop, every K ≥ 1 and NE ≥ 0,
  NP = 2, NX = NW = 0). Every mutant violates its claim, every witness is reached (tables above). TLAPS 요청 없음.
- Runtime, this host (Xeon Silver 4216, 64 CPUs, load average 50–70 during the runs; data_buffer_size=512M;
  release builds of develop `ac6dd56b81`: base = a copy of `~/release/CUBRID-develop-ac6dd56b81`, libcubrid sha256
  `7c3a197405aa…`; option (b) prototype `fa1a17fd7f` sha256 `b0cff901f5d6…`; no-global prototype Q `bbf116f5d3`
  sha256 `a41eb3c60cce…`, which drops only the global add of `PSTAT_PB_NUM_IOREADS` and keeps the watched/traced local add;
  scripts and logs `.git_ignored_dir/scratch/cbrd29037/`, deleted at the end of the session):
  - hit path, SA, `perf stat -e instructions:u` of csql -S, NL join with 2,000,000 heap lookups all in the buffer
    (second run of the session minus the first): base 28,202,096,478, option (b) 28,269,532,913 instructions
    (+33.7 per lookup, +0.24 %); spread between 5 runs ≤ 0.005 %.
  - cold scans, CS, `parallelism=1`, each run on a freshly started server, N sessions each scanning 8 tables of
    1,000,000 rows in rotation (72,773 data page disk reads for N = 1), server counters by `perf stat -p`
    (threads 136 before and after every run): mean of 3 runs

    | build | statdump | N | cycles:u | instructions:u | locked loads | `Num_data_page_ioreads` |
    |---|---|---:|---:|---:|---:|---:|
    | base | watching | 1 | 1.402 G | 2.925 G | 3.22 M | 72,773 |
    | base | off | 1 | 1.368 G | 2.865 G | 2.04 M | — |
    | base | watching | 8 | 15.484 G | 23.436 G | 26.94 M | 538,684 |
    | base | off | 8 | 12.734 G | 22.938 G | 17.14 M | — |
    | Q (no global add) | watching | 1 | 1.295 G | 2.923 G | 3.15 M | 0 (not added) |
    | base (7 runs, 4 interleaved with Q) | watching | 8 | 14.575 G (13.41–15.77) | 23.448 G | 27.07 M | 494,428–582,093 |
    | Q (7 runs) | watching | 8 | 14.477 G (12.95–16.07) | 23.370 G | 25.64 M | 0 (not added) |

    Watching adds 1.18 M locked instructions at N = 1 (16 per disk read) and ~9.9 M at N = 8 (18 per disk
    read); the ioread add is one of them. Q removes 70 K locked loads at N = 1 (the 72,773 global adds); its
    cycles differ from base within the spread of the runs at N = 1 (1.24–1.40 G against 1.33–1.53 G) and at
    N = 8 (−0.7 % on the means), so no gain is measurable on this host; the microbenchmark below bounds it at
    ~140 cycles × 538 K reads ≈ 75 M cycles, 0.5 % of the N = 8 run.

  - microbenchmark (`mb.c`), cycles:u per operation, an increment every ~4,350 cycles of work, median of 5:
    1 thread atomic 4,383 / own field 4,374; 8 threads 4,494 / 4,355; 16 threads 4,537 / 4,408 — a shared atomic
    costs ~130–170 cycles more per increment at 8–16 threads; with no work between increments 12 ns (1 thread),
    379 ns (8), 789 ns (16).
- spec sha256 `25711f7be556b70deadd138f1ec4b92ae2babfec6db7a660c4da740f7b9bbf62  IoRead.tla` (run `CBRD-29037-20261217-201327-241588`).
- 2026-12-17, after the owner's second and third questions (watch check cost, (h), cache misses, cpp-perf-rules):
  `pull_snap` added; `tools/tla/tla-check --final docs/tla/CBRD-29037` → `RESULT: OK`, run dir
  `.git_ignored_dir/scratch/tla/CBRD-29037-20261217-213341-739747` (31 cfgs PASS; `compare-pull-snap` 76,250 /
  30,474 states, depth 23).
  - `perf c2c record -u -p <cub_server>` during base N = 8 cold scans with statdump watching (78 K samples, 787
    load HITM): `pstat_Global`'s line 245 loads, 0 stores, 0 HITM (rank 13,253); the `global_stats` line holding
    `NUM_FETCHES` (+0x08) and `NUM_IOREADS` (+0x18) rank 5 with 13 HITM, 9 of them at the ioread offset; the top
    line is another `global_stats` line (hash anchor statistics, 34 HITM); `pgbuf_Pool` second (28).
  - microbenchmark `mb2.c`, cycles:u per iteration of ~4,300 cycles of work, 5 runs: increment only 4,302–4,324;
    re-read `n_watchers` and test, then increment 4,297–4,347 (8 and 16 threads, also with `n_watchers` moved every
    100 µs). Summing one field of 4,235 entries 1,528 B apart: 14–18 K ref-cycles warm, 90–95 K cold.
  - system parameters: the only `prm_get_*` on the fix and unfix path (`pgbuf_get_check_page_validation_level`,
    `page_buffer.c:2322`, `:3106`) is compiled out in release (`#if !defined(NDEBUG)`, `:12203`).
  - thread entries: allocated once (`thread_manager.cpp:94`, freed only at shutdown `:77`); `claim_entry` /
    `retire_entry` hand them out and back without re-constructing, so a retired thread's field stays in the sum;
    the main entry (`:333`) is summed apart as `pgbuf_monitor_sum_fix_req` does; a `UINT64` raised a million times a
    second wraps after ~585,000 years.
- spec sha256 `c8867c4d1d267d189da21dd36454ad4c3807a607aa023df1521f8bcbffffd70a  IoRead.tla` (run `CBRD-29037-20261217-213341-739747`).

---

# Module `FixCount.tla` — the page buffer's own fix count and perfmon's fetches (round 2, owner's question)

The owner (2026-12-17): "pgbuf fix/unfix는 통계에도 수집하고 자체 모니터링 거기에도 수집하는데, 하나만 남길수있으면
하나만 남기는게 낫지않아?". The model: two threads fix pages (each fix counted as a request at `pgbuf_fix_release`'s
entry, then failing or succeeding), the page flush daemon walks the entries for one period, statdump watches
throughout. `Design`: `two` (develop, with or without Q2's shards), `one_reset` (statdump's fetches read from the page
buffer's count as it is), `one_mono` (one per-thread count of successful fixes, never zeroed; the daemon keeps its last
sum).

## FixCount: facts the design reads (develop `54147d8ecf`)

| Page buffer's own count | perfmon statistic | Counted event | When | Reader | Reset |
|---|---|---|---|---|---|
| `THREAD_ENTRY::pgbuf_fix_req_cnt` (`int`, `page_buffer.c:2319`) | `Num_data_page_fetches` (`:2652`) and `Num_data_page_fix_ext` (`perfmon_pbx_fix`, `:2684`) | each `pgbuf_fix` call, before `try_again` (`:2362`): failed conditional latches, `OLD_PAGE_IF_IN_BUFFER` misses and errors included / each successful fix | always / while watched or traced | the flush daemon's LRU miss rate `lru_victim_req_cnt / fix_req_cnt` (`pgbuf_flush_victim_candidates`, `:4515-4520`), `pgbuf_is_hit_ratio_low` (`:18088`) / statdump, SHOW TRACE `fetch`, `Num_data_page_hit_ratio` (`perf_monitor.c:1926`) | the daemon zeroes every entry each pass (`pgbuf_monitor_sum_fix_req (true)`, `:2202`) / never |
| `THREAD_ENTRY::pgbuf_pg_unfix_cnt` (`int`, `:7518`) | `Num_unfix_lru_*` (`:7546-7626`, some only with the victimization activation flag `:7611`) and `Num_data_page_unfix_ext` (`perfmon_pbx_unfix`, `:3194`) | an unfix that leaves the page at fix count 0, not moved to the bottom and with no blocked waiter / the same unfixes by zone and action; every unfix | always / while watched | `pgbuf_adjust_quotas` activity threshold (`:15563`, `:15568`) / statdump | zeroed by `pgbuf_adjust_quotas` / never |
| `pgbuf_Pool.monitor.lru_victim_req_cnt` (global atomic, `:10044`) | victimization statistics (`PSTAT_PB_*VICTIM*`, with the activation flag) | victim requests | always / while watched and activated | the flush daemon (`ATOMIC_TAS_32` to 0, `:4515`) / statdump | zeroed / never |

## FixCount: claims

| # | Claim | Source |
|---|---|---|
| C1f | `Num_data_page_fetches` rises by the successful fixes made while someone watches. | the statistic's meaning (statdump, hit ratio); develop counts it at `page_buffer.c:2652` |
| P1 | (observation, not a claim of this ticket) no page buffer count is dropped or undone by the daemon's zeroing. | develop's flush policy treats the count as an approximate rate |

## FixCount: refinement map

| Model | Code | One step because |
|---|---|---|
| `Req(t)` | `pgbuf_fix_release`: the load of `thread_p->pgbuf_fix_req_cnt++` (`:2319`) | a plain read-modify-write: load and store are two steps the daemon's store can split |
| `ReqStore(t)` | ... its store | |
| `Fail(t)` | a fix that returns NULL: conditional latch refused, `OLD_PAGE_IF_IN_BUFFER` not found (`:2425`), an error | |
| `Succeed(t)` | the fix returns the page: `perfmon_inc_stat_for_trace (PSTAT_PB_NUM_FETCHES)` (`:2652`; one atomic add, or Q2's shard add); `one_mono`: the load of its count | |
| `OkStore(t)` | `one_mono`: the store | |
| `DStart`, `DRead`, `DZero` | `pgbuf_monitor_sum_fix_req (true)` (`:2182-2215`): `total += all_entries[i].pgbuf_fix_req_cnt;` then `all_entries[i].pgbuf_fix_req_cnt = 0;` per entry | two plain accesses to another thread's field |
| `ic`, `sh`, `GView` | `pgbuf_fix_req_cnt`; perfmon's fetch count; statdump's `Num_data_page_fetches` (`one_*`: the sum of `ic`) | |
| `ld`, `dcur`, `dval`, `wsucc`, `lost` | the owner's loaded value, the daemon's entry and read value; ghosts | |

## FixCount: fault model

| Fault | Modeled as |
|---|---|
| error return, conditional latch failure, `OLD_PAGE_IF_IN_BUFFER` miss | `Fail(t)`: counted as a request, not as a fetch |
| interrupt, lock timeout, OOM, crash, vacuum, DML, HA, nested statement | not applicable: counters only, memory only |
| statdump starting or stopping | not modeled here: statdump watches throughout; the watch window is `IoRead`'s (`pull`, `pull_snap`) |
| `pgbuf_adjust_quotas` zeroing `pgbuf_pg_unfix_cnt` | the same shape as the fix count's zeroing; not modeled apart |

## FixCount: properties, mutants, witnesses, comparisons

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `StatCountsFetches` | invariant | statdump's fetches = successful fixes (no store pending) | C1f |
| `NoLostCount` | invariant | no count changed between a load and its store | P1 |
| `IndInv` | inductive invariant | `TypeOK`, `Design = "two"`, no `okst`, perfmon sum = successes, `StatCountsFetches` | C1f |

| cfg | Expected | Shows |
|---|---|---|
| `FixCount.cfg`, `FixCount.scale-3.cfg` | pass | develop / Q2 keeps C1f (K 2: 24,959 states; K 3: 161,221) |
| `FixCount.mutant-one-reset` | violation `StatCountsFetches` | reading statdump's fetches from the page buffer's count breaks C1f: it counts failed fixes, and the daemon zeroes it |
| `FixCount.witness-reset-race` | violation `NotLost` | develop's race: daemon starts its pass; A's request loads 0; the daemon reads A's 0; A stores 1; the daemon zeroes A — A's request is in neither period |
| `FixCount.compare-one-mono` | pass (C1f, P1) | one never-zeroed count of successful fixes serves statdump and the daemon (the daemon takes differences); the watch window then needs `IoRead`'s `pull_snap` sums |
| `FixCount.apalache-indinv` | pass | IndInv inductive for every K ≥ 1 |

Dead expressions: inline `\* dead-ok:` in `FixCount.tla`. Bounds: K = 2 fixes per thread, two threads, one daemon pass;
scale K = 3.

## Round 2 measurements (Q2: perfmon's global counters in thread shards; owner: "성능이 빨라진다면")

Builds (release, develop `54147d8ecf`): G = branch `CBRD-29037` `1a9e5aaa91` (D4), libcubrid sha256
`220a54d801828fdd…`; S = G + prototype `23b60bb981` (`perfmon_add_at_offset` and both timer updaters write row
`thread_p->index & 63` of 64 rows of `n_stat_values`, `xperfmon_server_copy_global_stats` folds the rows),
`371ef00ee9705d16…`. Both read 72,773 ioreads and 73,159 fetches on the N = 1 cold scan, as base does; G's SHOW TRACE
and SHOW EXEC STATISTICS values equal base's (9,094 / 9,096 ioreads). Conf `parallelism=1`, `data_buffer_size=512M`,
statdump `-i 1 -c` watching, CPUs 48–63 (`taskset`), order G S S G G S per workload, a fresh server per run, load
average 54–62 during the runs.

| workload (N = 8) | wall median (range) G → S | cycles:u median (range) G → S | instructions:u G → S |
|---|---|---|---|
| cold scans (8 tables × 1 M rows in rotation) | 1.273 s (1.250–1.281) → 1.273 s (1.263–1.291) | 15.81 G (15.77–16.02) → 15.41 G (15.34–15.43) | 23.49 G → 23.52 G |
| warm scans (`s1` × 16 per session) | 1.423 s (1.418–1.440) → 1.344 s (1.342–1.415) | 27.92 G (27.78–28.22) → 26.96 G (26.75–27.07) | 44.56 G → 44.62 G |
| OLTP (PK point selects, 8 × 4,000) | 2.108 s (2.107–2.273) → 2.209 s (2.147–2.255) | 10.19 G (10.08–10.83) → 10.65 G (10.27–10.74) | 3.794 G → 3.813 G |

Locked loads are the same in G and S (S still adds atomically, to an uncontended row). The page flush daemon's
zeroing pass runs on its period (`page_bg_flush_interval_msecs` 1,000 by default, `system_parameter.c:1913`), so its
4,235 cross-thread stores per pass cost nothing measurable.

## Round 3 measurements (why the shards looked slower; owner: "왜 느려져? 이상하지않아?")

One prototype binary with the shard choice read at server start (`proto/cbrd-29037-shard`, never pushed:
`2346348b04` modes 0–2, libcubrid `89364c466c0132cd`; `0d52ae3682` adds mode 3, `665c818931dcf700`), so the
variants differ in semantics only: S0 every thread adds atomically to one row (develop's semantics), S1 row =
thread index & 63, S2 row = `sched_getcpu ()` & 63 (as `memory_monitor_sr.hpp:209`), S3 = S1 with plain adds
(measurement only), Soff = no statdump watching. G = `7fd03fc550` (`3fff5f96f7977b33`). Same conf
(`parallelism=1`, 512M), CPUs 48–63, N = 8, variant order rotated each round, a fresh server per run, no perf in
timing runs (MEAS-14); paired per-round ratios with a bootstrap 95 % interval.

Where the updates go (gdb on the shard rows after an OLTP run): mode 1 and 3, eight sessions on eight rows (seven
rows exactly 44,092 fetches, one session moved worker once); request dispatch keeps a connection on its core
group (`server_support.c:2282`) and reuses the most recent worker (`thread_worker_pool_impl.hpp:1455`). Mode 2,
all 16 CPU rows. Totals equal statdump's in every mode (352,736 fetches).

| series | pair | paired median | 95 % interval | slower in |
|---|---|---|---|---|
| OLTP, 8 rounds, load 37–51 | S0/G | +2.0 % | −0.3 … +11.3 % | 6/8 |
| | S1/S0 | +0.5 % | −2.0 … +3.6 % | 5/8 |
| | S2/S0 | +1.0 % | −1.9 … +1.8 % | 5/8 |
| warm, 6 rounds, load 38–51 | S0/G | +2.4 % | −0.4 … +3.1 % | 4/6 |
| | S1/S0 | +3.2 % | −4.9 … +5.1 % | 4/6 |
| | S2/S0 | −0.3 % | −2.9 … +3.9 % | 3/6 |
| OLTP, 8 rounds, load 19–37 | S1/S0 | −0.2 % | −7.6 … +5.1 % | 4/8 |
| | S3/S0 | +1.9 % | −13.8 … +5.8 % | 5/8 |
| | Soff/S0 | −3.1 % | −14.4 … +4.6 % | 3/8 |

Counters (perf stat, 3 runs, medians): OLTP S0 → S1 instructions +0.3 %, locked loads equal (20.1 M), dTLB misses
+19 % at load 37–51 (+8 % at 19–37), S2 instructions +3.7 % over S0 (`sched_getcpu` per update). S3 removes the
perfmon add atomics (OLTP 20.11 → 17.56 M locked loads, stats off 16.58 M; warm 13.05 → 8.37 M, stats off 8.67 M)
with cycles unchanged (OLTP 7.62 → 7.69 G, warm 20.87 → 20.26 G, ranges overlapping). G stats on → off at load
37–51: OLTP instructions −5.4 %, cycles −9.8 % (ranges apart), locked loads −3.54 M (110 per query); warm cycles
−8.9 % (ranges overlapping).

G → S0 is the binary, not the statistics: `perf record` (cycles, warm) puts S0's +3.7 % samples on
`heap_page_collect_visible` (+420), `spage_next_record` (+330) and `spage_get_record_data` (+308), which hold no
perfmon code, keep their size and moved with their `% 32` phase flipped 0 ↔ 16 (Appendix E gate: 34,630 of 34,749
symbols shifted from `perfmon_initialize.cold.35` +26 B); the fold has 0 samples at one sample per 1,000,003
cycles and the out-of-line `perfmon_global_slot` copies about 0.1 %. MEAS-08 / CC-08: the round-2 "warm −5.6 %,
OLTP +4.8 %" were three-run medians of two binaries with different layouts, and neither reproduced.

Reading (rule IDs): the shards remove line sharing (GLOB-09, COH-04) but at N = 8 on 16 CPUs that sharing costs
nothing measurable — round 2's `perf c2c` had 47 of 787 HITM samples on the `global_stats` lines; S1 keeps every
atomic (PAR-01 unmet) and spreads each worker over its own 91 KB row (more dTLB pages per core, COH-12's partition
paid in TLB); S2 adds a vDSO call per update; removing the atomics too (S3) gains nothing measurable either. What
statistics-on costs is the statistics work itself (instructions), not where the global counters live.

## Implementation gate (2026-12-18, `c864638219` on develop `6951d57c28`)

- Builds: fix optdebug `d9197e5021ca8f02`, release `3d8d5b544815ff62`; parent `6951d57c28` optdebug `bc987311756d2a83`, release `9c25d8373989ad23`.
- Smoke (optdebug, 4 concurrent cold scans + NL join + trace + exec statistics, statdump watching): SHOW TRACE scan fetch/ioread 9,094/9,094 on both; statdump `Num_data_page_ioreads` parent 50,857, fix 50,854 / 50,859 / 50,859 (background reads move it by a few).
- Memory check (optdebug copy, `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` in the server's environment): passed, 0 asserts.
- Daemon/vacuum probe for the readers' suspected `tran_index` assert (16M buffer, 80,000 rows that do not compress, cold restart, DELETE + UPDATE + 4 scans, statdump watching): parent 17,902 reads / 1,116 vacuum log pages, fix 18,509 / 1,178, 0 asserts on both.
- CTP (fix optdebug, testcases develop): shell 5/5, sql 891/891 (the dirs that read ioread).
- Timing (release, N = 8, parent and fix alternated, 6 rounds, load 19–29): paired median cold +1.1 % [−5.4, +2.3], warm +1.0 % [−6.8, +18.0], OLTP −1.3 % [−6.9, +4.8]. N = 1 cold: locked loads 3.213 M → 3.125 M (72,773 disk reads), instructions 2.927 G → 2.924 G. Layout gate: `xperfmon_server_copy_global_stats` +120 B shifts 31,163 of 34,769 symbols by 112 B, so a smaller difference is not attributable (MEAS-08).
- TLA+ record for landing: `tools/tla/tla-check --final docs/tla/CBRD-29037` → `RESULT: OK` (37 PASS, IoRead and FixCount, Apalache IndInv of both), run dir `.git_ignored_dir/scratch/tla/CBRD-29037-20261218-035751-1888655`.
