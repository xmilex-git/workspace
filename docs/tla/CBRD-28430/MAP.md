# CBRD-28430 — `SHOW TRACE` readahead accounting for parallel index scan (`PxIndexReadAheadTrace`)

Engine read at `origin/develop` `bcb0759333` (`src/query/parallel/px_scan` unchanged since `e638a2f224`; contains `435b0b7005`, CBRD-28031 `6a1bb273ff`, CBRD-28032 `59e357e086`).
Related: CBRD-28031 (`docs/tla/CBRD-28031/`), CBRD-28032 (PR #8627 review comment `r4712801583`).

trace-exempt: design-phase grilling spec for CBRD-28430 settled before coding and verified against runtime CS optdebug + CTP smoke (current engine defect reproduced in JIRA on `435b0b7` and modeled by `mutant-code`)

## Design tree (grilling ledger)

| # | Decision | Status | Where in the model |
|---|---|---|---|
| D0 | Scope: position-by-position heap lookup parallel index scan (`leaf_slot_walker::read_ahead` -> `scan_index_read_ahead`). Bitmap heap scan's `pgbuf_read_ahead` and parallel `lookup time: 0` stay out of scope. | settled (R1 Q3) | `scanKind = "bitmap"` leaves `wStat`/`outerStat` unchanged; C2 |
| D1 | `(parallel workers: N, ...)` (text) and `"parallel index"` (JSON) omit per-worker `readahead` and report only the outer `SCAN` / `PARTITION` totals (`WorkerLine = "omit"`, matching `fetch`/`ioread`). | settled (R1 Q1) | `PxIndexReadAheadTrace.cfg` (`WorkerLine = "omit"`); `opt-worker-range.cfg` kept as rejected alternative |
| D2 | `PARTITION (index: ...)` lines accumulate `m_stats_last` across `scan_reset_scan_block` passes and add (`+=`) + clear `m_stats_last` in `set_last_partition_stats` for all fields (`PartMode = "accum"`). | settled (R1 Q2-B) | `PxIndexReadAheadTrace.cfg` (`PartMode = "accum"`); `mutant-part-none` and `mutant-part-last-reset` killed; `opt-part-last-single.cfg` kept as rejected single-pass alternative |
| D3 | Claims C1–C5 locked without weakening. | settled (R1 Q3) | `Properties` below |

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | When `SHOW TRACE` is enabled, the outer `SCAN (index: ...)` `readahead` count (text and JSON) equals the exact sum of heap pages named to the OS (`pgbuf_read_ahead` return value = `Num_data_page_read_ahead` share of lookup workers + serial fallback partitions) across all workers, passes and partitions, including late-joiner overflow drain and early stops (`LIMIT` / `INST_NUM_SATISFIED`). | safety | CBRD-28430 Expected Result ("병렬 실행의 trace에도 인덱스 스캔 줄에 readahead 항목이 나오고, 그 값은 워커들이 알린 페이지 수의 합입니다. JSON 형식의 trace도 같습니다."); `GLOSSARY.md` "trace 진실값", "병렬 trace 표기" |
| C2 | When `read_ahead_pages == 0`, both text and JSON trace omit the `readahead` field; covering index scans and bitmap heap scans always leave `read_ahead_pages == 0` and omit `readahead` (same as serial). | safety | `scan_manager.c:11182, 11430`; CBRD-28430 Additional Information (bitmap heap scan out of scope) |
| C3 | `trace_handler::merge_stats` runs only after all workers of the pass have retired (`wait_for_workers` / `release_workers`), and merges each pass's worker counts into leader `scan_stats.read_ahead_pages` at most once (across `end` + `close`, `apply_pre_execution_info`-skipped `end`, and `reset` passes). | safety | `px_scan.cpp:1108-1109, 1227-1228, 2028, 2129-2132`; `px_scan_trace_handler.cpp:102-110, 209-216` |
| C4 | For a partitioned table, each completed `PARTITION (index: ...)` line's `readahead` count (text and JSON) equals that partition's lookup read-ahead ground truth (whether parallel, serial fallback, or mixed), and their sum equals the outer `SCAN` line's `readahead`. | safety | `scan_manager.c:5754`; `query_executor.c:14959-14965`; `query_dump.c:3506-3511, 4243-4253` (settled under D2: `PartMode = "accum"`) |
| C5 | The `(parallel workers: N, ...)` line (text) and `"parallel index"` object (JSON) match `WorkerLine`: omitted when `WorkerLine = "omit"`, or a valid `0 <= min <= max <= sum` range when `WorkerLine = "range"` and `sum > 0`. | safety | `px_scan_trace_handler.cpp:448-486, 595-662`; `GLOSSARY.md` "병렬 trace 표기" (settled under D1: `WorkerLine = "omit"`) |

## Refinement map (model -> code)

| Model | Code (`origin/develop` `e638a2f224`) | One step because |
|---|---|---|
| `LeaderOpen` | `query_executor.c:qexec_open_scan` / `qexec_init_next_partition` -> `px_scan.cpp:scan_open_parallel_index_scan` -> `scan_try_promote_parallel_index_scan` -> `manager::start_tasks` | single owner (leader) before workers are published |
| `SerialStep` | `scan_manager.c:scan_next_scan_local` (`L5754`) + `scan_next_index_scan` (`L7178`) + `scan_index_read_ahead` (`L5559`) | single owner (leader, serial partition `S_INDX_SCAN`) |
| `WorkerInitOk` | `px_scan_task.cpp:task::initialize` (`L89-578`, sets `m_handlers_initialized = true` at `L572`) | worker-private clone and `m_scan_id` |
| `WorkerInitFail` | `px_scan_task.cpp:task::execute` (`L61-68`) -> `finalize` (`L601`: `m_handlers_initialized == false`, skips `add_trace`) -> `retire` | worker-private; never calls `read_ahead` |
| `WorkerReadAhead` | `px_scan_index_leaf_slot_walker.cpp:leaf_slot_walker::read_ahead` (`L889-917`, fix adds `m_scan_id->scan_stats.read_ahead_pages += scan_index_read_ahead (...)`); also reached from `overflow_drain_fsm::drain_next_oid` and `task::drain_late_joiner_chains` (`px_scan_task.cpp:1671`); `bitmap_heap_step` (`px_scan_task.cpp:1498`) calls `(void) pgbuf_read_ahead` | worker-private `m_scan_id->scan_stats`; `pgbuf_read_ahead` returns exact hinted page count |
| `WorkerFinalize` | `px_scan_task.cpp:task::finalize` (`L601-617`) -> `px_scan_trace_handler.cpp:trace_handler::add_trace` (`L48-79`) | `m_stats.push_back(cs)` guarded by `m_stats_mutex` |
| `WorkerRetire` | `px_scan_task.cpp:task::retire` (`L75-81`) -> `worker_manager::pop_task` | atomic/mutex worker completion barrier |
| `LeaderEnd` | `px_scan.cpp:scan_end_parallel_index_scan` -> `manager::end` (`L2120-2135`: `release_workers` then `merge_stats`) | `release_workers` drains all workers before `m_stats_mutex` in `merge_stats` |
| `LeaderCloseAfterEnd` | `px_scan.cpp:scan_close_parallel_index_scan` (`L1213-1294`: `wait_for_workers`, idempotent `merge_stats`, `trace_storage->add_stats`, `manager::close`) | leader-only after workers retired; `m_merged` under `m_stats_mutex` prevents double merge |
| `LeaderCloseDirect` | `px_scan.cpp:scan_close_parallel_index_scan` when `apply_pre_execution_info` marked `status = S_ENDED` and `scan_end_scan` skipped `manager::end` | `wait_for_workers` drains workers before `merge_stats` and `add_stats` |
| `LeaderReset` | `px_scan.cpp:scan_reset_scan_block_parallel_index_scan` (`L1091-1171`: `wait_for_workers`, `merge_stats`, `trace_storage->add_stats`, `manager::reset` -> `trace_handler::clear` + `open`) | workers drained before merge/add_stats/clear; leader-only reset before new pass |
| `LeaderNextPart` | `query_executor.c:qexec_init_next_partition` (`L14948-15004`: `set_last_partition_stats` for `S_PARALLEL_INDEX_SCAN` only, then advance `spec->curent`) | leader-only after current partition's scan is closed |
| `LeaderDump` | `scan_manager.c:scan_print_stats_text` (`L11430`), `scan_print_stats_json` (`L11182`); `query_dump.c:3506-3511, 4243-4253`; `px_scan_trace_handler.cpp:dump_stats_text/json` (`L372-684`) | leader-only after execution finished |
| `groundTruth`, `partTruth`, `passTruth`, `wHinted`, `bitmapHinted`, `mergeRaced`, `mergeOverflow`, `anyInitFail`, `anyResetBothHinted`, `passHintedPrior`, `tsAdded` | ghosts | — |

Callers of entry points: `scan_index_read_ahead` is called only by `scan_manager.c:7178` (serial) and `px_scan_index_leaf_slot_walker.cpp:916` (parallel). `leaf_slot_walker::read_ahead` is called only by `leaf_slot_walker::process_oid` (`L497`, after covered and bitmap early returns). `trace_handler::merge_stats` is called only by `manager::merge_stats` from `scan_reset_scan_block_parallel_*_scan`, `manager::end`, and `scan_close_parallel_*_scan`. `set_last_partition_stats` is called only by `qexec_init_next_partition` (`query_executor.c:14956, 14964`).

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | variable types and bounds | — |
| `OuterMatchesGroundTruth` | invariant | `lpc = "done" /\ onTrace => outerPrinted = groundTruth` | C1 |
| `ZeroOmittedAndNonLookupZero` | invariant | zero omitted in text/JSON; covered/bitmap stay 0 | C2 |
| `ExactMergeOnce` | invariant | `~mergeRaced /\ ~mergeOverflow` | C3 |
| `PartitionMatchesGroundTruth` | invariant | `lpc = "done" /\ onTrace => (\A p : partPrinted[p] = partTruth[p]) /\ SumP(partPrinted) = outerPrinted` | C4 |
| `WorkerLineConsistent` | invariant | matches `WorkerLine` decision | C5 |
| `IndInv` | inductive invariant | implies C1..C5 (`PxIndexReadAheadTraceInd.apalache-indinv.cfg`) | C1..C5 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `WorkerInitFail` (before `m_handlers_initialized`); worker loop error ends loop early (`WorkerFinalize` enabled at any `wSteps >= 0`); query error aborts statement before `SHOW TRACE` |
| interrupt / query cancel | `WorkerFinalize` enabled at any `wSteps >= 0` (including `m_ahead_interrupted` after `scan_index_read_ahead` at `L916`, whose hinted pages are counted in `wStat`) |
| lock timeout, deadlock victim | not applicable: no object lock acquired inside read-ahead accounting or `trace_handler` |
| conditional latch failure | not applicable: no page latch in trace accounting |
| OOM | `malloc` failure of `trace_storage` (`px_scan.cpp:1116, 1235`) leaves `trace_storage == nullptr` (skips `parallel workers` and `set_last_partition_stats`, while `merge_stats` already updated outer `scan_stats.read_ahead_pages`); not a separate nondeterministic branch because OOM drops the entire `trace_storage` uniformly across all stats |
| crash / `kill -9` | not applicable: volatile in-memory trace statistics |
| spurious wakeup | not applicable: `wait_workers` / `release_workers` wait until worker count reaches 0 |
| concurrent DML | not applicable: page buffer residency/eviction changes only the `h \in 0..MaxHint` returned by `pgbuf_read_ahead`, already nondeterministic |
| vacuum | same as concurrent DML (reflected in `h`) |
| checkpoint, page flush, page replacement | same as concurrent DML (`pgbuf_read_ahead` returns exact `h` handed to OS) |
| HA log apply | not applicable |
| nested statement (SP SQL from the client) | not applicable: `px_scan_checker` blocks non-`PARALLEL_ENABLE` SPs; a `PARALLEL_ENABLE` SP runs inside the worker without altering `m_scan_id->scan_stats.read_ahead_pages` |
| fairness | safety-only properties; no fairness assumption needed |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-code` | current `origin/develop` (`e638a2f224`): discards `scan_index_read_ahead` return, no `child_stats`/`merge_stats`/`set_last_partition_stats` | `violation OuterMatchesGroundTruth` | C1, C4 |
| `mutant-drop-worker-ret` | `leaf_slot_walker::read_ahead` discards `scan_index_read_ahead` return value | `violation OuterMatchesGroundTruth` | C1, C4 |
| `mutant-drop-merge` | `trace_handler::merge_stats` omits `read_ahead_pages` addition | `violation OuterMatchesGroundTruth` | C1 |
| `mutant-no-merged-guard` | `trace_handler::merge_stats` omits `if (m_merged) return;` (double-counts `end` + `close`) | `violation ExactMergeOnce` | C1, C3 |
| `mutant-no-wait-before-merge` | leader calls `merge_stats` without draining workers first | `violation ExactMergeOnce` | C1, C3 |
| `mutant-no-clear-on-reset` | `manager::reset` omits `m_stats.clear()` | `violation ExactMergeOnce` | C1, C3 |
| `mutant-count-bitmap` | `bitmap_heap_step` counts `pgbuf_read_ahead` into `read_ahead_pages` | `violation ZeroOmittedAndNonLookupZero` | C2 |
| `mutant-print-zero` | trace prints `readahead: 0` when count is 0 | `violation ZeroOmittedAndNonLookupZero` | C2 |
| `mutant-part-none` | `PartMode = "none"` (omits `set_last_partition_stats` copy, Greptile-only fix) | `violation PartitionMatchesGroundTruth` | C4 |
| `mutant-part-last-reset` | `PartMode = "last"` with `MaxResets = 1` (`m_stats_last = {}` in `add_stats` loses prior pass) | `violation PartitionMatchesGroundTruth` | C4 |
| `mutant-clobber-serial-part` | `qexec_init_next_partition` calls `set_last_partition_stats` on a serial partition | `violation PartitionMatchesGroundTruth` | C4 |
| `mutant-worker-line-mismatch` | `dump_stats_text`/`json` disagrees with `WorkerLine` | `violation WorkerLineConsistent` | C5 |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-parallel-hinted` | parallel lookup partition finishes with `onTrace`, `outerPrinted > 0`, `outerShown`, `partPrinted[1] > 0` |
| `witness-mixed-partitions` | partition 1 parallel + partition 2 serial both hint > 0, `outerPrinted = partPrinted[1] + partPrinted[2]` |
| `witness-reset-multipass` | `scan_reset_scan_block` runs 2 passes on same partition, both hinting > 0 |
| `witness-bitmap-zero` | bitmap heap scan hints > 0 pages (`bitmapHinted > 0`), trace stays 0 and omitted |
| `witness-worker-init-fail` | one worker fails `initialize()` before `m_handlers_initialized`, another hints > 0 |

## Dead expressions

| Location | Expression | Explanation |
|---|---|---|
| `PxIndexReadAheadTrace.tla:403`..`PxIndexReadAheadTrace.tla:428` (lines `PxIndexReadAheadTrace.tla:403`, `PxIndexReadAheadTrace.tla:406`, `PxIndexReadAheadTrace.tla:407`, `PxIndexReadAheadTrace.tla:409`, `PxIndexReadAheadTrace.tla:410`, `PxIndexReadAheadTrace.tla:411`, `PxIndexReadAheadTrace.tla:412`, `PxIndexReadAheadTrace.tla:413`, `PxIndexReadAheadTrace.tla:414`, `PxIndexReadAheadTrace.tla:415`, `PxIndexReadAheadTrace.tla:416`, `PxIndexReadAheadTrace.tla:417`, `PxIndexReadAheadTrace.tla:418`, `PxIndexReadAheadTrace.tla:419`, `PxIndexReadAheadTrace.tla:420`, `PxIndexReadAheadTrace.tla:421`, `PxIndexReadAheadTrace.tla:422`, `PxIndexReadAheadTrace.tla:423`, `PxIndexReadAheadTrace.tla:426`, `PxIndexReadAheadTrace.tla:427`, `PxIndexReadAheadTrace.tla:428`) | `LeaderReset` body | dead only in `MaxResets = 0` cfgs (`opt-part-last-single`, `scale-3w`, `scale-3p`); fired in `PxIndexReadAheadTrace`, `scale-s2`, `opt-worker-range` |
| `PxIndexReadAheadTrace.tla:425` | `UNCHANGED <<reported, childVal>>` in `LeaderReset` | mutant-only branch (`Mutant = "no_clear_on_reset"`); fired by `mutant-no-clear-on-reset` |
| `PxIndexReadAheadTrace.tla:438`, `PxIndexReadAheadTrace.tla:439` | `clobber_serial_part` arm in `LeaderNextPart` | mutant-only branch (`Mutant = "clobber_serial_part"`); fired by `mutant-clobber-serial-part` |
| `PxIndexReadAheadTrace.tla:441` | `UNCHANGED <<partStat, tsLast>>` in `LeaderNextPart` | mutant/option-only branch (`PartMode = "none"` or `Mutant \in {"code", "no_part_stats"}`); fired by `mutant-part-none` and `mutant-code` |
| `PxIndexReadAheadTrace.tla:443`, `PxIndexReadAheadTrace.tla:444` | `PartMode = "last"` arm in `LeaderNextPart` | open Q2 option branch; fired by `opt-part-last-single` and `mutant-part-last-reset` |
| `PxIndexReadAheadTrace.tla:446`, `PxIndexReadAheadTrace.tla:447` | `PartMode = "accum"` arm in `LeaderNextPart` | open Q2 option branch; dead in `opt-part-last-single`, fired in `PxIndexReadAheadTrace` and scale cfgs |
| `PxIndexReadAheadTrace.tla:481`, `PxIndexReadAheadTrace.tla:482`, `PxIndexReadAheadTrace.tla:483` | `WorkerLine = "range"` arm in `LeaderDump` | open Q1 option branch; fired by `opt-worker-range` |

## Result

Run dir: `.git_ignored_dir/scratch/tla/CBRD-28430-20261127-121200-871058` (re-verified after MAP.md closeout).
- Main (`PxIndexReadAheadTrace.cfg`, `NW=2, NP=2, MaxSteps=1, MaxHint=1, MaxResets=1, PartMode="accum", WorkerLine="omit"`): PASS (86,045 generated / 44,120 distinct, depth 42)
- Scale cfgs: `scale-3w` (`NW=3`): PASS (263,217/94,730, depth 32); `scale-3p` (`NP=3`): PASS (75,058/39,847, depth 35); `scale-s2` (`MaxSteps=2, MaxResets=1`): PASS (798,065/385,368, depth 50)
- Rejected-alternative cfgs: `opt-part-last-single`, `opt-worker-range`: PASS
- Mutants: 12/12 killed (`mutant-code`, `mutant-drop-worker-ret`, `mutant-drop-merge`, `mutant-no-merged-guard`, `mutant-no-wait-before-merge`, `mutant-no-clear-on-reset`, `mutant-count-bitmap`, `mutant-print-zero`, `mutant-part-none`, `mutant-part-last-reset`, `mutant-clobber-serial-part`, `mutant-worker-line-mismatch`)
- Witnesses: 5/5 reached (`witness-parallel-hinted`, `witness-mixed-partitions`, `witness-reset-multipass`, `witness-bitmap-zero`, `witness-worker-init-fail`)
- Inductive invariant (`PxIndexReadAheadTraceInd.apalache-indinv.cfg`, Apalache): PASS (unbounded `MaxSteps`, `MaxResets` in `Nat`)
- TLAPS: 요청 없음
- Final: `RESULT: OK` (24/24 PASS)
