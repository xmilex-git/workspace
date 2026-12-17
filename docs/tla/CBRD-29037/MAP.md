# CBRD-29037 — one counter for data page disk reads (grill-with-tla, 2026-12-17)

Model `IoRead.tla`: the page buffer's miss path (`pgbuf_claim_bcb_for_fix`) and the two readers of a
data page disk read count — statdump's `Num_data_page_ioreads` (`PSTAT_PB_NUM_IOREADS`) and the batched
nested-loop join's miss signal (`scan_next_index_lookup_heap`, CBRD-28887). Two threads of one
transaction (the leader `L`, a parallel worker `W`) look up heap pages; a statdump of another
transaction watches the whole time. `Design` is the counting design under decision. Engine sha:
develop `0e338fecd8` (the counting code is as merged by CBRD-28887, `69ce4d29d3`).

trace-exempt: no engine change (D1); the develop counting the model reads is two adjacent statements
in one function (`page_buffer.c:9324`, `:9328`) and the wait branch (`:9257`), and the CS run below
measured the model's one runtime consequence (thread entry counter sum = disk reads + waits).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | While statdump watches, `Num_data_page_ioreads` rises by the number of data page physical reads, each read once. | CBRD-29037 Specification Changes ("statdump 의 Num_data_page_ioreads ... 지금과 같습니다"); develop counts it only on the holder path (`page_buffer.c:9328`), not when `pgbuf_lock_page` returns `PGBUF_LOCK_WAITER` (`:9252`) |
| C2 | A heap lookup in `scan_next_index_lookup_heap` signals a miss (`nl_miss_notify`) exactly when its page fix did not find the page in the buffer: the thread read it, or waited for another thread's read of it. Another thread's reads never make it signal. | CBRD-28887 PR #9217 ("영구 볼륨 페이지의 버퍼 miss(디스크 읽기 또는 다른 스레드의 읽기 대기)"); `thread_entry.hpp:257` comment; CBRD-29037 AC2 |

## Dropped claim

| # | Claim | Source | State |
|---|---|---|---|
| Q-C3 | A data page physical read raises one counting mechanism: the thread entry counter or perfmon, not both. | CBRD-29037 AC1 ("데이터 페이지 디스크 읽기 한 번에 계수 하나만 오름") | dropped by D1 (owner, 2026-12-17): no design in the model keeps C1, C2 and Q-C3 together |

## Decisions (grill-with-tla, 2026-12-17)

