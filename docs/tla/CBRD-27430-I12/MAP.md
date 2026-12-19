# CBRD-27430 I12 — HA 유휴 종료: the server ends the idle sessions its HA state now refuses (#680)

Map ticket [I12](https://github.com/xmilex-git/workspace/issues/680), part of the
[CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). Design principle 12 (server-sent failure notice,
other-node address guidance) of `docs/research/cbrd-27430-2tier-thin-client-design-2026-11-23.md` is replaced by
closing the idle connections (ADR 0096).

Code read at fork `cas-fold-v2` `3c1cdf1ace` (drivers `cubrid-jdbc` `1175ff5`, `cubrid-cci` `50764d7`); implemented
in engine commit `869cf88731` (worktree `~/dev/cubrid-worktree/cf680`, branch `fold-680` on fork `a8e768399a`), which
the refinement map, the path tests and the trace validation below are tied to.

Trace validation: `## Trace validation` (four recorded runs of the instrumented build accepted, three corrupted runs refused).

Decisions (grilling 2026-12-15, the user through the orchestrator):

- D1 (Q1 B) The notice is the close of the connection. When the HA state (replication delay and the log applier's
  state included) changes so that `admission_check` refuses a broker type, the server ends the idle sessions of that
  type. No wire frame, no driver change: an old JDBC pings with `check_cas` before an out-of-transaction request and
  reconnects through its altHosts when it fails (`UClientSideConnection.checkReconnect`); an old CCI resends an
  out-of-transaction request after `reset_connect` (`cas_cci.c`). The `handle_reset` mechanism (binding state
  idle → yielded, `wake_fd`) is reused.
- D2 (Q2) No redirect with another node's address: the refusal at the header's ack (ADR 0078) and the driver's
  altHosts do it.
- D3 (Q3) A session in a transaction is not touched; the reset at its transaction boundary ends it, as on develop.
- D4 (Q4) Only sessions that came through a broker, of a type `admission_check` refuses now, at every
  `admission_changed`. Thin csql, thin command tools, DIRECT_CONNECT, HA thread groups and sessions with something
  tied to the connection (holdable result, KEEP mode, XA prepare, stream) are not touched.
- D5 (Q5 (a)) The broker acknowledges every ADMISSION once its `refused_types` holds it, echoing the verdict
  (`ADMISSION_ACK`; acks come in the order they were sent, so no sequence number rides on them — the model's `ns` is a
  ghost; control protocol `PROTO_VERSION` 5 → 6). The server ends a broker's sessions only on that broker's ack. A broker with no channel gets its sessions ended at once: no
  driver can come back through it before its next HELLO, whose ADMISSION the broker takes before it publishes the
  channel (`CBRD-27430-admission` C1). Accepted limit: a broker whose channel lives and which never acks keeps its
  sessions until their transaction boundary.
- D6 (Q6) Each session the notice ends writes one warning line to its SQL log, in the place of develop's
  `report_abnormal_host_status` (`cas_execute.c:11845`); no new error code.
- D7 (Q7 (a)) Sessions of a `KEEP_CONNECTION=ON` broker are ended too: they get a wake descriptor and a binding marked
  for the HA idle close only; the seat yield skips them. The broker reset's part is ADR 0097 decision 2 (#689,
  2026-12-16), which #689's engine change implements on top of this one.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `NoBusyClose` | safety | The notice ends only an idle session: no request read and left unanswered, no transaction lost. | D1, D3 |
