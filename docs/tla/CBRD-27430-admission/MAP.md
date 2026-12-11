# AdmissionPush — refinement map and record

CBRD-27430 (CAS fold, PR 7837), map ticket [#650](https://github.com/xmilex-git/workspace/issues/650): a broker
turns a driver away where the driver waits for the ack of its header, on the admission verdicts its servers
pushed to it. Decision: ADR 0078 (user, 2026-12-04). Engine: fork branch `cas-fold-v2`, coordinates at the commit
named in `## Result`.

Measured before the design (ticket comment 7385463727): a JDBC driver goes to its next altHost only on a refusal
in the place of the header's ack; after the ack a CAS error -10017 or a close moves a CCI driver only, a DBMS
error -677 moves neither.

The verdict itself (which broker type a server refuses in which HA state) is `HaGate`'s `AdmitMatchesTable`
(`docs/tla/CBRD-27430-B3`); here it is one boolean per server, `st[s]`: "the server refuses this broker's type
now". The code computes it for all six broker types with the same function (`admission_refused_types` calls
`admission_check`), one bit each; a broker reads its own bit.

## Claim and sources

| Id | Claim | Kind | Source |
|---|---|---|---|
| C1 | When nothing of a server is on its way (no changer between its write and its send, an empty wire, the channel in the broker's table), the broker's copy is the server's verdict | safety | ADR 0078 decision 1 ("the last ADMISSION a channel gets is of the last state") |
| C2 | No session is set up on a server that refuses its type, whatever the broker's copy says | safety | ADR 0078 decision 3, ADR 0063 statement 4 |
| C3 | The broker refuses at the ack only when every server it has a channel to refuses its type, or when no server is up; never while a server whose copy is settled takes the type | safety | ADR 0078 decision 2, the limit "one server takes the type: the ack is sent" |
| C4 | The copies settle: after the last state change every channel in the table carries its server's verdict | liveness | ADR 0078 decision 1; fairness: a thread that took `admission_mutex` sends and releases, the reader reads what is on the wire |

## Refinement map (model -> code)

| Model | Code (`file`:function, symbol) | One step because |
|---|---|---|
| `st[s]` | `server_support.c`: `ha_Server_state`, `ha_Repl_delay_detected` (and the fixed `HA_GET_MODE ()`), through `adoption.cpp:admission_refused_types` | read without a lock by the pushers; written under `CSECT_HA_SERVER_STATE` (the state) or by the one thread that detects the delay |
| `Write(s, t)` | `server_support.c:css_transit_ha_server_state` (`ha_Server_state = new_state`), `css_change_ha_server_state` (force: `ha_Server_state = state`), `css_set_ha_repl_delayed` / `css_unset_ha_repl_delayed` | one assignment; a call may assign more than once before its push (`pc` stays `push`) |
| `pc[s][t] = "push"` | the call of `cubconn::adoption::admission_changed ()` still ahead: `css_change_ha_server_state` and `css_notify_ha_log_applier_state` after `csect_exit`, `css_check_ha_server_state_for_client` after its transit, the two delay setters after their assignment | — |
| `LockRead(s, t)` | `adoption.cpp:admission_changed`: `admission_mutex` taken, the channels with `hello_done` listed under `channels_mutex`, `admission_refused_types ()` | the mutex acquire and the unlocked read of the state are merged: a write commutes with the acquire (it does not need the mutex), so every interleaving of the split steps has the same end as one of the merged step |
| `tg[s][t]` | the `brokers` vector of `admission_changed` (shared pointers of the listed channels) | local to the call |
| `Send(s, t)` | `adoption.cpp:admission_changed`: `send_message (.., msg_op::ADMISSION, ..)` per listed channel, the mutex released at the end of the block | the sends are under `admission_mutex`; a send to a channel that died fails on `fd < 0` under its `send_mutex` (`tg` cleared by `ChanDie`) |
| `mx[s]` | `adoption.cpp`: `manager::admission_mutex` | — |
| `Dial(s)` | `broker_direct.cpp:channel_get_or_dial`: connect and the `HELLO` request | single-flight under `dial_mutex` |
| `HelloAck(s)` | `adoption.cpp:channel_thread_run` case `HELLO`: `HELLO_ACK` sent, `hello_done.store (true)` | the channel thread is the only writer of `hello_done` |
| `HLockRead(s)`, `HSend(s)` | the same case: `admission_mutex`, `admission_refused_types ()`, `send_message (.., ADMISSION, ..)` | as `LockRead` / `Send` |
| `Publish(s)` | `broker_direct.cpp:channel_get_or_dial`: the `RESYNC_REPLY` arrived, `m.channels[db_name] = ch` | the server's channel thread answers `RESYNC` after it finished `HELLO`, and the broker's reader takes the wire in order, so the first `ADMISSION` is in `refused_types` before the channel is in the table (`qn[s] = 0` at this step: what is sent later than the reply is a later step of the model) |
| `qa`, `qb`, `qn` | the AF_UNIX stream of the channel, server to broker | FIFO; two slots: a full wire blocks `send_all` |
| `Deliver(s)` | `broker_direct.cpp:channel_reader_run`: `msg_op::ADMISSION`, `ch->refused_types.store` | one atomic store by the channel's only reader |
| `cache[s]` | `broker_direct.cpp`: `channel::refused_types` (the bit of `admission_type_bit (access_mode, replica_only_flag)`) | atomic |
| `ChanDie(s)` | the channel's end with the server up: the broker stops or kills the channel (`channel_kill`), the reader erases it from `m->channels`; the server's `channel_thread_run` ends at `channel_done` | the two ends are one step: after the broker's end nothing reads the wire, and the server's sends into it change nothing the broker sees |
| `Stop(s)` | `adoption.cpp:stop` (`stopping`), the server's threads end | `admission_changed` returns at `stopping`; what is on the wire stays readable |
| `Notice(s)` | `broker_direct.cpp:channel_reader_run`'s end: `m->channels.erase` | under `channels_mutex` |
| `Start(s)` | `adoption.cpp:start` | — |
| `Park(c)` | `broker_direct.cpp:brd_park_client` -> `no_server_admits`: the loop over `m.channels` under `channels_mutex`; the ack (`send_all` of 0) or `send_error_code_to_driver (.., CAS_ER_FREE_SERVER, ..)` | the copies are read under one hold of `channels_mutex`; each is an atomic the reader may store between two reads, which is `Deliver` before or after this step for that server (the servers' copies are independent) |
| `ParkNoChan(c)` | `no_server_admits`: no live channel, `dial_listening_servers`, still none | the dial is `Dial` .. `Publish`; with a server up the step waits for them |
| `cd[c]` | the database name of the driver's db_info, read by the peek thread after the ack | — |
| `Admit(c)` | `broker_direct.cpp:brd_dispatch_job` (no channel: `reject_client_no_server`, -677), `driver_session.cpp:driver_session_run` `admission_check (params.client_type, css_ha_server_state (), ..)` | the session's read of the state; `HaGate`'s `Admit` |
| `Retry(c)` | the driver connects again | — |
| `badAdmit`, `falseRef`, `falseNoSrv` | ghosts | — |

Callers of the entry points: `admission_changed` — the five sites above (code-index `callers`); `brd_park_client` —
`broker.c:receiver_thr_f`; `no_server_admits` — `brd_park_client` only. A session's later refusal at registration
(`ERR_CSS_ERROR_FROM_SERVER`, to-be-standby after the admission check) is `HaGate`'s `Register`, not a step here.

## Properties

| Property | Claim | Where |
|---|---|---|
| `QuietAgree` | C1 | invariant, conjunct of `IndInv` |
| `NoBadAdmit` | C2 | invariant, conjunct of `IndInv` |
| `NoFalseRefusal` | C3 | invariant, conjunct of `IndInv` |
| `Converges` | C4 | PROPERTY of `AdmissionPush.liveness` under `FairSpec` (`WF_vars(Sys)`) |
| `IndInv` | C1–C3 | TLC on every reachable state (main, two-servers, scale), `IndInv /\ Next => IndInv'` by Apalache |

## Fault table

| Fault | Modeled |
|---|---|
| error return | a failed `send_message` is a send to a dead channel (`Send` with `tg` cleared); `admission_changed` has no other call that fails |
| interrupt / query cancel | not applicable: no loop of the mapped code checks an interrupt |
| lock timeout, deadlock victim | not applicable: `admission_mutex`, `channels_mutex` and `send_mutex` are taken in that order by `admission_changed` and the HELLO case and never the other way round (`handle_resync` takes `send_mutex` -> `registry_mutex`, no admission lock) |
| conditional latch failure | not applicable |
| OOM | `brokers.push_back` throws in a process that is out of memory: not modeled (the server aborts) |
| crash / `kill -9` | `Stop` (server), `ChanDie` (broker); nothing durable |
| spurious wakeup | not applicable: no condition wait |
| concurrent state changes | two changers per server (`Changers`), `Write` enabled while another holds the mutex |
| a wire that is full | `Enq` blocks at two slots |
| a broker that does not read its channel | `Deliver` has fairness only in `FairSpec`; in `Spec` the copy may stay behind for ever and C2 still holds |
| vacuum, checkpoint, page flush, HA log apply, nested statement | not applicable: no page, no snapshot |
| `dial_listening_servers` fails for a server that is up (a hung server) | not modeled: the broker refuses at the ack although a server is up; the driver goes to its altHost, as it did when a CAS could not connect |

Fairness: `Converges` needs weak fairness on the pushers' and the reader's steps (`Sys`). The code gives it: a thread
inside `admission_mutex` only sends and returns, `std::mutex` hands the lock to a waiter when it is released, the
reader blocks in `recv`. No fairness on state changes, channel deaths, stops or clients.

## Mutants

| cfg | Mutant | Claim | Expected |
|---|---|---|---|
| `mutant-no-push` | a state change is not followed by `admission_changed` | C1 | `QuietAgree` |
| `mutant-no-push-live` | the same | C4 | liveness |
| `mutant-no-mutex` | `admission_changed` reads and sends without `admission_mutex` (two changers send in the other order) | C1 | `QuietAgree` |
| `mutant-no-hello-push` | no `ADMISSION` after `HELLO_ACK` | C1 | `QuietAgree` |
| `mutant-hello-no-mutex` | the HELLO case reads and sends without the mutex | C1 | `QuietAgree` |
| `mutant-no-backstop` | the session is set up without its own admission check | C2 | `NoBadAdmit` |
| `mutant-any-refuse` | the broker refuses when any server refuses (two servers) | C3 | `NoFalseRefusal` |
| `mutant-no-dial` | with no channel the broker refuses without dialing | C3 | `NoFalseRefusal` |

## Witnesses

| cfg | Reached |
|---|---|
| `witness-ack-refused` | a refusal at the ack on the servers' verdicts |
| `witness-no-server-refused` | a refusal at the ack with no server up |
| `witness-post-ack-refused` | a refusal after the ack: the copy was older than the state |
| `witness-admitted` | a session set up |
| `witness-acked-then-no-server` | the ack, then no server for the database (-677) |
| `witness-one-of-two-refuses` | two servers, both settled, one refuses: the ack is sent and that database's refusal comes after it (the accepted limit of ADR 0078) |

## Dead expressions

None: every pass cfg evaluated every sub-expression of `AdmissionPush.tla` (the mutant branches are `IF Mutant = ..`
conditions whose both arms the main cfg reads).

## Bounds

| cfg | Servers | Changers | Clients | MaxW (state changes) | MaxGen (stops and channel deaths per server) |
|---|---|---|---|---|---|
| `AdmissionPush` | 1 | 2 | 1 | 3 | 2 |
| `AdmissionPush.two-servers` | 2 | 2 | 1 | 2 | 1 |
| `AdmissionPush.scale-2` | 2 | 2 | 1 | 3 | 1 |
| `AdmissionPush.liveness` | 1 | 2 | 1 | 2 | 1 |
| `AdmissionPush.apalache-indinv` | 2 | 2 | 1 | every natural | every natural |

One broker (a second broker has its own channels and copies and shares nothing with the first but the server's
state), one broker type (the six bits are independent), a wire of two slots. One client is enough: clients share
no variable but the ghosts. Not in the model: the verdict table itself (`HaGate`), the session after its admission,
the slot wait between the ack and the handoff.

## Trace validation

Instrumented build: optdebug of `cas-fold-v2` `9121c6c3d0` plus tooling scratch `fold-v2/m650/instrument.py`
(`trace/instrumented.diff`, adds lines only), install `~/optdebug/CUBRID-cas-fold-v2-tla650`. The broker and the
server append to one file; `events.py` orders the lines by `CLOCK_MONOTONIC` (taken before a send for `Send` and
`HSend`), names the databases and the changer threads, reduces each mask to the bit of the run's broker type and
puts a `Retry` before every connect after the first. `cubrid changemode` stands for the heartbeat
(`CUBRID_TLA_B3_HB`); `CUBRID_TLA_M650_SEND_DELAY_MS` holds a changer between its read and its send. No hidden
step.

| Run (`trace/run.sh`) | What it does | Events | Actions |
|---|---|---|---|
| `rw` | a read-write broker: connect; a database with no server; standby (refused at the ack); active; broker restart; server stop (refused at the ack, no server) and start | 53 | Start, Dial, HelloAck, HLockRead, HSend, Deliver, Publish, Park (acked, ackref), ParkNoChan, Admit (in, nosrv), Write, LockRead, Send, ChanDie, Stop, Notice, Retry |
| `race` | the changer holds its send 3 s: a connect in that time is acked on the old copy and refused after the ack; a second changer writes meanwhile and sends after the first | 27 | two changers at once (`t1` in `send`, `t2` in `push`), Admit (postref) |
| `so` | a slave-only broker on an active server: refused at the ack from the first `ADMISSION`; standby (admitted); active | 25 | the bit of another broker type |

Corrupted runs the trace spec refuses: the ack on a copy that refuses, a delivered value the server never read, a
send with no read before it, an `ADMISSION` delivered before its send, a session logged as set up on a refusing
server.

Not reached at runtime: a write of the replication delay flag (`css_set_ha_repl_delayed`: needs an HA pair; same
`admission_changed` call), `css_notify_ha_log_applier_state` and the unregistering session's transit (appliers,
to-be-standby with a client), a full wire, two servers under one broker with different verdicts. Left to the final
gate's ha_shell with the B3 items.

## Result

2026-12-04, `tools/tla/tla-check docs/tla/CBRD-27430-admission`: **`RESULT: OK`**, 27 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-admission-20261204-030859-3214388` (copy of the verdicts: tooling scratch
`fold-v2/m650/tla-full-1.out`). The sections from "Dead expressions" on were written after the run; the spec and
cfg files are the run's.

| cfg | Verdict | States (generated / distinct) | Depth |
|---|---|---|---|
| `AdmissionPush` (the claims' invariants + `IndInv`) | pass | 229,754 / 50,957 | 36 |
| `AdmissionPush.two-servers` | pass | 11,683,428 / 2,115,984 | 39 |
| `AdmissionPush.scale-2` | pass | 83,343,310 / 13,433,872 | 42 |
| `AdmissionPush.liveness` (`Converges`) | pass | 29,165 / 8,742 | 26 |
| 8 mutant cfgs | each the expected violation | 42 … 1,936,622 generated | 3 … 21 |
| 6 witness cfgs | each reached | 64 … 1,548,493 generated | 3 … 14 |
| `AdmissionPush.apalache-indinv` | pass: `IndInv /\ Next => IndInv'` | Apalache, 10 s | — |
| 3 `witness-trace-*` cfgs | accepted (the whole run consumed) | 34 … 256 states | = events + 1 |
| 5 `reject-*` cfgs | refused | 23 … 174 states | — |

spec sha256: `AdmissionPush.tla` `96be44e65032…`, `AdmissionPushTrace.tla` `a7d67ab75b1c…`,
`AdmissionPushTraceData.tla` `c94718e7a82c…`. TLAPS: not requested.

2026-12-11 ([#705](https://github.com/xmilex-git/workspace/issues/705)): `Finished` / `NotFinished` added for the path
test of the liveness cfg, with `AdmissionPush.witness-finished-converges` (the run of `AdmissionPush.liveness` to its
end: every write pushed and delivered, the copy equal to the state; reached, 5,278 / 1,724 states, depth 11).
`tools/tla/tla-check docs/tla/CBRD-27430-admission`: **`RESULT: OK`**, 28 cfgs PASS, the counts of every earlier cfg as
above, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-admission-20261211-184245-2645240`.

Found while iterating: Apalache's CTI on the first model of a server stop (the generation counted twice, at the
stop and at the broker's notice) — a model error, fixed in the spec; no hole in the code.

Engine: `cas-fold-v2` `9121c6c3d0`. Gate: optdebug libcubrid `2bd4a3e707f7…`, release `0dbc05661f74…`: the altHosts
smoke (`fold-v2/m650/smoke/smoke_m650.sh`) 4/4 on both and under the memory check, the three runs' OBS lines equal;
before the change case 2 failed for JDBC (`ERR -10017`) on the release build of `f0c1b7fd49`. Earlier stages'
gate (`m648/gate.sh`) green.
