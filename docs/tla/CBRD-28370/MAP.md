# CBRD-28370 — a parallel heap scan worker stops at a failed rest-attribute read

Code: develop `7787117b31` (the defect) and worktree `CBRD-28370` (the fix: one return-value check in
`px_scan_slot_iterator.cpp`). `PxRestRead.tla` models one worker's row loop and the leader's error
handoff; `Mutant = "ignore_ret"` is the code before the fix.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | No fetch reads an attribute cache slot that was never read (no `ER_FATAL_ERROR_SEVERITY` abort in `heap_attrinfo_access`). | safety | CBRD-28370 Expected Result ("서버 FATAL/core ... 없이") |
| C2 | Every row a worker hands to its result handler carries that row's own values, never the previous row's. | safety | CBRD-28370 Expected Result ("이전 행 값 재사용 없이") |
| C3 | The finished query reports an error if and only if a read failed. | safety | CBRD-28370 Expected Result ("원래 오류 코드를 질의 오류로 돌려준다") |
| C4 | A worker hands no row over after its read failed: it returns `S_ERROR` at once, as the serial scan does. | safety | CBRD-28370 Expected Result ("즉시 `S_ERROR` 를 반환"); `scan_manager.c:6464 scan_next_heap_scan_rows` |
| C5 | The query finishes. | liveness | CBRD-28370 Expected Result (the error reaches the client) |

## Refinement map (model -> code)

Coordinates are develop `7787117b31`; the fix moves no line outside `next_qualified_slot_with_peek`.

| Model | Code | One step because |
|---|---|---|
| `cache[w]` | `HEAP_SCAN_ID::rest_attrs.attr_cache` of the worker's own scan id (`px_scan_slot_iterator.cpp:73 slot_iterator::initialize`): each slot's `state` (`HEAP_UNINIT_ATTRVALUE` after `heap_attrinfo_start`, `heap_file.c:11460`) and the `cache_dbvalp` of each rest regu variable (`fetch.c:1705`) | single owner: the worker's XASL clone and scan id |
| `cur[w]` | `slot_iterator::m_cur_oid` | single owner |
| `bad[w]` | the rows whose `heap_attrinfo_read_dbvalues` returns an error (OOS record corrupted `-1398`, out of memory, record underflow: `heap_file.c:13128-13196`) | input, chosen at Init |
| `W_wait` | `px_scan_task.cpp:51 task::execute` entered after `px_scan.cpp:1893 push_task` | the worker pool hands the task over |
| `W_next` | `px_scan_slot_iterator.cpp:117 heap_next_1page` returns a slot; the `goto W_done` branch is `S_END` of the last page or the stop flag of `px_scan_task.cpp:827 drain_slot_oids` | the worker's own page, read-latched |
| `W_filter` | `px_scan_slot_iterator.cpp:132 eval_data_filter`; `ev_res != V_TRUE` continues the loop | worker-local |
| `W_read` | `px_scan_slot_iterator.cpp:155 heap_attrinfo_read_dbvalues`; the fix returns `S_ERROR` when it is not `NO_ERROR`; a failed read leaves the slots it did not reach as they were (`heap_file.c:12899-12912`: the grouped OOS read fails before the value loop runs) | worker-local cache; OOS pages are fixed with `pgbuf_fix` while the heap page stays latched (`oos_file.cpp:2789`), so the peeked record cannot change under the read |
| `W_fetch` | `px_scan_slot_iterator.cpp:165 fetch_val_list (PEEK)` -> `fetch.c:1665` (a cached pointer is used as it is) or `fetch.c:1698 heap_attrinfo_access` -> `heap_file.c:13642` (`HEAP_UNINIT_ATTRVALUE`: `er_set (ER_FATAL_ERROR_SEVERITY)`, the server aborts); then `px_scan_task.cpp:851 row_body` writes the row | worker-local values, the worker's own result list |
| `W_err` | `px_scan_task.cpp:843-848 drain_slot_oids` on `S_ERROR`: `move_top_error_message_to_this ()` (under `m_err_messages.m_mutex`), `m_interrupt->set_code (ERROR_INTERRUPTED_FROM_WORKER_THREAD)` (atomic) | the holder push is under its mutex; the leader reads the holders only after the join, so the two writes are one step for it |
| `W_done` | `px_scan_task.cpp:75 task::retire` -> `pop_task ()` | the worker manager's counter |
| `L_spawn` | `px_scan.cpp:1879 manager::start_tasks` | — |
| `L_join` | `px_scan.cpp:2062 m_worker_manager->wait_workers ()` (error path), `px_scan.cpp:2097` (`wait_for_workers`) | waits for the counter to reach zero |
| `L_adopt` | `px_scan.cpp:2064-2069`: the first held error is swapped into the leader's error context, `S_ERROR` returned | under `m_err_messages.m_mutex`, after the join |
| `emitted`, `fatal`, `afterErr`, `failed` | ghosts: rows handed over with the row their values came from; a fetch of a never-read slot; a row handed over after a failed read; a read of the worker failed | — |

