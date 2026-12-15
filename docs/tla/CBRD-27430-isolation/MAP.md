# CBRD-27430 isolation — one broker, several databases: a stalled server holds up only its own database (#675, I3)

Map ticket [I3 DB 끼리의 격리](https://github.com/xmilex-git/workspace/issues/675), part of the
[CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). ADR 0084 lists "DB 끼리의 격리(DB 별 접속 수·초당
접속 수·접근 제어)" among what the fold adds before the merge (design 7장 "여러 DB를 함께 맡을 때의 격리").

Code read at fork `cas-fold-v2` `29d7f767cc` (worktree `~/dev/cubrid-worktree/cas-fold-v2-675`), with the per-database
seat wait of #672 read in its worktree `cas-fold-v2-672` (uncommitted on `704f54c670`). The lane does not exist yet:
`Dispatch` is the design the code must refine; today's shape is its mutant `one_dispatcher`.

trace-exempt: design before implementation (#675 lands after #672 and #674); trace validation of the implementing build replaces this line when the code lands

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
C6b); the token table (B4 C1, widened by round 1 Q3 to a server not yet re-synced); access control (Q6 moves where its settings come from,
not the load and check that `CBRD-27430-B2` `AclTable` verified); a connection of A eventually answered (#696:
`connection_timeout` ends its wait).

## Refinement map

| Variable | Code | Writers and protection |
|---|---|---|
| `st` | the job: `receiver_thr_f` → `brd_park_client` (`broker_direct.cpp:1615`) → peek → `park_complete` → `job_queue` → `brd_dispatch_job` (`:1771`) | receiver thread, peek thread, dispatch thread (proposed: the database's lane) |
| `ch`, `dialer`, `synced` | `manager.channels` (`:325`), `channel_get_or_dial` (`:890`, HELLO `:960`, RESYNC `:972`), `resync_pending` (`:315`) | `dial_mutex` (`:327`, proposed per database), `channels_mutex` |
| `hreq` | the HANDOFF out on a channel: `channel_request` (`:692`) holds `request_mutex` until the reply or the timeout (`:812-830`) | `request_mutex` |
| `wk`, `wcur`, `wsrv` | today the one `dispatch_thr_f` (`broker.c:1304`); proposed: one lane thread per database | the lane alone |
| `recv`, `recvc`, `rtried` | `receiver_thr_f` → `no_server_admits` (`broker_direct.cpp:1250`), its `dial_listening_servers` (`:1221`) | the receiver thread |
| `badReject` | ghost | — |

| Action | Code | One step because |
|---|---|---|
| `Arrive(c)` | `brd_park_client`: `no_server_admits`; with no channel the listening servers are dialed (proposed: in their lanes, all at once) | the receiver reads `channels` under `channels_mutex`; the ack follows |
| `RecvGo` | the receiver goes on once a server that takes the type is live (proposed); today `no_server_admits` returns after `dial_listening_servers` dialed every server in turn | one read of `channels` |
| `Route(c)` | proposed: the dispatch thread moves the job to its database's lane queue, or refuses it at that database's bound (`JOB_QUEUE_SIZE`, Q4) | the lane queue under its mutex |
| `Take(w)` | `brd_dispatch_job` in the lane: `channel_get_or_dial`, then `channel_request (HANDOFF)` | the request leaves under `send_mutex`; the wait for the reply is the next step |
| `Reply(x, ok)` | `channel_reader_run` (`:543`) delivers HELLO_ACK/RESYNC_REPLY or HANDOFF_ACK/REJECT and signals `reply_cv` | one reply under `reply_mutex` |
| `Timeout(x)` | `reply_cv.wait_for` expired → `channel_kill` (`:678`); the fd of a HANDOFF already went over | `connection_timeout` (`PRM_ID_TCP_CONNECTION_TIMEOUT`, default 5 s) |
| `Resume(w)` | the lane goes on after the reply, the failed dial (`reject_client_no_server`), or the free `dial_mutex` | the lane's own thread |
| `Done` | every driver answered | model end |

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
| Dispatch.tla:79 | `Route`'s refusal at the call site in `RecvGo`'s `recv_serial` branch (line 117): mutant-only; the call site in `Arrive` fires |
| Dispatch.tla:80 | the same call site |
| Dispatch.tla:81 | the same call site |
| Dispatch.tla:85 | `StartDial` at its `recv_serial` and `resync_all` call sites (lines 101, 121, 141): mutant-only; the call in `Take`'s own dial fires |
| Dispatch.tla:96 | every server refuses the type: `Refusing = {}` in the main cfgs; `witness-refused-pre-ack` takes it |
| Dispatch.tla:99 | `recv_serial` only |
| Dispatch.tla:101 | `recv_serial` only |
| Dispatch.tla:117 | `recv_serial` only |
| Dispatch.tla:121 | `recv_serial` only |
| Dispatch.tla:122 | `recv_serial` only |
| Dispatch.tla:123 | `recv_serial` only |
| Dispatch.tla:127 | the receiver refuses after its wait when no server took the type: `Refusing = {}`; `witness-refused-pre-ack` takes it |
| Dispatch.tla:141 | `resync_all` only |
| Dispatch.tla:142 | `resync_all` only |
| Dispatch.tla:147 | `global_dial` only |
| Dispatch.tla:148 | `global_dial` only |
| Dispatch.tla:192 | `Resume` after a `lock` wait: `global_dial` only |

## Bounds

`Conns = {a1, a2, b1}` (two connections of A so a lane holds one while another queues, one of B), `QMax` 1 and 2;
scale `Conns = {a1, a2, b1, b2}`, `QMax = 2`. Two databases (the claims are about one other database; a third adds
lanes that wait on their own servers). IndInv: Apalache over every `QMax` in 1..3 and every `Refusing`, `Slow`.

## Result

2026-12-14, on the round-1 design (decisions still open): `tools/tla/tla-check docs/tla/CBRD-27430-isolation` →
`RESULT: OK`, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-isolation-20261214-204128-2893731`. Dispatch 12,990 distinct states (3,746) depth 20; scale-4 167,485
(41,636) depth 25; live 5,432 (1,686) depth 20; 8 mutants and 3 witnesses as expected; `apalache-indinv` PASS (every
`QMax` in 1..3, every `Refusing`, `Slow`). TLAPS 요청 없음. trace-exempt (design before implementation).
