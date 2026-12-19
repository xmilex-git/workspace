# CBRD-27430 isolation — one broker, several databases: a stalled server holds up only its own database (#675, I3)

Map ticket [I3 DB 끼리의 격리](https://github.com/xmilex-git/workspace/issues/675), part of the
[CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). ADR 0084 lists "DB 끼리의 격리(DB 별 접속 수·초당
접속 수·접근 제어)" among what the fold adds before the merge (design 7장 "여러 DB를 함께 맡을 때의 격리").

Code read at fork `cas-fold-v2` `29d7f767cc` (worktree `~/dev/cubrid-worktree/cas-fold-v2-675`), with the per-database
seat wait of #672 read in its worktree `cas-fold-v2-672` (uncommitted on `704f54c670`). The lane does not exist yet:
`Dispatch` is the design the code must refine; today's shape is its mutant `one_dispatcher`.


Measured (`tools/fold-v2/harness/r675/i3-probe.sh`, one broker MIN=MAX_NUM_APPL_SERVER=3 in front of `i3a675` and
`i3b675`; develop `7ccb5bc867` optdebug fingerprint `2036fefc74a1`, fold `29d7f767cc` optdebug `333ff6c348c4`):

| Case | develop | fold 29d7 |
|---|---|---|
| ISO0: server A SIGSTOPped, 1 connection to A, then B's connect | 0.33 s | 4.63 s |
| ISO1: the same with 3 connections to A | 6.0 s (all 3 CAS held by A) | 19.6 s |
| ISO2: A stopped, broker restarted, B's first connect | 0.47 s | 10.2 s |
| ACL: `[broker] ACCESS_CONTROL=ON`, file `[%B1] i3a675:*:<10.9.9.9>`, connect from 192.168.6.35 | A and B -10018 | A and B connect |

Decisions (orchestrator, grill round 1 answers 2026-12-14):

- Q1 yes: one dispatch lane per database (a thread made at the database's first connection, kept for the broker's
  life); claims C1 and C2 with C2's environment assumption as written below.
- Q2 yes: with no channel, the receiver dials every listening server at once and acks as soon as one that takes the
  broker's type answers (`recv_serial` and `recv_all` are the rejected shapes).
- Q3 yes: RESYNC per database: a lane re-syncs only its own server and waits for no other; B4 C1 now names the
  server not yet re-synced (`resync_all` is the rejected shape).