Callers: `next_qualified_slot_with_peek` has one caller, `task::drain_slot_oids` (`px_scan_task.cpp:834`),
whose three callers (`px_scan_task.cpp:1212`, `:1316`, `:1515`) ignore its return and rely on `stop` and the
interrupt code it sets. The other readers of a rest attribute cache already check the return:
`scan_manager.c:6464` (serial), `:8849` (index lookup), `:10417` (batch), `px_scan_index_leaf_slot_walker.cpp:581`.

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | variable shapes | — |
| `NoUninitFetch` | invariant | `~fatal` | C1 |
| `NoStaleRow` | invariant | every emitted row's values are its own | C2 |
| `NoLostError` | invariant | at the end, `qerr = "err"` iff some worker's read failed | C3 |
| `NoRowAfterError` | invariant | `~afterErr` | C4 |
| `QueryFinishes` | liveness, WF on every worker and the leader | the leader reaches `Done` | C5 |
| `IndInv` | inductive invariant (Apalache, `PxRestReadInd`) | `TypeOK`, `PcOK`, `StartedOK`, `LeaderStarted`, `IdleOK`, `FailedStops`, `ErrIsFailed`, `FailedHeld`, `HolderOK`, `FetchOwnRow`, `CurOK`, `DoneOK`, `JoinOK`, `QerrOK` and C1-C4 | C1-C4 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return of the rest-attribute read | `W_read` on a row of `bad[w]`, every subset of every worker's rows |
| error return of `heap_next_1page`, `eval_data_filter`, `fetch_val_list` | not modeled: each already returns `S_ERROR` before the fix (`px_scan_slot_iterator.cpp:122`, `:136`, `:168`) and takes the same `W_err` step |
| interrupt / query cancel | the `goto W_done` branch of `W_next`, enabled at every row |
| lock timeout, deadlock victim | not applicable: the mapped code requests no lock |
| conditional latch failure | not applicable: no conditional fix in the mapped code |
| OOM | a member of `bad[w]` (the read's allocation fails); the failure path the fix adds allocates nothing |
| crash / `kill -9` | not applicable: no durable write in the mapped code |
| spurious wakeup | not applicable: no condition wait in the mapped code (the join is `wait_workers`, unchanged) |
| concurrent DML, vacuum | not modeled here: the snapshot's rows under DML and vacuum are `docs/tla/parallel-scan/heap`; the page-changed retry (`PGBUF_IS_PAGE_CHANGED`) re-reads the same row and cannot fire inside the read (see `W_read`) |
| checkpoint, page flush, page replacement | not applicable: the heap page is fixed across the step |
| HA log apply | not applicable: the scan reads no replicated state besides the heap rows |
| nested statement | not applicable: the mapped code does not read the statement snapshot |

Environment assumptions: a failing read fails every time it is tried (`bad` is fixed at Init); a transient
failure (out of memory) differs only for a variant that retries, and no checked variant but
`mutant-retry-on-error` retries. `QueryFinishes` needs weak fairness on each worker and the leader
(PlusCal `fair process`): a worker thread that has a step takes it. No fairness on anything else.

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-code-uninit-fetch` | `ignore_ret`: the code before the fix goes on to the fetch after a failed read | `NoUninitFetch` violated (the first row of a worker fails) | C1 |
| `mutant-code-stale-row` | `ignore_ret` | `NoStaleRow` violated (a later row fails) | C2 |
| `mutant-code-lost-error` | `ignore_ret` | `NoLostError` violated | C3 |
| `mutant-code-row-after-error` | `ignore_ret` | `NoRowAfterError` violated | C4 |
| `mutant-no-handoff` | the worker stops but neither holds the error nor sets the interrupt | `NoLostError` violated | C3 |
| `mutant-continue-after-error` | the worker holds the error and goes on to the next row | `NoRowAfterError` violated | C4 |
| `mutant-retry-on-error` | the failed read is tried again (treated like a changed page) | `QueryFinishes` violated | C5 |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-first-row-error` | the query ended with an error and no row was handed over |
| `witness-later-row-error` | the query ended with an error after rows were handed over |
| `witness-all-rows` | the query ended without an error and every row of every worker was handed over |
| `witness-trace-ok` | recorded run `traces/ok.log` (no failure, 38 rows aggregated) is a behavior of the spec |
| `witness-trace-first-row-error` | recorded run `traces/first.log` (the first read fails, `-1398` returned) is a behavior of the spec |
| `witness-trace-later-row-error` | recorded run `traces/later.log` (the 20th read fails after 19 rows, `-1398` returned) is a behavior of the spec |
| `witness-trace-code-ignored-error` | recorded run `traces/ign-later.log` (the return check switched off) is a behavior of `Mutant = "ignore_ret"` |
| `reject-ignored-error-on-fix` | the same run is refused by the spec of the fix, at the `W_fetch` after the failed read |

## Dead expressions

Mutant-only branches and ghosts that flag a violation (pass, liveness and scale cfgs):

- `PxRestRead.tla:225`: the `goto W_read` of `mutant-retry-on-error` only.
- `PxRestRead.tla:228`: `W_read` going on to `W_fetch` after a failed read, `ignore_ret` only.
- `PxRestRead.tla:238`, `PxRestRead.tla:239`, `PxRestRead.tla:240`: `fatal' = TRUE`, the ghost of C1; dead because C1 holds.
- `PxRestRead.tla:243`: `afterErr' = TRUE`, the ghost of C4; dead because C4 holds.
- `PxRestRead.tla:256`: `W_err` without the holder and the interrupt, `mutant-no-handoff` only.
- `PxRestRead.tla:258`: `W_err` going back to `W_next`, `mutant-continue-after-error` only.

## Bounds

- TLC: 2 workers x 2 rows in the pass, liveness, mutant and witness cfgs; 3 workers x 2 rows in `scale-3`; every
  subset of rows failing, every row qualifying or not.
- Apalache (`PxRestReadInd.apalache-indinv`): IndInv inductive for 2 workers and any `NRows >= 1`; `emitted` is
  drawn with at most 4 elements and `bad[w]` with at most 3.
- C5 is checked by TLC only, inside its bounds.
- Not in the model: the batch path of `drain_slot_oids` (`scan_batch_row_values`, `scan_manager.c:10417`, which
  already checks the read), the rows of the following scans (`row_body`), the snapshot under DML and vacuum.

## Trace validation

Instrumented build: worktree `CBRD-28370-instr` (develop `7787117b31` + the fix + `TLATRACE` events and an
injected read failure), optdebug, `libcubrid.so.11.5` sha256 `8267f8c459e5a70e28b802f88244482b21614815c9170097e201b69dc128429d`.
`CUBRID_TLA_FAIL_FILE` holds `<n> <ignore>`: the n-th rest-attribute read of a query sets `-1398` and fails; with
`ignore = 1` the iterator goes on as the code before the fix did. CS mode, `parallelism=2`,
`parallel_scan_page_threshold=1`, 40 rows on 4 pages:

```sql
select /*+ PARALLEL(2) */ count(d), sum(cast(substr(d, 2) as int)), sum(length(c)) from t where id > 2;
```

| Run | Injection | Result | Trace |
|---|---|---|---|
| `ok` | none | `38, 817, 48640` | accepted |
| `first` | read 1 fails | `ERROR -1398` (out-of-row storage record ... corrupted) | accepted |
| `later` | read 20 fails | `ERROR -1398` | accepted |
| `ign-later` | read 20 fails, check off | `38, 816, 48640`: no error, the 20th row counted with the 19th row's `d` | accepted by `ignore_ret`, refused by the fix |
| `ign-first` | read 1 fails, check off | `heap_attrinfo_access: Unknown attrid = 0`, `FATAL ERROR ... heap_file.c, line 13645 ERROR CODE = -2`; the client gets `-2` (Internal system failure) | not checked: the optdebug server logs the fatal error and `fetch_val_list` returns it, where the model's `fatal` stands for the abort of the JIRA core; raw log `traces/ign-first.raw.log` |

A worker of the model is a task: `traces/*.log` name a thread's events up to its `W_done` as one worker
(one pool thread ran both tasks of a run). Actions no run reaches: none of the spec of the fix; the
`fatal` branch of `ignore_ret` (see `ign-first`).

The same three runs of the fix with `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` on the server:
same results, no fatal error, no abort, the server alive after them.

## Counterexamples

- H1 (the defect, `Mutant = "ignore_ret"`): `mutant-code-uninit-fetch` — `W_read` fails on a worker's first row,
  `W_fetch` reads a slot never read; `mutant-code-stale-row` — `W_read` succeeds on row 1, fails on row 2, `W_fetch`
  hands row 2 over with row 1's values and the query ends without an error. Reproduced on the instrumented build
  (`ign-first`, `ign-later`); fixed by the check, whose cfgs pass.
- No counterexample of the spec of the fix.

## Settled decisions

Round 1 (2026-12-04), confirmed by the user:

- Q1: claims C1-C5 as above.
- Q2: `QueryFinishes` assumes weak fairness on each worker and the leader, nothing else.
- Q3: the fix is one return-value check, `S_ERROR` at once as in the serial scan; retrying (C5) and going on to
  the next row (C4) are struck by their mutants. The user's condition: the failed read has set its error, since
  the worker's holder and the leader's swap carry it to the client (`px_interrupt.hpp:79
  move_top_error_message_to_this` holds nothing when no error is set). The fix states it as `ASSERT_ERROR ()`
  before the return; the read's own failures set it (`oos_file.cpp:2707` `-1398`, `heap_oos.cpp:821`
  out of memory, `heap_file.c:13151` underflow, `heap_file.c:12373`, `:12770`), and `heap_file.c:13195` returns
  `er_errid ()` when the callee gave no code. Not proven: every type's `data_readval` under
  `heap_attrvalue_transform_to_dbvalue` (`heap_file.c:12458-12494`) sets an error when it fails.