| # | Decision | Settled in the spec | Struck options |
|---|---|---|---|
| D1 | The two counters stay: `pgbuf_io_read_cnt` counts buffer misses (a read or a wait for another thread's read), `Num_data_page_ioreads` counts data page disk reads; they answer different questions and no engine change is made (no PR, no TC). CBRD-29037 AC1 (Q-C3) is dropped. | `IoRead.cfg` (develop) passes C1 and C2; `witness-diverged` | `fold_read` (`mutant-fold-read`: C2), `fold_wait` (`mutant-fold-wait`: C1), direction (1) `perfmon_always` (`mutant-perfmon-always`, `mutant-perfmon-always-arr`: C2) |

## Refinement map (model -> code)

| Model | Code (develop `0e338fecd8`) | One step because |
|---|---|---|
| `buf[p]` | the BCB of the page in the hash chain (`"in"`), the page's entry in the buffer lock chain `hash_anchor->lock_next` while its holder reads it (`"loading"`), neither (`"out"`) | `hash_anchor->hash_mutex` guards both chains |
| `Start(t)` | `scan_next_index_lookup_heap` (`scan_manager.c:8970`) reads `io_before = thread_p->pgbuf_io_read_cnt` | the thread's own field, single writer |
| `Fix(t)` hit | `pgbuf_fix` finds the BCB in the hash chain | under `hash_mutex` |
| `Fix(t)` read | `pgbuf_claim_bcb_for_fix`: `pgbuf_lock_page` returns `PGBUF_LOCK_HOLDER` (`page_buffer.c:8905`), `pgbuf_allocate_bcb`, `pgbuf_io_read_cnt++` (`:9324`), `perfmon_inc_stat_for_trace (PSTAT_PB_NUM_IOREADS)` (`:9328`, `perfmon_add_at_offset`: `global_stats` by `ATOMIC_INC_64`, `tran_stats[tran]` when watched or on trace, `m_px_stats` for a worker that has one, global only for one that has none, `perf_monitor.h:1061-1087`), then `dwb_read_page` | the holder entry in the lock chain makes this thread the page's only reader; the two counters are this thread's own (single writer) or atomic |
| `Fix(t)` wait | `pgbuf_lock_page` finds the page in the lock chain and `pgbuf_sleep`s (`:8847`) | `hash_mutex` released by the sleep |
| `ReadDone(t)` | the holder's `pgbuf_unlock_page` after the read: the BCB enters the hash chain, waiters are woken | under `hash_mutex` |
| `Wake(t)` | `pgbuf_lock_page` returns `PGBUF_LOCK_WAITER` (woken or interrupted); `pgbuf_claim_bcb_for_fix` does `pgbuf_io_read_cnt++` when `fetch_mode != NEW_PAGE` on a permanent volume (`:9257`), sets `*try_again`, the caller looks the page up again | the thread's own field |
| `End(t)` | `scan_manager.c:8985`: `pgbuf_io_read_cnt != io_before` → `nl_miss_notify` | the thread's own field |
| `Merge` | `perfmon_add_values_to_local` of the worker's array by the leader after it joined the worker (`px_scan_trace_handler.cpp:119`, `px_query_executor.cpp:301,320`, `query_hash_join.c:9440,11915`, `px_merge_join.cpp:94`), not inside a heap lookup | leader thread only |
| `Evict(p)` | page replacement of an unfixed BCB | under the BCB and hash mutexes |
| `tcnt[t]` | develop: `thread_p->pgbuf_io_read_cnt`; `fold_*`: the one counter of that design | single writer |
| `gstat`, `tstat`, `wstat` | `pstat_Global.global_stats`, `pstat_Global.tran_stats[tran]`, the worker's `m_px_stats`, at `PSTAT_PB_NUM_IOREADS` | |
| `wArr` | `perfmon_parallel_stats_needed` at the worker's start (`perf_monitor.c:3646`: on trace or `is_watching[tran]`); develop's leader writes `tran_stats` under the same condition | decided once per statement |
| `Sig(t)` | develop, `fold_*`: the thread entry counter; `perfmon_always`: `perfmon_get_from_statistic (thread_p, PSTAT_PB_NUM_IOREADS)` (`perf_monitor.h:1466`: a worker with no array returns 0 after `assert (false)`) | |
| `GView` | statdump's global value (`xperfmon_server_copy_global_stats`); `fold_*`: the sum of the thread entry counters | |
| `Design` | `develop`: as merged. `fold_read`: one thread entry counter of physical reads, perfmon's value derived from it. `fold_wait`: the same counter also counting waits. `perfmon_always`: `PSTAT_PB_NUM_IOREADS` counted whether or not anyone watches, the thread entry counter removed (CBRD-29037 direction (1)) | the option under decision |
| `before`, `ev`, `missed`, `pr`, `phys`, `sigErr`, `twoMech`, `waited`, `wmiss` | ghosts | not code |

Callers: `pgbuf_claim_bcb_for_fix` is the one place a data page is read into the buffer
(`pgbuf_fix` → hash miss); the other `PSTAT_PB_NUM_IOREADS` increment (`page_buffer.c:5355`) is inside
`#if defined(ENABLE_UNUSED_FUNCTION)`. The miss signal has the one reader `scan_next_index_lookup_heap`.
SA mode has no waits: `pgbuf_lock_page` is `SERVER_MODE` only, so the two counters agree there except
for temporary volumes (CBRD-29037's 16 = 16 measurement was SA).

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `StatCountsReads` | invariant | `GView = phys` | C1 |
| `SignalIffMiss` | invariant | no lookup ended with signal ≠ missed | C2 |
| `OneMechanism` | invariant | no physical read raised both the thread entry counter and perfmon | Q-C3 (dropped, D1) |
| `IndInv` | inductive invariant | `TypeOK`, develop constants, `LookupCount`, `Holder`, `OneHolder`, `PageSet`, `LookupIdx`, `PhysSplit`, `WStat`, `TStat`, `MergedDone`, `TwoMechReads`, `StatCountsReads`, `SignalIffMiss` | C1, C2 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `dwb_read_page` / `pgbuf_allocate_bcb` failure: both counters are already raised before the read (`:9324`, `:9328`) in develop, so a failed read counts as a read in both; not modeled: it moves both the same way and no claim separates them |
| interrupt / query cancel | an interrupted wait returns `PGBUF_LOCK_WAITER` like a woken one (`:8849-8897`): `Wake` covers both |
| lock timeout, deadlock victim | not applicable: no lock |
| conditional latch failure | not applicable: the counting is before the latch |
| OOM | not applicable: no allocation on the counting path |
| crash / `kill -9` | not applicable: counters are memory only |
| spurious wakeup | `Wake` is enabled only once the holder finished (`buf # "loading"`); a wake before that is the interrupt row |
| concurrent DML, vacuum | not applicable: the claims are about counts, not row versions |
| checkpoint, flush, page replacement | `Evict` (bounded by `NE`), so a page can miss again |
| HA log apply | not applicable |
| nested statement (SP SQL) | `perfmon_start_watch` of a nested statement `memset`s `tran_stats` on the leader thread between its heap lookups (`perf_monitor.c:3537`, `network_interface_sr.cpp:6832`); no lookup window contains it, so C2 is not affected in any design; not modeled in round 1 |
| statdump starting or stopping | not modeled in round 1: the statdump watches the whole run, so C1 reads one interval |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-no-wait-count` | develop without `pgbuf_io_read_cnt++` on the wait branch (`:9257`) | `SignalIffMiss` violated | C2 |
| `mutant-wait-counts-stat` | develop also counting `PSTAT_PB_NUM_IOREADS` on the wait branch | `StatCountsReads` violated | C1 |
| `mutant-fold-read` | option `fold_read` | `SignalIffMiss` violated: the waiter's lookup missed and its counter did not move | C2 |
| `mutant-fold-wait` | option `fold_wait` | `StatCountsReads` violated: a wait counts as a read | C1 |
| `mutant-perfmon-always` | option `perfmon_always` | `SignalIffMiss` violated: a worker with no array reads 0 before and after its miss | C2 |
| `mutant-perfmon-always-arr` | option `perfmon_always`, every worker with an array | `SignalIffMiss` violated: the wait case | C2 |

## Comparison cfgs (options, claims each keeps)

| cfg | Keeps |
|---|---|
| `compare-fold-read` | C1, Q-C3 |
| `compare-fold-wait` | C2, Q-C3 |
| `compare-perfmon-always` | C1, Q-C3 |
| `IoRead.cfg` (develop) | C1, C2 (`witness-two-mechanisms`: not Q-C3) |

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-wait` | a lookup waits for another thread's read of its page |
| `witness-worker-miss` | the worker's lookup misses |
| `witness-diverged` | the sum of the thread entry counters differs from `Num_data_page_ioreads` (the two count different events) |
| `witness-two-mechanisms` | develop raises both mechanisms for one read (CBRD-29037 AC1 does not hold on develop) |

## Dead expressions

Explained inline in `IoRead.tla` with `\* dead-ok:`.

## Bounds

Main K = 2 lookups per thread, NP = 1 page, NE = 1 replacement; scale K = 3, NP = 2, NE = 2. Apalache
checks IndInv inductive for every K ≥ 1 and NE ≥ 0 at NP = 2 (CInit).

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