- Q4 yes: the per-database bound is the existing `JOB_QUEUE_SIZE` over the lane's queue plus that database's seat
  wait; a connection over it is refused with `CAS_ER_FREE_SERVER` after the ack (one #662 spec-change line); the
  broker-wide job-queue check stays. An SSL driver that named its database (#674) is past `SRV_CON_SSL_DBNAME_REQUEST`
  there and reads the refusal behind `SRV_CON_SSL_ERROR_FOLLOWS` (`reject_client`).
- Q7 yes: the role is already sent by ADMISSION; telling a broker of group nodes belongs to I12 (#680).
- Q5 (user 2026-12-14): no per-database connection count and no connections-per-second limit; the server's
  `max_clients` bounds a database's sessions (CBRD-27430-seats).
- Q6 (user 2026-12-14): the broker conf's `ACCESS_CONTROL`, `ACCESS_CONTROL_FILE`, `ACCESS_CONTROL_DEFAULT_POLICY` are
  the only source; the server parameters `cas_access_control*` go. Q8 (orchestrator 2026-12-15, (B)): a session attaches its
  broker's shared memory for its one check before login and calls develop's `access_control_check_right` (ADR 0061
  고침 2026-12-15); `CBRD-27430-B2` `AclTable` goes. Not modeled here: the check is one step of a session before its login, outside the dispatch.

The lane is keyed by the database the connection is routed to: an SSL health check (#674, fork `c5bfd9b0c5`,
`ssl_health_check_db`) is resolved to its route before it enters a lane, as a plain connection's name is read by the
peek thread before `park_complete`.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `NoCrossWait` | safety | A broker thread that waits on a server (its channel's dial, RESYNC, a HANDOFF's reply) holds and has queued only connections of that server's database. | #675 resolution 1 ("한 DB 가 … 한계에 닿아도 같은 브로커의 다른 DB 는 접속을 받는다"); design 7장 "한 DB의 서버가 내려가 있을 때 … 다른 DB의 접속은 영향받지 않는다"; round 1 Q1 (yes, 2026-12-14) |
| C2 | `BAnswered` (Dispatch.live) | liveness | Every connection of database B gets its answer (handed, refused, or lost to a timed-out handoff) whatever the server of A does. Environment: B's server answers every request within `connection_timeout` (weak fairness on its replies); A's server and the timeouts get no fairness; the drivers connect and the broker's threads run (weak fairness). | the same; round 1 Q1, Q2 (yes, 2026-12-14, with the environment assumption) |
| C3 | `Bound`, `NoCrossReject` | safety | The broker holds at most `JOB_QUEUE_SIZE` connections of one database, and refuses a connection for that bound only when its own database holds that many. | round 1 Q4 (yes, 2026-12-14); develop's per-broker job queue (`broker.c` receiver, `JOB_QUEUE_SIZE`) |

Well-formedness (IndInv conjuncts, not claims): `OneAnswer` (a connection is held by one lane until its answer; a
channel carries one HANDOFF at a time, `channel_request`'s `request_mutex`, `broker_direct.cpp:701`), `LaneShape`,
`HandoffShape`, `DialShape`, `RecvShape`, `OwnServer`.

Witnesses: `NotBWhileAStuck` (a connection of B is handed while one of A is held), `NotLost` (a HANDOFF whose reply
timed out leaves its connection with the server, #696), `NotRefusedPreAck` (with every server refusing the broker's
type the receiver refuses before the ack).

Not claimed: the order in which one database's connections are handed (the seat wait order is `CBRD-27430-seats`
C6b); the token table (B4 C1, widened by round 1 Q3 to a server not yet re-synced); access control (Q6, Q8: develop's check against the broker's own table; `CBRD-27430-B2` `AclTable` retired); a connection of A eventually answered (#696:
`connection_timeout` ends its wait).

## Refinement map

Code: engine commit `e4090f09fe` on fork `cas-fold-v2` `799d70c342` (worktree `~/dev/cubrid-worktree/cas-fold-v2-675`,
`src/broker/broker_direct.cpp`, `src/broker/broker.c`).

| Variable | Code | Writers and protection |
|---|---|---|
| `st` | the job: `receiver_thr_f` → `brd_park_client` (ack) → peek thread → `park_complete` → `job_queue` → `dispatch_thr_f` → `brd_route_job` → the lane's queue → `lane_run` → `brd_dispatch_job` | receiver thread, peek thread, dispatch thread (routing only), the database's lane |
| `ch`, `dialer`, `synced` | `manager.channels`, `channel_get_or_dial` (HELLO, RESYNC, publish), `manager.dial_mutexes` (one per database) | the database's dial mutex, `channels_mutex` |
| `hreq` | the HANDOFF out on a channel: `channel_request` holds `request_mutex` until the reply or the timeout | `request_mutex` |
| `wk`, `wcur`, `wsrv` | `lane` (`jobs`, `busy`) and the lane's thread in `brd_dispatch_job` | the lane's mutex; the lane alone |
| `recv`, `recvc`, `rtried` | `receiver_thr_f` → `no_server_admits`: with no live channel, `listening_databases` and a dial thread each (`dial_race`) | the receiver thread; `dial_race.mutex` |
| `badReject` | ghost | — |

| Action | Code | One step because |
|---|---|---|
| `Arrive(c)` | `brd_park_client` → `no_server_admits`: a live channel that takes the type acks at once; every live channel refusing refuses before the ack; with no live channel, one dial thread per listening server (`std::thread (dial).detach ()`) | the receiver reads `channels` under `channels_mutex`; the dial threads are started together |
| `RecvGo` | `race->cv.wait` ends as soon as one dial thread found a server that takes the type, or every dial ended; then the ack or the refusal | one wait under `dial_race.mutex` |
| `RouteStep(c)` | `brd_route_job`: the lane of the database (made at its first job when its adoption socket exists), the bound `jobs.size () + busy + waits[db].jobs.size () < job_queue_size`, push, or `reject_client (CAS_ER_FREE_SERVER)` | the dispatch thread never waits on a server; the push under the lane's mutex |
| `TakeC(w, c)` | `lane_dispatch_one` → `brd_dispatch_job`: `channel_get_or_dial` (the database's dial mutex: a dial out by the receiver's thread is waited for), then `channel_request (HANDOFF)` | the request leaves under `send_mutex`; the wait for the reply is the next step |
| `Reply(x, ok)` | `channel_reader_run` delivers HELLO_ACK/RESYNC_REPLY (the dial publishes the channel) or HANDOFF_ACK/REJECT and signals `reply_cv` | one reply under `reply_mutex` |
| `Timeout(x)` | `reply_cv.wait_for` expired → `channel_kill`; the fd of a HANDOFF already went over (`fd_transferred`) | `connection_timeout` (`PRM_ID_TCP_CONNECTION_TIMEOUT`, default 5 s) |
| `Resume(w)` | the lane goes on after the reply, the failed dial (`reject_client_no_server`), or its dial mutex free | the lane's own thread |
| `Done` | every driver answered | model end |

Callers of the entry points: `brd_route_job` ← `dispatch_thr_f` (direct mode); `lane_dispatch_one` ← `lane_run`, `bridge_brd_lane_run_one` (unit tests); `no_server_admits` ← `brd_park_client`, `bridge_brd_admits`; `channel_get_or_dial` ← `brd_dispatch_job`, the receiver's dial threads, `dial_listening_servers` (`control_broadcast`, `control_status`), `bridge_brd_dial`. Exit paths with no model step: a database with no adoption socket is refused by `brd_route_job` before any lane (`reject_client_no_server`, fault table); a connection put to its database's seat wait leaves this model (`CBRD-27430-seats`).

## Fault table

| Fault | Here |
|---|---|
| error return | a failed dial (no server listens: `connect` fails at once) refuses the connection (`Resume`, `reject_client_no_server`); a HANDOFF_REJECT is `Reply(x, FALSE)` |
| interrupt / query cancel | not applicable: no query runs in the broker's dispatch |
| lock timeout, deadlock victim | not applicable: no lock manager lock; the broker's mutexes are taken in one order (`dial_mutex` → `channels_mutex`; `request_mutex` → `send_mutex` → `reply_mutex`) |
| conditional latch failure | not applicable: no page |
| OOM | `channel_get_or_dial`'s `bad_alloc` is a failed dial (`Resume` refuses) |
| crash / `kill -9` | a dead server is a channel whose reader sees EOF: `Timeout(x)`'s effect (channel gone, a HANDOFF's fd with the dead server); the broker's own death ends every lane (B1a) |
| spurious wakeup | `reply_cv.wait_for` takes a predicate (`replied`): not modeled |
| concurrent DML, vacuum, checkpoint, HA log apply, nested statement | not applicable: no database state |
| a stalled server (SIGSTOP, a long stall) | `Reply(A, _)` has no fairness and `Timeout` has none either: A may never answer |
| HA state change | `Refusing` (the servers that refuse the broker's type, as their ADMISSION said): `witness-refused-pre-ack` |

## Mutants

| cfg | Mutant | Fails | Claim |
|---|---|---|---|
| `mutant-one-dispatcher` | one dispatch thread for every database (today's code) | `NoCrossWait` | C1 |
| `mutant-one-dispatcher-live` | the same | `BAnswered` | C2 |
| `mutant-global-dial` | one `dial_mutex` for every database (today's `:893`) | `NoCrossWait` | C1 |
| `mutant-resync-all` | the first dispatch dials every listening server before its own (today's `resync_pending` → `dial_listening_servers`) | `NoCrossWait` | C1 |
| `mutant-recv-serial` | the receiver dials the servers one after another (today's `no_server_admits`) | `BAnswered` | C2 |
| `mutant-recv-all` | the receiver waits for every dial, not the first server that takes the type | `BAnswered` | C2 |
| `mutant-no-bound` | no bound per database | `Bound` | C3 |
| `mutant-shared-bound` | one bound for the whole broker (today's job queue) | `NoCrossReject` | C3 |

## Dead expressions

Every line below is a branch only a mutant or a non-default constant takes; the main cfgs run `Mutant = "none"`,
`Refusing = {}`.

| Line | Why |
|---|---|
| Dispatch.tla:79 | `Route`'s refusal for the bound: a database holds more connections than `QMax` only in the main cfg (QMax 1, two connections of A), `mutant-no-bound` and `mutant-shared-bound`; `live` and `scale-4` have QMax 2 and two connections per database |
| Dispatch.tla:80 | the same |
| Dispatch.tla:85 | `StartDial` at its `recv_serial` and `resync_all` call sites (lines 101, 122, 146): mutant-only; the call in `Take`'s own dial fires |
| Dispatch.tla:96 | every server refuses the type: `Refusing = {}` in the main cfgs; `witness-refused-pre-ack` takes it |
| Dispatch.tla:99 | `recv_serial` only |
| Dispatch.tla:101 | `recv_serial` only |
| Dispatch.tla:117 | `recv_serial` only |
| Dispatch.tla:118 | `recv_serial` only |
| Dispatch.tla:122 | `recv_serial` only |
| Dispatch.tla:123 | `recv_serial` only |
| Dispatch.tla:124 | `recv_serial` only |
| Dispatch.tla:146 | `resync_all` only |
| Dispatch.tla:147 | `resync_all` only |
| Dispatch.tla:152 | `global_dial` only |
| Dispatch.tla:153 | `global_dial` only |
| Dispatch.tla:201 | `Resume` after a `lock` wait: `global_dial` only |

## Trace validation

Instrumented build of `e4090f09fe` (worktree `~/dev/cubrid-worktree/cas-fold-v2-675-tla`, diff
`tools/fold-v2/harness/r675/trace/instrumented.diff`: the TokenTable lines of `r673/trace/instrumented.diff` ported, a
thread id on every broker line, and `IArrive`, `IRDial`, `IRecvGo`, `IRoute`, `IHandoff`, `IReply`, `ITimeout`, `IDone`),
install `~/optdebug/CUBRID-cas-fold-v2-675-tla`, runs by `tools/fold-v2/harness/r675/trace/run.sh <name> <scenario>`
(a socket directory of its own: another session's server in the shared one was a third database in a first
recording), converted by `tools/fold-v2/harness/r675/events_dispatch.py`, cfgs by `tools/fold-v2/harness/r675/trace/mk.py`.
A connection is named by its client port in order of arrival; a run over a broker restart is checked from the last
start; a lane's `Resume` is written from the lines around it (before its HANDOFF when it dialed first, at its `IDone`).

| Run | Covers |
|---|---|
| `iso` | `Arrive` with the receiver's dials of both servers, `RecvGo`, `RouteStep`, `TakeC` (dial and handoff), `Reply`, `Resume`; a connection of B handed while one of A waits on A's stopped server |
| `drestart` | the broker restarted while A's server is stopped: the receiver's dial of A times out (`Timeout`) while B's answers and B's connection is handed; A's connection after SIGCONT dials A again |
| `stall` | a HANDOFF to A's stopped server past `connection_timeout`: `Timeout`, the connection lost (#696), the next connection of A dials again |
| `full` | `JOB_QUEUE_SIZE=2` with A stopped: A's third connection is refused at `RouteStep`, B's is handed |

Rejected runs: `b-behind-a` (the handoff of B's connection moved after A's reply), `timeout-other-db` (the timeout of
A's HANDOFF logged as B's). Not reached by a run: `RecvGo`'s refusal (every server refusing the broker's type).

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_dispatch_paths.cpp` (engine), items `tla_Dispatch*` from
`unit_tests/tla_paths/CBRD-27430-isolation/*.path`: one per witness and mutant cfg, `witness-finished-live` for the
liveness cfg (`NotFinished`: every connection answered), the four recorded runs and the two rejects. The broker's code
runs in the test process; each database's server is a stub on its adoption socket that answers a request only at the
path's `Reply`, and at `Timeout` closes the channel: the code then takes the branch of a request that failed (the
same return of `channel_request` as after `connection_timeout`, whose wait the test does not sit out). Actors: the
receiver `r` (`bridge_brd_admits`, parked at `isl.recv.dialing` once its dial threads started), the dispatch thread
`rt` (`brd_route_job`), the lanes `lA`, `lB` (`bridge_brd_lane_run_one`: `UNIT_TEST_CHOICE ("isl.route.no_thread")`
keeps the lane without its own thread; parked at `isl.chan.wait` after a request left, gated by
`UNIT_TEST_CHOICE ("isl.chan.park")` so no other spec's actors park there, and at `brd.disp.channel` after a dial).
The receiver's dial threads are the code's own and park nowhere. Compared after every step: the live channels and
the connections each lane holds (`bridge_brd_lane_held`: its queue and the one it works on), and the receiver's answer.
Mutant patches: `unit_tests/tla_paths/CBRD-27430-isolation/mutants/<Mutant>.patch`, one per value of `Mutant`.

## Bounds

`Conns = {a1, a2, b1}` (two connections of A so a lane holds one while another queues, one of B), `QMax` 1 and 2;
scale `Conns = {a1, a2, b1, b2}`, `QMax = 2`. Two databases (the claims are about one other database; a third adds
lanes that wait on their own servers). IndInv: Apalache over every `QMax` in 1..3 and every `Refusing`, `Slow`.

## Result

2026-12-15, on the implementation (engine `e4090f09fe` .. `3b6d442655` on fork `cas-fold-v2` `799d70c342`):
`tools/tla/tla-check docs/tla/CBRD-27430-isolation` → `RESULT: OK`, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-isolation-20261215-114456-620407`. Dispatch 20,043 states (5,598 distinct) depth
23; scale-4 259,455 (62,043) depth 29; live 8,266 (2,465) depth 23; 8 mutants (4 safety, 3 liveness lassos, the
one-dispatcher liveness) and 4 witnesses as expected; 4 recorded runs accepted, 2 rejects refused; `apalache-indinv`
PASS (every `QMax` in 1..3, every `Refusing`, `Slow`). TLAPS 요청 없음. Trace validation on the instrumented build of
`e4090f09fe` (Trace validation above).

Earlier: 2026-12-14, on the round-1 design (decisions still open): `tools/tla/tla-check docs/tla/CBRD-27430-isolation` →
`RESULT: OK`, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-isolation-20261214-204128-2893731`. Dispatch 12,990 distinct states (3,746) depth 20; scale-4 167,485
(41,636) depth 25; live 5,432 (1,686) depth 20; 8 mutants and 3 witnesses as expected; `apalache-indinv` PASS (every
`QMax` in 1..3, every `Refusing`, `Slow`). TLAPS 요청 없음. trace-exempt (design before implementation).