- Q4: no testcase (the failure needs a corrupted OOS record or an allocation failure); the evidence is the injected
  runs above and their trace validation.

## Result

- 2026-12-04, `tools/tla/tla-check docs/tla/CBRD-28370`: `RESULT: OK`, run dir
  `.git_ignored_dir/scratch/tla/CBRD-28370-20261204-123526-555242`.
- TLC: pass 21354/11369 states (depth 26), liveness 21354/11369 (depth 26), scale-3 3010091/1058013 (depth 37);
  7 mutants rejected (`NoUninitFetch`, `NoStaleRow`, `NoLostError` x2, `NoRowAfterError` x2, liveness); 3 witnesses
  reached; 4 recorded runs accepted (3 by the fix, 1 by `ignore_ret`), 1 refused.
- Apalache: `PxRestReadInd.apalache-indinv` passed (IndInv inductive, 2 workers, any `NRows`).
- TLAPS 요청 없음.
- Trace build: engine `7787117b31` + the fix (without its `ASSERT_ERROR ()` line) + instrumentation, optdebug, sha256 above.
- Fix: engine branch `CBRD-28370` `cec812b62b` on develop `50c23980cd`; the spec was not rerun for the rebase (no mapped line moved inside `next_qualified_slot_with_peek`).
- Spec sha256:

```
208904fe123e2b28d0d3ede5c334335d64061bda354cafa71a7d9b398b7b5ef8  PxRestRead.tla
c950ea2b42edb77d1202e4a38072cf9b4184aeb3737e12e217bc999a330f0182  PxRestReadInd.tla
16902ed61198d7b3926055b76e271592a3376c8c4e261ccd7dee00fe5e93e2a7  PxRestReadTrace.tla
```

