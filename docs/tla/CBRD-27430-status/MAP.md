# CBRD-27430 — what `cubrid broker status` reads of the sessions of a DIRECT_HANDOFF broker

Map ticket [세션 상태 조회](https://github.com/xmilex-git/workspace/issues/679) (I11 of ADR 0084). Engine sha
`d02e7f1a2b` (fork `wip/679-session-status`, on `cas-fold-v2` `3b9dd02ffc`).

A DIRECT_HANDOFF broker has no CAS, so `cubrid broker status` has no CAS rows to read in shared memory. The
monitor asks the broker on its session control socket (`BRD_CONTROL_STATUS`), the broker asks every server on the
control channel (`SESSION_STATUS`, a page of 16 rows per request, in token order), and a server answers with the
rows its sessions published into their registry bindings. No process writes memory another one reads: the rows
travel in messages. `SHOW SESSION STATUS`, the earlier reader of these rows (model `StatsKill` of
`docs/tla/CBRD-27430-B2`), is removed; its reader function `registry_stats_snapshot` is the one the channel
thread calls now, with the same two mutexes.

One model, `StatusRows`: the published row's status part, the reader's scan, the paged listing.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A BUSY row `cubrid broker status` shows has the text (function name, SQL) of the request whose start time it has, never the text of an earlier request. | safety | user decision 2026-12-10 (ticket body: "BUSY 이면 다음 줄 `SQL: ...`"); develop `broker_monitor.c` `appl_info_display` prints `log_msg` of the CAS's current request |
| C2 | No session is in one listing twice. | safety | ticket body: one row per session, as a CAS row; `handle_session_status` comment (`adoption.cpp:1780`) |
| C3 | A session that had a row from the start of a listing to its end is in the listing, unless a server did not answer. | safety | ticket acceptance ("세션 목록을 낸다"); `control_status` comment (`broker_direct.cpp:1253`: a server that does not answer leaves its sessions out) |
| C4 | `TotalEqualsAppliedSum`: once no non-atomic update is in flight, `shm_appl->brd_num_*` equals the exact sum of applied `SESSION_END` totals. | safety | `15a554d7c8` `broker_direct.cpp` (`__atomic_add_fetch`) |
| C5 | `AllEndedPreservedWhenIdle`: once all sessions retire and apply, `shm_appl->brd_num_*` equals the sum of all sessions' work. | safety | `15a554d7c8` `driver_session.cpp` `publish_stats` + `adoption.cpp` `SESSION_END` |
| C6 | `MonitorNoUnderCountRetired`: monitor's `live + shm` total is never less than the work of sessions retired before the monitor started. | safety | `15a554d7c8` `broker_monitor.c` `set_monitor_items` |

Not claimed: a session that starts or ends during a listing is in it or not (`adoption.cpp:1781`); the counters
of a row are those of the last request boundary (C4 of `CBRD-27430-B2`, unchanged: `stats = row` is still one
assignment under `control_mutex`).

## Refinement map (model -> code)

Shared state: a binding's `stats` row and `stats_published` (`adoption.cpp:168`), written by the session's
thread and read by the channel thread, both under the binding's `control_mutex`; the registry (`m->registry`),
under `registry_mutex`. The reader's copies, the page and the broker's listing are private to one thread each;
they are model variables because the claims read them.

| Model step | Code | One step because |
|---|---|---|
| `SNew (s)` | `handle_handoff`: `m.registry.emplace (token, entry)` (`adoption.cpp:1366`) | under `registry_mutex` |
| `SFirst (s)` | `publish_stats (stats)` after the connect reply (`driver_session.cpp:963`) -> `registry_publish_stats` (`adoption.cpp:898`) | under `control_mutex` |
| `SBegin (s)` | `cas_process_request` before the request's function (`cas_dispatch.c:825`) -> `registry_publish_request` (`adoption.cpp:922`): status, start, text | one hold of `control_mutex` |
| `SSql (s)` | `fn_prepare_internal`, `fn_execute_internal` (`cas_function.c:369`, `:729`), the csql request (`cas_csql.cpp:870`) -> `registry_publish_sql` (`adoption.cpp:941`) | under `control_mutex` |
| `SEnd (s)` | `publish_stats (stats)` after `cas_process_request` returned (`driver_session.cpp:517`) -> `registry_publish_stats`: `stats = row`, waiting status, the start kept | one hold of `control_mutex` |
| `SAgain (s)` | the same call when `cas_process_request` returned without running a request (the client left, a read failed) | one hold of `control_mutex`; the status part is rewritten with what it had |
| `SGone (s)` | `registry_session_finished`: `m->registry.erase (it)` (`adoption.cpp:1125`) | under `registry_mutex` |
| `RBegin` | the channel thread reads a `SESSION_STATUS` frame (`adoption.cpp` `channel_run` dispatch) -> `handle_session_status` (`:1783`) -> `registry_stats_snapshot` (`:951`): `lock_guard (m->registry_mutex)` | the acquire; the request is taken off the channel by the one thread that reads it (`req`) |
| `RRow (s)` | the loop body: `rows[count++] = binding.stats` when `stats_published` | under that binding's `control_mutex`; the registry cannot change (`registry_mutex` held) |
| `RUnlock` | `registry_stats_snapshot` returns | the release |
| `RReply` | the filter by broker and `after_token`, `std::sort`, the cut to `SESSION_STATUS_PAGE`, `send_message` | reads only the thread's own copies |
| `LBegin` | `control_status` (`broker_direct.cpp:1255`), called by the one control thread for `BRD_CONTROL_STATUS` (`:1344`) | the broker's control thread serves one control request at a time |
| `LTake` | the reply loop: rows appended, `body.after_token = row.row.token`, `while (reply.more != 0 && reply.count > 0)` | private to the control thread |
| `LTimeout` | `channel_request` returns non-zero (`CHANNEL_REPLY_TIMEOUT_SEC`, `broker_direct.cpp:87`; it kills the channel) -> `complete = false; break` | private to the control thread |

Model variables: `ph` is the place of the session's thread (no code field); `q`, `rstart`, `rtext` are request
numbers that stand for `stats.request_start` and `stats.sql` (the instrumented build counts them beside the row);
`rkind` the kind of text; `rst` is `stats.status`; `rlock` `registry_mutex`; `todo`, `seen`, `cst`, `cstart`,
`ctext` the reader's loop position and `rows[]`; `req` a request frame the server has not read yet; `after`, `pg`, `more`, `listed` the request and reply
fields and the broker's `rows` vector; `since`, `dup`, `bad`, `missed`, `incomplete` ghosts.

Left out, with the code fact:

- The broker-name filter of `handle_session_status`: a session of another broker or a thin csql
  (`__direct__`) is copied and dropped from the page; the model's sessions are one broker's.
- Several servers: `control_status` asks one channel after another; each server's listing is this model, and
  tokens of different servers do not meet (`after_token` restarts at 0 per channel).
- A second listing: the control thread starts the next one after this one returned, on fresh local state.
- `max_rows` (`css_get_max_connections () + 1`): the registry holds at most the connection seats.
- The monitor (`broker_monitor.c:1003` `direct_status_rows`, `:1056` `direct_row_as_info`): one process, one
  thread, reads the rows from its socket.

## Properties

| Property | Kind | Claim | cfg |
|---|---|---|---|
| `BusyOneRequest` | safety | C1 | `StatusRows.cfg`, scale cfgs, `apalache-indinv` (conjunct) |
| `NoDuplicate` | safety | C2 | the same |
| `NoneMissed` | safety | C3 | the same |

No liveness property: a listing ends by `LTake` or by `LTimeout`, and the timeout is `channel_request`'s own.

## Fault model

| Fault | Answer |
|---|---|
| error return | `handle_session_status`: `malloc` fails -> no reply -> the broker's `LTimeout`. `control_status`: a short or mis-sized reply -> `complete = false`, the same end as `LTimeout` |
| interrupt / query cancel | not applicable: no step runs a query; a cancelled request ends through `SEnd` |
| lock timeout, deadlock victim | not applicable: no lock manager lock |
| conditional latch failure | not applicable: no page |
| OOM | modeled as `LTimeout` (the server's `malloc`, the broker's `bad_alloc` which sends no answer to the monitor) |
| crash / `kill -9` | a server's crash ends its sessions and its channel: `LTimeout` for the listing; the broker's crash ends the listing with no output |
| spurious wakeup | not applicable: the only wait is `channel_request`'s, modeled by its two outcomes (`RReply` taken, `LTimeout`) |
| concurrent DML, vacuum, checkpoint, HA log apply, nested statement | not applicable: no page, record or snapshot is read |
| a late request and a late reply | modeled: `RBegin` after `LTimeout` (the frame was sent before the wait ended; recorded in the `timeout` run) and `RReply` after `LTimeout`, which changes nothing (`channel_request` killed the channel) |
| sessions starting and ending during a listing | modeled: `SNew`, `SGone` between any two steps that do not hold `registry_mutex` |

Environment: no fairness is assumed (safety only).

## Mutants

| cfg | Wrong variant | Rejected by | Claim |
|---|---|---|---|
| `StatusRows.mutant-keep-text` | `registry_publish_request` sets the state and the start and leaves the text of the request before | `BusyOneRequest` | C1 |
| `StatusRows.mutant-page-ge` | the page takes tokens `>= after_token` | `NoDuplicate` | C2 |
| `StatusRows.mutant-no-sort` | the page is any 16 rows above `after_token`, not the smallest | `NoneMissed` | C3 |
| `MonitorTotals.mutant-non-atomic-add` | splits `brd_num_*` add into unsynchronized read and write | `TotalEqualsAppliedSum` | C4 |
| `MonitorTotals.mutant-no-retire-publish` | omits `publish_stats` at `retire:` before `SESSION_END` | `AllEndedPreservedWhenIdle` | C5 |
| `MonitorTotals.mutant-read-before-barrier` | reads `brd_num_*` before `direct_status_rows` FIFO barrier | `MonitorNoUnderCountRetired` | C6 |

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-two-pages` | a complete listing of two sessions in two pages |
| `witness-busy-listed` | a BUSY row with its request's text in the listing |
| `witness-ended-between-pages` | a session of a larger token ended between two pages |
| `witness-timed-out` | a listing ended by a server that did not answer |
| `witness-late-reply` | the reader still held its page when the listing had timed out |

## Counterexamples (correct variant) and their classification

None from TLC. One CTI from Apalache on the first IndInv: a scan running while the listing was idle. Model
error of the invariant, not of the spec: `RBegin` needs `lpc = "ask"` (`handle_session_status` runs only for a
request); `ScanWf` gained `rpc # "idle" => lpc \in {"ask", "done"}`.

One divergence from trace validation, a model error: the `timeout` run has `RBegin` after `LTimeout` (the
server, stopped by `SIGSTOP`, read the request after the broker had given up). The first model let the scan
start only while the listing asked; the request on the channel became the variable `req`, which `LBegin` and
`LTake` set and `RBegin` takes whatever the listing does meanwhile.

## Findings

None.

## Dead expressions

| Line | Why |
|---|---|
| `StatusRows.tla:116` | the `keep_text` mutant's branch of `SBegin` |
| `StatusRows.tla:194` | the `no_sort` mutant's branch of `RReply` |

## Bounds

Main: `NS = 2`, `MaxReq = 2`, `Page = 1`. Scale: `NS = 3, MaxReq = 2, Page = 2` and `NS = 3, MaxReq = 1,
Page = 1`. IndInv: Apalache at `NS = 3, MaxReq = 2, Page = 1` (`CInit`). `Page = 1` is the smallest page that
pages; the code's page is 16.

## Trace validation

Instrumented build: scratch worktree `cas-fold-v2-679tla` at `d02e7f1a2b` plus events only (the diff adds
lines: `tla_ev` in `adoption.hpp`, three request counters beside the row), optdebug, install
`CUBRID-cas-fold-v2-679tla`. One event per map step, written inside the step (under `control_mutex` or
`registry_mutex`; the reader's and the broker's private steps where they happen); `seq` is `CLOCK_MONOTONIC`
because the events come from two processes (`cub_server`, `cub_broker`). `tools/fold-v2/harness/r679/trace/`:
`run.sh` records, `events.py` numbers the broker's sessions by token rank and renumbers `seq`.

| Run | Scenario | Events | Trace cfg |
|---|---|---|---|
| `traces/status-list.log` | 18 JDBC sessions of one broker (6 running `select sleep`, 6 waiting in a transaction, 6 after a commit), one `cubrid broker status -f`: two pages (16 + 2), 18 rows printed | 351 | `witness-trace-list` accepted |
| `traces/status-timeout.log` | the same sessions, `cub_server` stopped by `SIGSTOP` for 12 s while the broker asked: `LTimeout`, then the server's late `RBegin` .. `RReply`; the monitor printed the header and no row, exit code 0 | 329 | `witness-trace-timeout` accepted |
| `traces/status-torn.log` | the list run with the text of the first copied BUSY row changed to the next request's | 351 | `reject-torn-row` refused at event 191 |

Actions covered: `SNew`, `SFirst`/`SEnd`/`SAgain` (event `SPub`), `SBegin`, `SSql`, `SGone`, `RBegin`, `RRow`,
`RUnlock`, `RReply`, `LBegin`, `LTake`, `LTimeout`. `SAgain` is a step that changes no model variable (the row's
status part is rewritten with the same values): the trace takes an `SPub` in the waiting place as it; the list
run has 126 `SPub` for 18 first rows and 108 request ends, so no `SPub` was taken as `SAgain` there. A session
ending between two pages is reached by the model's witness only: the two requests of a listing are microseconds
apart.

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_status_rows_paths.cpp` of the engine fork drives the code along the paths of `StatusRows`
and `StatusRowsTrace` (cubrid-unit-test `TLA-PATHS.md`; [#706](https://github.com/xmilex-git/workspace/issues/706)); the
path files are `unit_tests/tla_paths/CBRD-27430-status/*.path`. The server is booted in-process on the test's database
`stpdb` and the adoption manager started; `broker_direct.cpp` is compiled into the binary, and its broker starts (a
heap copy of its shared memory) before the server boots. The adoption sockets go to a directory of the test's own
(`CUBRID_TMP`): `control_status` dials every server whose socket it finds.

| Step | In the path test |
|---|---|
| `SNew (s)` | engine: the test's driver connects, its job is queued as the peek thread leaves it (`bridge_brd_queue_job`), `brd_dispatch_job` on the dispatch's actor up to `brd.req.sent`; the server's channel thread parked at `adopt.handoff.registered`, then let go; the session thread runs its login to `drv.sess.login` |
| `SFirst (s)` | engine: the session thread from `drv.sess.login` to `status.pub` (`registry_publish_stats`), then to the top of its request loop (`drv.sess.top`) |
| `SBegin (s)` | engine: the driver sends a `GET_DB_VERSION`, or a `PREPARE` when the path's next step of `s` is `SSql`; the session to `status.req` (`registry_publish_request`) |
| `SSql (s)` | engine: the session to `status.sql` (`registry_publish_sql` in `fn_prepare_internal`) |
| `SEnd (s)` | engine: the session to `status.pub`, the driver reads the reply, the session to `drv.sess.top` |
| `SGone (s)` | engine: the driver closes its connection; the session's read fails, it publishes again (`SAgain`) and signs off to `adopt.finish.erased` |
| `RBegin` | engine: the channel thread from `status.scan.asked` (the frame read, `handle_session_status`) to `status.scan.begun` (`registry_mutex` taken) |
| `RRow (s)` | engine: the channel thread to `status.scan.row`; the scan's order is the path's (`bridge_adoption_status_scan`, the order the model leaves open), and the copy it made is read (`bridge_adoption_status_copied`) |
| `RUnlock`, `RReply` | engine: to `status.scan.done`, to `status.reply.sent` (a page of the path's `Page` rows) |
| `LBegin` | engine: `control_status` (`bridge_brd_status`) on the control thread's actor to `brd.req.sent` |
| `LTake` | engine: the control thread to `status.list.took`, then to its next request (`brd.req.sent`) or its end |
| `LTimeout` | engine: the choice `chan.reply.expired` in `channel_request` answered true: the channel is killed and the listing ends incomplete |

Compared after every step: each session's place and row (`ph`, `rst`, `rtext`, read in the session's own thread by
`bridge_adoption_current_row`), the reader's place (`rpc`, `req`) and copies (`cst`, `ctext`), and the listing
(`lpc`, `listed`, `after`, `pg` after a page was taken, `dup`, `incomplete`). A row's text names its request: the SQL
of a `PREPARE` carries the session and request numbers; the function name alone is the request that runs. Not compared:
`q` and `rstart` (the code keeps the start as seconds; `rstart = q` in every reachable state), `since`, `bad`, `missed`.

`StatusRowsPaths` generates the paths of `witness-two-pages`, `witness-ended-between-pages`, `mutant-page-ge` and
`mutant-no-sort`: StatusRows lets a session of a larger token register first and a HANDOFF register a session while the
listing waits for its reply. The code is narrower: a session's token is the kernel id of the thread `handle_handoff`
makes, larger for a thread made later, and the HANDOFF waits for the broker's channel, which carries one request and
its reply at a time (`channel_request`'s `request_mutex`). `mutant-no-sort`'s scan goes from the largest token down, so
the page the mutant's `RReply` may take is the one the planted code (the first rows of the scan) takes. The first
generated paths had `SNew (2)` before `SNew (1)` (3 paths) and `SNew` after `LBegin` (`witness-two-pages`); the
regenerated ones have neither.

Items: 5 witnesses (3 of `StatusRowsPaths`), 2 trace witnesses (`list`, `timeout`), `reject-torn-row` (`tla2path
--reject --flip ctext=...`: the copy of session 11 at event 191 with the next request's text; the item leaves at that
`RRow`), 3 mutants, each with its `_mc` twin.

`mutant-paths` (2026-12-13, engine `wip/706`): `RESULT: OK`, 3 of 3 killed. On the build without a patch: `keep-text`
is left at `SBegin` (the row has the request's name), `no-sort` at the first `LTake` (the page is the smallest token),
`page-ge` at the last `LTake` (no session is listed twice).

## Result

2026-12-10, `tools/tla/tla-check docs/tla/CBRD-27430-status`: **`RESULT: OK`**, 15 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-status-20261210-020347-4048187`.

| cfg | Expectation | Result |
|---|---|---|
| `StatusRows` | pass | 307941/68132 states, depth 28 |
| `StatusRows.mutant-keep-text` | violation BusyOneRequest | 3211/1279 states, depth 10 |
| `StatusRows.mutant-no-sort` | violation NoneMissed | 125480/33045 states, depth 18 |
| `StatusRows.mutant-page-ge` | violation NoDuplicate | 106043/27141 states, depth 18 |
| `StatusRows.scale-3` | pass | 29949262/4744064 states, depth 37 |
| `StatusRows.scale-3p1` | pass | 4232046/720546 states, depth 37 |
| `StatusRows.witness-busy-listed` | violation NotBusyListed | 3395/1252 states, depth 10 |
| `StatusRows.witness-ended-between-pages` | violation NotEndedBetweenPages | 12148/3618 states, depth 13 |
| `StatusRows.witness-late-reply` | violation NotLateReply | 501/234 states, depth 7 |
| `StatusRows.witness-timed-out` | violation NotTimedOut | 61/42 states, depth 5 |
| `StatusRows.witness-two-pages` | violation NotTwoPages | 34384/8558 states, depth 18 |
| `StatusRowsTrace.reject-torn-row` | pass | 191/191 states, depth 191 |
| `StatusRowsTrace.witness-trace-list` | violation TraceNotDone | 352/352 states, depth 352 |
| `StatusRowsTrace.witness-trace-timeout` | violation TraceNotDone | 330/330 states, depth 330 |
| `StatusRows.apalache-indinv` | pass | Apalache, 6 s |

Apalache: `StatusRows.apalache-indinv` (IndInv inductive at `CInit`). TLAPS 요청 없음.

Spec sha256:

- `a6dff0962598c109f51879e9792059474449f897b699b7313e451900629a1d6d`  `StatusRows.tla`
- `1857cd1f864ff5ceb52a9bf724511a97679570e6af895b0ffbcb08ebea18b424`  `StatusRowsTrace.tla`
- `48b4cac3ad72cf9585476395b8277be5fc47bb2757f42eca3ec20fb008305c0d`  `StatusRowsTraceData.tla`

Trace runs: engine `d02e7f1a2b` + events, optdebug install `CUBRID-cas-fold-v2-679tla`, server port 1704.

Not covered by the model: the row's counters (C4 of `docs/tla/CBRD-27430-B2`), several servers behind one broker (one listing per channel, in sequence), the monitor's printing.

### `MonitorTotals` (`15a554d7c8`, C4–C6)

2026-12-19, `tools/tla/tla-check --final docs/tla/CBRD-27430-status`: **`RESULT: OK`**, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-status-20261219-184028-1908926` (all `StatusRows*`/`StatusRowsPaths*`/`StatusRowsTrace*` cached).

- `MonitorTotals.cfg`: 3813/1844 states, depth 14 (1 s). `MonitorTotals.scale-3.cfg`: 303086/113177 states, depth 22 (4 s).
- `MonitorTotals.apalache-indinv`: PASS (5 s). TLAPS 요청 없음.
- 3 mutants rejected by TLC and 3/3 killed by `tools/tla/mutant-paths` (`no_retire_publish`, `non_atomic_add`, `read_before_barrier`; `RESULT: OK`).
- 2 witnesses reached (`witness-all-retired`, `witness-mixed-live-retired`).
- Spec refinement: replaced `mLive' = totalWork - retiredBeforeM` with `liveWork` (work of sessions in `{"live", "published"}`) so a session retiring after `MStart` is not double-counted against `shmTotal`.
- Unit path tests: `tla_MonitorTotals*` 10/10 PASS (`+ _mc`); `tla_StatusRows*` regression PASS.
- Spec sha256: `MonitorTotals.tla` `4b92e131436b...`.

### `FnStatusProbe` (`cbrd_23633`, C7–C9)

2026-12-19, `tools/tla/tla-check --only 'FnStatusProbe*' docs/tla/CBRD-27430-status`: **`RESULT: PARTIAL (0 failed)`**, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-status-20261219-195348-1997123`.

- `FnStatusProbe.cfg`: 234/119 states, depth 16 (1 s). `FnStatusProbe.scale-2.cfg`: 48091/12189 states, depth 30 (2 s).
- Implementation mapping: `fnStatus` is `session_binding::fn_status` (`std::atomic<std::int32_t>`), stored lock-free (`memory_order_release`) by the owning session thread in `registry_set_fn_status` (avoiding global `registry_mutex` contention and `StatusRowsTrace` deadlock behind `RBegin`) and read (`memory_order_acquire`) in `handle_status` under `registry_mutex`.
- 2 mutants rejected by TLC (`no_fn_status_update` by `NotStuckBusy`, `stuck_done` by `PublishedTruth`).
- 2 witnesses reached (`witness-full-cycle`, `witness-exited-idle`).
- Spec sha256: `FnStatusProbe.tla` `fe12d02d90825152e88d38defa1e8a5f6997d9ae55d5c6361fb532c3fe192dc1`. TLAPS 요청 없음.
