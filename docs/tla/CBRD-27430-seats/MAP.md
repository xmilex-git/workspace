# CBRD-27430 seats — max_clients counts kept sessions; session thread reuse (#672, I4)

Map ticket [I4 동시 접속 상한](https://github.com/xmilex-git/workspace/issues/672), part of the
[CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). ADR 0084 decision 1 (as rewritten 2026-12-14): the
total of a server's sessions — attached and kept alike — is bounded by `max_clients` alone; the sessions attached to a
connection (each holding a session thread) are bounded by the same number; no new parameter; session threads are made
on demand and reused. This directory rebuilds the seat and yield claims of `CBRD-27430-B1a` (slots), `-B1b` (AUTO
yield and resume) and `-B4` (token table) for that rule.

Code read at fork `cas-fold-v2` `704f54c670`, line numbers re-grounded on `36ad4626bc` (worktree
`~/dev/cubrid-worktree/cas-fold-v2-672`, branch `wip/672`). The implementation does not exist yet: the modules are the
design the code must refine.

trace-exempt: design before implementation (#672 grill round 2 open); trace validation of the implementing build replaces this line when the code lands

Decisions (issue body, D1–D10; orchestrator answers 2026-12-14, the user's Q6 correction the same day):
D1 a kept session holds its seat (AUTO yield for `cubrid broker reset`, an ON drop of #689), no eviction when full;
D2 a resume is never refused for want of a seat (claim C2); D3 the attached sessions are bounded by `max_clients`
too, `MAX_NUM_APPL_SERVER` bounds nothing, the broker hands off at once; D5 running requests stay bounded by
`max_request_concurrency` (ADR 0087); D6 no new parameter; D7 threads on demand, reused, the pool never above the
seats, thread entries claimed and retired per session; D8 an idle attached session keeps its thread; D9 no server
admission wait (the #671 rules decide a full server's answer); D10 no seat-pressure yield: a yield turns an attached
session into a kept one and both hold a seat, so it never makes room.

Open (round 2): `Mode` — how a resume takes over its kept session's seat when the handoff cannot see the driver
session (SSL: the session thread reads db_info after TLS, `driver_session.cpp:653-664`).

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `Seats` (Seats) | safety | Every normal seat in use belongs to exactly one holder — an attached or kept session, an orphaned kept session, or a connection's own seat during its handoff — and there are never more than `max_clients`. | ADR 0084 decision 1; D1 |
| C2 | `ResumeNotRefused` (Seats), witness `NotResumedFull` | safety + witness | A connection presenting the driver session of a kept session is never refused for want of a seat; it gets through when the seats are full. | D2 (orchestrator: "TLA+ 주장으로 세우고, 반례를 witness 로") |
| C3 | `NoEarlyRefuse` (Seats) | safety | Nobody is refused while a normal seat is free. | DbaReserve C3 carried over; D9 |
| C4 | `PinOwned`, `OneConn` (Seats) | safety | A kept session is taken over by at most one connection, and a pin (Mode "pin") belongs to that connection and keeps the session from expiring. | B1b C1 (one connection per kept session); D2 |
| C5 | `ThreadBound` (Seats, SessionPool) | safety | The connections in flight, and the threads that run or wait in the pool, never outnumber the seats. | D7 ("풀에 남는 스레드 수는 max_clients 를 넘지 않는다") |
| C6 | `CleanStart` (SessionPool), witness `NotReused` | safety + witness | A reused thread starts its next session with none of the thread state the previous session left; reuse happens. | issue resolution 3 ("재사용된 스레드에 앞 세션의 상태가 남지 않는다") |
| C7 | `OneSession` (SessionPool) | safety | A thread runs one session at a time. | design 9장 ("한 번에 접속 하나만 맡고") |
| C8 | `TableRight`, `TableExact` (SessionPool) | safety | Once the broker has read what was sent for a token, its table holds the token exactly when that token's thread runs an acked session (a reused thread hands its token, the kernel thread id, to its next session). | B4 token table; ADR 0064 (token = thread id until I6 #673). #673 lands before this change and makes the token a value drawn per session; the model keeps the thread-id token, the harder case: with a token per session the next session never shares the token of the one before. |
| C9 | `NoStuckHandoff` (SessionPool.live) | liveness | A handed-off connection eventually runs or is refused. | B1a C-liveness carried over |
| C10 | `AllEnd` (SessionPool.live) | liveness | After the server's stop, every session thread ends, idle pool threads included. | B1a stop claims; D7 |

Not claimed: which seat rule a kept session's seat belongs to (the DBA reserve moves stay as `CBRD-27430-reserve`
verified them: the seat flag travels with the session unchanged); memory per idle pool thread.

## Refinement map

Shared state of `Seats`:

| Variable | Code | Writers and protection |
|---|---|---|
| `used` | `css_Conn_rules[CSS_CR_NORMAL_ONLY_IDX].num_curr_conn` | `css_increment_num_conn_fold` (`connection_sr.c:896`), `css_decrement_num_conn_fold` (`:931`), under `css_Conn_rule_lock` |
| `ks` | the server session: `SESSION_STATE` in `sessions.states_hashmap` with `csc_kept` (`session.c:933`) and `ref_count` | `session_state_destroy (keep)`, `session_claim_kept_context` (`session.c:3135`), `session_rekeep_client_context` (`:3187`), the session-control daemon `session_remove_expired_sessions` (`:664`), under the state's mutex |
| `pin` | new: a flag in `SESSION_STATE` beside `csc_kept` (Mode "pin") | the handoff's pin (channel thread), the claim, an undone handoff; under the state's mutex |
| `conn`, `cseat` | the handoff: `handle_handoff` (`adoption.cpp:1397`) → `session_params::seat` → `conn->fold_seat`; `cseat` "pinned"/"unseated" are new values of `CSS_FOLD_SEAT` | single owner: the channel thread until `session_start_release`, then the session thread |
| `resuming` | `info.session_id` non-empty with the server key of this run (`driver_session.cpp` after `parse_db_info`, `:664`) | the session thread |
| `orphans` | kept sessions whose driver will not come back | the daemon only |

| Action | Code | One step because |
|---|---|---|
| `Connect` | `handle_handoff` → (pin: a lookup of the driver session from `body.db_info` under the state mutex, before) `css_increment_num_conn_fold` | each is one mutex section; the pin and the seat touch different state and the pin's guard (kept, ref 0, not pinned) is re-read inside its own section |
| `Undo` | the failed `HANDOFF_ACK` path (`adoption.cpp`, after `send_message` fails) and the stop refusal | gives back what the admission took, one section each |
| `Ack` | `send_message (HANDOFF_ACK)` then `session_start_release` | no shared seat state |
| `Claim(d, ok)` | `driver_session_run`: `session_claim_kept_context` then the seat give-back (`css_decrement_num_conn_fold` of the connection's own seat) | the claim is one state-mutex section; the give-back is one rule-lock section after it; no reader in between needs both (C1 counts the session and the connection's seat separately) |
| `Close` | the session's end (`driver_session.cpp` retire: `session_destroy_attached_sessions`, `css_free_conn` gives back by `conn->fold_seat`) | |
| `Detach` | `cubrid broker reset` (`adoption.cpp:2252` RESET) on an idle AUTO session; an ON drop (#689) | the session is kept (`csc_kept`) and the seat stays with it — the change: `css_free_conn` must not give it back |
| `Forget`, `ExpireOrphan` | the driver process is gone; the daemon expires the session | environment |
| `Expire` | `session_remove_expired_sessions` → the kept session's seat given back | the daemon re-checks `csc_kept && ref_count == 0` (and the pin) under the state mutex |

Shared state of `SessionPool`:

| Variable | Code | Writers and protection |
|---|---|---|
| `thr`, `given` | new: the pool (an idle list and a per-thread job slot) replacing `std::thread (session_thread_run, start).detach ()` (`adoption.cpp:1437`, `:1639`) and `session_start` (`:1304`) | pool mutex + condition variable; `given` is the flag the idle thread waits on |
| `dirty` | the libcubrid TLS block of the thread | the thread itself; the reset runs before it re-enters the pool |
| `job`, `on` | `session_entry` in `m.registry` (token = the thread's kernel tid) | `registry_mutex` |
| `q`, `table` | the broker's channel and its token table (`broker_direct.cpp` channel reader, `tokens`) | channel send mutex; the broker's reader |
| `stopping` | `m.stopping` | `registry_mutex` |

| Action | Code | One step because |
|---|---|---|
| `Handoff` | `handle_handoff`: take an idle thread (pool mutex) or make one | one pool-mutex section |
| `Ack` | the thread wakes on `given`, registers, the channel thread sends `HANDOFF_ACK` | the ACK is sent after the registration (`adoption.cpp` "ACK strictly before the session may exist") |
| `End`, `SendEnd` | `registry_session_finished` (`adoption.cpp:1227`): erase under `registry_mutex`, then `send_message (SESSION_END)` | two sections: the erase, then the send |
| `Rest` | new: the TLS reset, then back into the pool (pool mutex) — or out when stopping or when the made threads exceed the seats | |
| `Read` | the broker's channel reader | one message |
| `Stop`, `Wake` | `stop()` sets `m.stopping` under `registry_mutex`; the pool's idle threads are woken and end | |

## Fault table

| Fault | Where | Modeled |
|---|---|---|
| error return | the ACK send (`Undo`), the login (`Claim(d, FALSE)`), `claim_entry` NULL (an `Undo`-shaped retire in the session thread: gives back its seat) | yes |
| interrupt / cancel | a cancel names a token: a stale cancel for the previous session of a reused thread is refused by the client-port and session-id re-check (ADR 0064, unchanged) | not applicable to the seats |
| lock timeout, deadlock | no lock manager request in the mapped code | not applicable |
| latch failure | no page latch | not applicable |
| OOM | `make_shared<session_binding>` / thread creation fail before the seat is taken or give it back (`adoption.cpp:1380-1445`) | as `Undo` |
| crash / kill -9 | the process: seats and sessions are memory only | not applicable |
| spurious wakeup | the idle thread's wait re-checks `given` | `given` is the flag (`wake_lost` mutant drops it) |
| concurrent DML, vacuum, checkpoint, HA apply, nested statement | none of the mapped state | not applicable |
| driver process death | `Forget` (Seats) | yes |
| server stop | `Stop`, `Wake`, `Refuse`, `ShutSession` (SessionPool) | yes |

Environment assumptions: SessionPool's liveness has weak fairness on every thread step and the broker's reader, none
on `Stop` (an environment action) or on new handoffs.

## Mutants

| Mutant | Re-enables | Rejected by |
|---|---|---|
| Seats `no_transfer` | a resume takes a new seat like any connection | C2 `ResumeNotRefused` |
| Seats `undo_no_unpin` | an undone handoff leaves its pin | C4 `PinOwned` |
| Seats `fail_releases` | a failed resume login gives back the kept session's seat | C1 `Seats` |
| Seats `expire_pinned` | the daemon expires a pinned session | C2 (the pinned resume is refused) |
| Seats `claim_keeps_seat` | a resume that brought its own seat keeps it after the claim | C1 `Seats` |
| SessionPool `no_tls_reset` | a thread re-enters the pool without the TLS reset | C6 `CleanStart` |
| SessionPool `pool_before_end` | the thread re-enters the pool before its SESSION_END is sent (a finisher sends it later) | C8 `TableRight` |
| SessionPool `make_when_idle` | a thread is made while an idle one waits | C5 `ThreadBound` |
| SessionPool `no_trim` | a finishing thread re-enters the pool although the made threads exceed the seats | C5 `ThreadBound` |
| SessionPool `stop_skips_idle` | the stop leaves idle pool threads waiting | C10 `AllEnd` |
| SessionPool `wake_lost` | the pool hands a thread over without setting its flag | C9 `NoStuckHandoff` |
| Seats `count_kept_twice` | the admission adds the kept sessions to a counter that already holds them | C3 `NoEarlyRefuse` |
| SessionPool `double_take` | a thread handed to a handoff stays on the idle list | C7 `OneSession` |

Design options (comparison cfgs, `Seats.mutant-opt-*`; claims' invariants only):

| Option | Result |
|---|---|
| `opt-pin-ssl`: Mode "pin" with an SSL driver | C2 fails: an SSL resume cannot pin and finds the seats full |
| `opt-unseated-capped`: Mode "unseated", unseated admissions capped by the kept sessions nobody resumes | C2 fails: a new connection takes the unseated admission the resume needed (trace: d1 kept, d3 new admitted unseated, d1 refused) |
| `opt-unseated-uncapped`: Mode "unseated" without the cap | C5 fails: connections in flight exceed the seats |

## Witnesses

| Witness | Outcome |
|---|---|
| Seats `NotResumedFull` | a cleartext resume pins its kept session while every seat is taken |
| Seats `NotRefusedKept` | a new connection is refused while an orphan holds a seat (the crash cost D1 accepts; C1 allows it, C3 does not count it as early) |
| Seats `NotRekept` | a resume whose login fails leaves the session kept with its seat |
| SessionPool `NotReused` | a thread runs a second session |

## Dead expressions

- Seats.tla:102, Seats.tla:103, Seats.tla:104 — Connect's unseated admission: Mode "unseated" only (the open decision), exercised by `Seats.mutant-opt-unseated-*`.
- Seats.tla:155, Seats.tla:156, Seats.tla:157, Seats.tla:158 — Claim's settlement of an unseated connection: Mode "unseated" only.
- Seats.tla:161, Seats.tla:162, Seats.tla:163, Seats.tla:164, Seats.tla:165 — Claim's refusal of a connection with nothing to settle into: an unseated connection (Mode "unseated"), or a pinned one whose session left, which the pin forbids (`Expire` skips a pinned session); reached under `expire_pinned`.
- SessionPool.tla:120, SessionPool.tla:121 — LateEnd's body: the `pool_before_end` mutant only (`\* uncovered-ok` in the pass cfgs).

## Bounds

Seats: 3 drivers, `max_clients` 2, 2 connections per driver, 1 orphan; scale 4 drivers, 3 seats. SessionPool: 3
threads, 3 jobs, 2 seats, per-token queue up to 3 messages; scale 4/4/3; liveness 2 threads, 2 jobs, 1 seat.
IndInv by Apalache over `MaxN` 1–3, `MaxRounds` 1–3, `MaxOrph` 0–2 (Seats, Mode "pin", no SSL driver) and `MaxN`
1–3 (SessionPool).

## Result

Pending the round-2 decision on `Mode`.