| C2 | `CloseOnRefusal`, mutant `close_any` | safety | A session the notice ends was ended on a verdict that refuses its type. | D4 |
| C3 | `IdleEnds` (HaNotice.liveness) | liveness | Once the HA state settles on a verdict that refuses the type, every idle session of the type ends. | D1 ("switchover 뒤 앱 오류 없이 altHosts로 이동") |
| C4 | `NoStaleAck`, mutants `no_ack`, `ack_first` | safety | A driver the notice ended is not acked by its broker on a copy older than the verdict that ended it (so it goes to its next altHost at the ack, never to a refusal after the ack). | D5 (the user: the window of option (b) breaks D1's purpose) |

C3 needs weak fairness of each system step on its own (the push, the broker reader's take and ack, the server's ack
receipt with its walk, each session thread's idle check and close, each driver's park and admit: all are threads
the code runs without waiting for the environment). The environment — HA writes, the broker's stop and start, the
drivers' requests — gets no fairness: a driver may stay busy forever (C3 then does not apply to it), the broker may
stay down forever (C3 holds through D5's no-channel rule).

Not claimed: which altHost the reconnecting driver reaches (the driver's list); a fresh connection that is not one the
notice ended still meets the broker copy's lag of ADR 0078 (witness `post-refused`); the multi-database broker limit
of ADR 0078 (another database's server takes the type, so the broker acks and the refusal comes after the ack).

## Refinement map

| Model | Code (fork `3c1cdf1ace` + the change, branch `fold-680`) | One step because |
|---|---|---|
| `Write` | `css_change_ha_server_state` (`server_support.c:2332`), `css_set_ha_repl_delayed` (`:1486`), `css_unset_ha_repl_delayed` (`:1496`), `css_check_ha_server_state_for_client` (`:1641`), `css_notify_ha_log_applier_state` (`:2408`): the HA state write before `admission_changed` | one store of the state; the verdict is the function `admission_refused_types` of it |
| `Push` | `admission_changed` (`adoption.cpp`): under `admission_mutex` the verdict read, `ADMISSION` sent to every channel with `hello_done`, and for each broker of `ha_close` with no live channel (`broker_has_live_channel`) `ha_close_set` with that verdict | one `admission_mutex` hold; AdmissionPush (`docs/tla/CBRD-27430-admission`) splits read and send and verifies their order for several changers; here one changer |
| `SetNotice` (in `Push`, `RecvAck`, `ChanDown`) | `ha_close_set` (`adoption.cpp`): under `registry_mutex` the broker's verdict stored, then every registered binding of that broker and a refused type CASed idle → yielded and woken (`wake_session`) | one `registry_mutex` hold; the walk's per-binding CAS meets a session's own atomics (its idle store, its read of the verdict, its CAS idle → busy) in an order that ends as the walk before them or after them (MAP "Model fixes") |
| `Take` | `channel_reader_run` (`broker_direct.cpp`): `refused_types.store`, site `brd.reader.stored` | one atomic store |
| `Ack` | `channel_reader_run` after the store: `channel_send (ADMISSION_ACK)` echoing the body | one send under the channel's send mutex; split from `Take` so mutant `ack_first` can reorder (P24) |
| `RecvAck` | `channel_thread_run` case `ADMISSION_ACK` (`adoption.cpp`): site `adopt.ack.recv`, then `ha_close_set` | one message of the channel thread |
| `ChanDown` | the broker dies (`bridge_brd_kill` in the path test); the server's channel thread reads to the end of the stream (`ADMISSION_ACK`s sent before are taken first: guard `ap = {}`), `channel_done`: under `admission_mutex`, with no other live channel of the broker, `ha_close_set` with the verdict of now | the end's handling is one `admission_mutex` hold |
| `ChanUp` | the broker's new channel: `HELLO` → `HELLO_ACK` → `ADMISSION` → `RESYNC_REPLY` → publish (`channel_get_or_dial`); its reader stores the HELLO's ADMISSION and acks it | AdmissionPush C1: the broker publishes the channel only after it took the HELLO's ADMISSION |
| `EndTran` | the end of a request: a commit or rollback on a server that refuses the session's type ends the connection at its boundary reset (`xtran_should_connection_reset`; `registry_auto_finish`, site `adopt.auto.exit`), as before this change (Q3); otherwise the thread returns to `request_loop`'s top (site `drv.sess.top`) | the boundary reset reads the HA state once at the commit; the session's own thread |
| `EndReq` | `request_loop` (`driver_session.cpp:518`) at the loop's top with nothing tied to the connection (`connection_is_detachable`): `registry_auto_ready` stores idle, site `adopt.auto.idle` | one atomic store |
| `IdleCheck` | `registry_auto_ready` after the idle store and the reset check: the broker's verdict read; refusing → CAS idle → yielded, `wake_session`, site `adopt.auto.ha_yielded`; an ON session (`keep_auto` false) returns here, an AUTO one goes on to the seats' mark | one atomic load and one CAS on the session's own binding; the load is after the store (mutant `lost_wake`) |
| `BeginReq` | AUTO: `net_read_int_keep_con_auto`; ON: the `net_read_header_keep_con_on` branch of `cas_process_request` (`cas_dispatch.c`), which now waits on the wake descriptor out of a transaction; both `registry_auto_begin_request` (CAS idle → busy, site `adopt.auto.begin`); a yielded session drops the unread request (`CON_STATUS_CLOSE_AND_CONNECT`) | one CAS |
| `Close` | the woken session thread: the wait ends (`cas_network.c` `registry_auto_is_yielded`), the SQL log warning (`cas_dispatch.c`, `registry_auto_is_ha_close`), `registry_auto_finish` (site `adopt.auto.exit`; an ON session is not kept), the connection closed | the session's own thread after the CAS that made it yielded |
| `Park` | the driver's next use: JDBC `checkReconnect` → `check_cas` fails → `reconnect` (`UClientSideConnection.java:183-250`); CCI `reset_connect` (`cas_cci.c:842`); the broker `brd_park_client` → `no_server_admits` (`broker_direct.cpp`) | the broker reads `refused_types` once per connection |
| `Admit` | `driver_session_run` → `admission_check` (`driver_session.cpp:250`, refusal `:1045-1053`) and the session's first request; guard `ap = {}`: the HANDOFF travels behind the acks the broker sent before it | one read of the HA state; the first request out of a transaction ends the step (`done`) |
| `Done` | — (stutter when every driver is gone, P8) | — |

Variables: `st`/`sq`/`wl` the HA state, its write count and the writes left; `hp`/`hv`/`hs` the changer's place and
the verdict it read; `wp` the ADMISSIONs on the channel; `rp`/`rs`/`rv` the broker reader's place and the message it
holds; `cs`/`cv` the broker's copy (`refused_types`); `ap` the ADMISSION_ACKs on their way; `bu`/`gen` the broker's
channel and its restarts; `nv`/`ns` the server's verdict for the broker (`manager::ha_close[broker]`) and, as a ghost,
the number of the verdict it holds; `bs` the binding state (`execution_state`); `dr` the session thread and its driver;
ghosts `cq`/`cr` (the verdict a session was ended on), `rd` (the read of mutant `lost_wake`), `badClose`, `staleAck`.

Other writers of the binding state: the seat yield (`yield_idle_session`), the broker reset (`handle_reset`) and the
reclaim (`registry_auto_reclaim`) also move idle → yielded with a CAS or on the session's own thread; C1 holds for them
as for the notice, and C2/C4 speak only of the notice's own closes. The seat yield and the broker reset skip an ON
session (D7).

## Fault model

| Fault | Where | Modeled |
|---|---|---|
| error return | `send_message` of `ADMISSION`/`ADMISSION_ACK` fails: the channel ends | `ChanDown` (the server's channel thread ends; D5 sets the notice at once) |
| interrupt / query cancel | a cancel of a busy session | not applicable: a cancel leaves the session busy until its reply (`EndReq` follows) |
| lock timeout, deadlock victim | none in the path (mutexes only) | not applicable |
| conditional latch failure | none | not applicable |
| OOM | the notice map insert in the server | not applicable to the claims: the implementation treats a failed insert as no notice, the session stays until its boundary (as before this change) |
| crash / `kill -9` | the server: every session ends; the broker: `ChanDown` | `ChanDown`, `ChanUp` (MaxGen restarts) |
| spurious wakeup | `wake_fd` read with nothing yielded | not applicable: a woken session that is not yielded goes back to its read (`cas_network.c:659`) |
| concurrent DML | — | not applicable |
| vacuum | — | not applicable |
| checkpoint, page flush, page replacement | — | not applicable |
| HA log apply | the log applier's state change is one of the writes | `Write` |
| nested statement | — | not applicable |
| a second channel of the same broker while the old one ends | broker restart races its old channel's end | not modeled: the server keys the notice by broker name and `ChanDown` sets it to the verdict of now, so either order leaves a notice no older than the new channel's copy |

## Mutants

| Mutant | Breaks | Shows | Patch (`unit_tests/tla_paths/CBRD-27430-I12/mutants/`) |
|---|---|---|---|
| `no_notice` | C3 | the code before this change: an idle session on a refusing server stays | `ha_close_set` stores no verdict and walks no session |
| `lost_wake` | C3 | the verdict read before the idle store: a walk between them misses the session | `registry_auto_ready` reads the verdict before `state.store (idle)` |
| `no_idle_check` | C3 | only the walk closes: a session that goes idle after the walk stays | `registry_auto_ready`'s HA branch removed |
| `down_waits` | C3 | a broker with no channel: its sessions wait for an ack that never comes | `admission_changed` and `channel_done` set no verdict for a broker without a channel |
| `close_busy` | C1 | the walk closes every session's connection itself (from the walking thread) | the walk `shutdown`s each binding's `client_fd` |
| `close_any` | C2 | every verdict walks and ends the idle sessions, an admitting one too | the walk's type check removed |
| `ack_first` | C4 | the broker acks before it stores the verdict | `channel_send (ADMISSION_ACK)` before `refused_types.store` |
| `no_ack` | C4 | Q5 option (b), not taken: the verdict right after the send, no ack waited for (counterexample: depth 7; the driver ended at Push reconnects, the broker acks on its old copy, the session's `admission_check` refuses after the ack) | `admission_changed` calls `ha_close_set` for every broker |

## Witnesses

`closed` (the notice ends a session), `away` (a driver the notice ended is refused at the ack and goes on),
`post-refused` (a refusal after the ack is still reachable for a connection that meets the copy's ordinary lag),
`closed-while-down` (a session ended while its broker has no channel), `finished-idle-ends` (the run of the liveness
cfg to its end, for the path test).

## Dead expressions

Lines of `HaNotice.tla` TLC never evaluates in the pass cfgs (`HaNotice.cfg`, `.scale-3`, `.liveness`):

- HaNotice.tla:104, HaNotice.tla:105, HaNotice.tla:106, HaNotice.tla:107, HaNotice.tla:108 — `SetNotice`'s `close_busy` branch (mutant `close_busy`).
- HaNotice.tla:153, HaNotice.tla:154 — `Take`'s `ack_first` branch (mutant `ack_first`).
- HaNotice.tla:164 — `Ack`'s `ack_first` branch (mutant `ack_first`).
- HaNotice.tla:177 — `RecvAck`'s `no_notice` branch (mutant `no_notice`).
- HaNotice.tla:193 — `ChanDown`'s branch without a verdict (mutants `no_notice`, `down_waits`).
- HaNotice.tla:226 — `EndReq`'s `lost_wake` read (mutant `lost_wake`).
- HaNotice.tla:236, HaNotice.tla:237, HaNotice.tla:238 — `IdleCheck`'s `lost_wake` branch (mutant `lost_wake`).

## Bounds

Main: 2 drivers, MaxW 3 writes, MaxGen 1 broker restart; scale: 3 drivers, MaxW 4, MaxGen 2; liveness and the
liveness mutants: 2 drivers, MaxW 2, MaxGen 1. IndInv inductive by Apalache with MaxW fixed at 4 (the verdict numbers
range over `0..MaxW`, a finite set only for a fixed bound, P59), MaxGen free, 2 drivers.

## Model fixes made without a question (cubrid-tla step 7)

- Fairness was one `WF_vars(Sys)` over the disjunction of the system steps: TLC's counterexample kept a busy session's
  `IdleCheck` firing forever while the server never took the broker's ack. Each system step now has its own weak
  fairness, since each is a different thread of the code.
- Mutant `lost_wake` first read the notice and published idle in one step, so the walk could not fall between them
  and the mutant survived; the read and the store are two steps, as in `registry_auto_ready`.
- The verdict's store and the walk were two steps (`RecvAck`, `WakePass`) and a broker without a channel got its verdict
  in a step after the push (`NoticeAfterPush`); the code does each in one lock hold (`registry_mutex` in `ha_close_set`,
  `admission_mutex` in `admission_changed`), so the path tests could not follow paths that put a session step between
  them. They are one step (`SetNotice`): a session's own steps meet the walk's per-binding CAS in an order that ends
  as the walk before or after them (its idle store and verdict read before the walk's store: the walk CASes it; after:
  the session reads the stored verdict and CASes itself; a CAS idle → busy before the walk's CAS: the walk passes a
  busy session, as before the walk). Q5's option (b) became mutant `no_ack` instead of a constant `Opt`.
- `ChanDown` dropped the acks on their way; the server's channel thread reads to the end of the stream, so it now
  happens only after them (`ap = {}`). `Admit` happened with acks on their way; the HANDOFF travels behind the acks the
  broker sent before it, so it now waits for them (`ap = {}`); an ack sent after it ends the same before or after the
  admission (the walk does not touch a busy session). Both showed up as path tests the code could not follow.
- The sessions began `busy` and `EndReq` published idle from any request's end. The code publishes idle only at the
  loop's top with nothing tied to the connection, and a commit on a refusing server ends the connection at its
  boundary reset (`xtran_should_connection_reset`) before that: mutants `no_notice` and `lost_wake` survived their
  path tests, because the code closed the session at the reset where the model kept it idle. The request's end is now
  `EndTran` (the boundary reset on a refusing server, else back to the top: `done`) and the idle store is `EndReq`
  from `done`; sessions start `done`, as the code's sessions do after their first request.
- The design gap the broker-stop fault exposed (a state change while the broker has no channel left its sessions
  waiting for an ack) was not a model error: it became the no-channel rule of D5 and mutant `down_waits`.

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/CBRD-27430-I12/` (fork branch `fold-680`): one path per witness and mutant cfg
(`tools/tla/tla2path`), driven by `ha_notice_driver` in `unit_tests/tla_paths/test_master_adopt_paths.cpp` (the
server of the test process, the broker of `broker_direct.cpp`, c1 an AUTO session, c2 an ON one); `tla_HaNotice.*`
and their `_mc` twins. `mutants/<Mutant>.patch` for each of the eight mutants, proven by `tools/tla/mutant-paths`.

## Trace validation

Instrumented scratch worktree of engine `869cf88731` (branch `fold-680` on fork `a8e768399a`):
`tools/fold-v2/harness/r680/instrument.py`, 49 added lines, none removed. Optdebug install `~/optdebug/CUBRID-680-tla`
(libcubrid `44a76b07ccdbb2aa`), a server on its own port and
its own `CUBRID_TMP`, one read-write broker, two JDBC connections (`trace/R680Trace.java`), the HA changes by
`cubrid changemode` run as the heartbeat's (`CUBRID_TLA_B3_HB`). `trace/run.sh` records a run, `events.py` turns it
into the model's events (each event names its client and outcome; no hidden step; the server's `Hello` lines name each
channel's broker process and are not model steps), `trace/mk.py` builds `traces/`, `HaNoticeTraceData.tla` and the
cfgs.

A first recording on this sha, made without a run's own `CUBRID_TMP`, took a second channel into the run (a broker took
two ADMISSIONs, one of which the run's server never sent): the adoption socket was `/tmp/CUBRID_adopt_<db>`, a name any
process of the user can reach. `run.sh` now gives every run its own `CUBRID_TMP`, as the other fold harnesses do; four
repeated runs with the `Hello` event showed one channel each (two in `down`, the broker's restart).

`RecvAck` and `ChanDown` were first logged after `ha_close_set` returned; its walk wakes the sessions, whose `Close`
could then be logged first, and a recording on `869cf88731` was refused at that `Close` (TRACE.md P32). Both events now
take their time before `ha_close_set`, as `Push` takes its time before its sends; the runs below were recorded after.

| Run | Scenario | Events | Result |
|---|---|---|---|
| `standby` | AUTO broker; both sessions idle; standby (the walk ends both after the ack), c1 parks (refused at the ack), active, c2 parks (acked, admitted) | 41 | accepted |
| `on` | the same with `KEEP_CONNECTION=ON` (D7) | 41 | accepted |
| `down` | the broker stops; standby with no channel (both sessions end at the push, D5's no-channel rule); the broker starts (`ChanUp`, its ack); then as `standby` | 41 | accepted |
| `tran` | c1 holds a transaction across standby: the walk passes it, its commit succeeds and the boundary reset ends it (`EndTran reset=1`, Q3) | 34 | accepted |
| `reject-close-before-ack` | `standby` with a close moved ahead of the ack that ends it | — | refused at event 25 |
| `reject-idle-verdict` | `standby` with an idle check's verdict flipped | — | refused at event 2 |
| `reject-park-acked` | `standby` with the refused park flipped to acked | — | refused at event 28 |

Every action of the refinement map appears in an accepted run except two outcomes whose window is a few instructions
wide: `IdleCheck` with the verdict refusing (a session's idle store after the walk passed it) and `Admit` refused
(the state changing between the park's ack and the admission). The path tests take both (`witness-finished-idle-ends`,
`witness-post-refused`, mutants `no_idle_check` and `lost_wake`).

## Result

2026-12-16, `tools/tla/tla-check docs/tla/CBRD-27430-I12`: `RESULT: OK`, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-I12-20261216-010932-342678`.

| cfg | Expected and got | States (found/distinct) | Depth |
|---|---|---|---|
| `HaNotice` | pass | 684,015 / 181,775 | 28 |
| `HaNotice.scale-3` | pass | 115,570,789 / 24,299,175 (896 s) | 41 |
| `HaNotice.liveness` | pass (C3 `IdleEnds`) | 106,975 / 30,588 | 24 |
| `HaNotice.mutant-no-notice` | liveness | 50,061 / 14,079 | 24 |
| `HaNotice.mutant-lost-wake` | liveness | 98,591 / 31,492 | 14 |
| `HaNotice.mutant-no-idle-check` | liveness | 116,038 / 33,265 | 20 |
| `HaNotice.mutant-down-waits` | liveness | 82,671 / 24,391 | 24 |
| `HaNotice.mutant-close-busy` | violation `NoBusyClose` | 517 / 294 | 6 |
| `HaNotice.mutant-close-any` | violation `CloseOnRefusal` | 31 / 27 | 4 |
| `HaNotice.mutant-ack-first` | violation `NoStaleAck` | 9,334 / 4,264 | 9 |
| `HaNotice.mutant-no-ack` | violation `NoStaleAck` | 1,797 / 957 | 7 |
| `HaNotice.witness-closed` | violation `NotClosed` | 552 / 320 | 7 |
| `HaNotice.witness-away` | violation `NotAway` | 2,233 / 1,166 | 7 |
| `HaNotice.witness-closed-while-down` | violation `NotClosedWhileDown` | 642 / 364 | 7 |
| `HaNotice.witness-post-refused` | violation `NotPostRefused` | 5,410 / 2,635 | 8 |
| `HaNotice.witness-finished-idle-ends` | violation `NotFinished` | 944 / 520 | 7 |
| `HaNoticeTrace.witness-trace-standby` / `-on` / `-down` | violation `TraceNotDone` (whole run consumed) | 42 / 42 | 42 |
| `HaNoticeTrace.witness-trace-tran` | violation `TraceNotDone` | 35 / 35 | 35 |
| `HaNoticeTrace.reject-close-before-ack` / `-idle-verdict` / `-park-acked` | pass (refused at events 25 / 2 / 28) | 25 / 2 / 28 | — |

Apalache: `HaNotice.apalache-indinv` passes (IndInv inductive, MaxW 4, MaxGen free, 2 drivers). TLAPS: 요청 없음.

Spec sha256 (`summary.txt`):

```
cdc6fa217b63f877e41887f6218edcc72607a021e14b43cc2b21ca6515c79f4f  HaNotice.tla
c49dfe71cada4e4dbb747e568765497d8118d8d3bcd978e5fa358d1d41ec27c0  HaNoticeTrace.tla
075217c827a75d15dc6e4970755959475de456f9df530b69cc7e704054e8cee6  HaNoticeTraceData.tla  (the record run's; rebuilt after, below)
```

`HaNoticeTraceData.tla` was rebuilt from the runs recorded on `869cf88731` after the record run: `tools/tla/tla-check
--only 'HaNoticeTrace*'` run `CBRD-27430-I12-20261216-015050-712165`, 0 failed (the seven trace cfgs of the table
above, same states and depths), `HaNoticeTraceData.tla`
`6deea90470c677c4ebb902574ac70e8a85a9e6b72b3891e6448c1cd21510f5fa`; `HaNotice.tla` and `HaNoticeTrace.tla` unchanged.

Engine: `869cf88731` (fork `a8e768399a` + this change); trace build `~/optdebug/CUBRID-680-tla` (libcubrid
`44a76b07ccdbb2aa`).
