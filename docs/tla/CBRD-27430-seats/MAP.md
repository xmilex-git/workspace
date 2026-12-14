# CBRD-27430 seats — the server bounds the attached sessions by max_clients; session thread reuse (#672, I4)

Map ticket [I4 동시 접속 상한](https://github.com/xmilex-git/workspace/issues/672), part of the
[CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). ADR 0084 decision 1 (as corrected 2026-12-14): the
sessions attached to a connection — each holding a session thread — are bounded by the server's `max_clients`, summed
over every broker; a kept session (yielded, or an ON connection that dropped) holds no seat and their number has no
bound, as on develop; when the seats are full the server yields an idle session; no new parameter; session threads
are made on demand and reused, each keeping its thread entry for life. This directory rebuilds the slot and yield
claims of `CBRD-27430-B1a` (slots), `-B1b` (AUTO yield and resume) and `-B4` (token table) for that rule.

Code read at fork `cas-fold-v2` `704f54c670`, line numbers re-grounded on `36ad4626bc` (worktree
`~/dev/cubrid-worktree/cas-fold-v2-672`, branch `wip/672`). The implementation does not exist yet: the modules are the
design the code must refine.

trace-exempt: design before implementation (#672); trace validation of the implementing build replaces this line when the code lands

Decisions (issue body; orchestrator answers 2026-12-14 and the user's corrections the same day): D1 a kept session holds
no seat, no bound on their number (user "보관 세션은 자리 안 쥠"; develop 16/16 in `tools/fold-v2/harness/r672/pool-probe.sh`);
D2 a resume takes a seat like any connection, so cleartext and SSL resumes do not differ; D3 the attached sessions are
bounded by `max_clients`, `MAX_NUM_APPL_SERVER` bounds nothing, the yield decision moves into the server; D5 running
requests stay bounded by `max_request_concurrency` (ADR 0087); D6 no new parameter; D7 threads on demand, reused, the
pool never above the seats; D8 an idle attached session keeps its thread; D9 (round 3 Q13 (a)) the admission wait is per
database: the broker parks a refused connection in its database's wait list, the server sends a hint for every seat
given back, the bound stays 60 s (fixed: `broker_direct.cpp` SEAT_WAIT_TIMEOUT_SEC, no new parameter), and another database's connections go on; D10 a full server yields an idle
session; D11 a session thread keeps its thread entry for life (the request worker pool's shape); D12 the TLS reset at
pool re-entry plus an optdebug check of the TLS block.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `Seats` (Seats) | safety | Every seat in use belongs to exactly one connection — an attached session's, or one between its admission and its claim — there are never more than `max_clients`, and a kept session holds none. | ADR 0084 decision 1; D1, D3 |
| C2 | `YieldIdleOnly` (Seats), witness `NotYieldedFor` | safety + witness | The server yields only an idle session (out of a transaction, nothing tied to its connection), and it does yield one for a waiting handoff. | D10; GLOSSARY "세션 양보"; B1b C2 |
| C3 | `NoEarlyRefuse` (Seats), witness `NotTimedOut` | safety + witness | A parked connection is refused at its deadline only while every seat of its database is taken (its last try reads the seats on the server); the deadline is reachable when every seat is held by a busy session. | D9; DbaReserve C3 carried over |
| C4 | `ThreadBound` (Seats, SessionPool) | safety | The session threads — attached sessions and connections between admission and claim — never outnumber the seats; a waiting handoff holds no thread, and the pool's idle threads never take it above the seats. | D7 ("풀에 남는 스레드 수는 max_clients 를 넘지 않는다") |
| C5 | `AttachedRuns` (Seats), witness `NotResumed` | safety + witness | An attached session has its connection and its seat; a kept session is resumed by a connection that took a seat. | D2 |
| C6 | `WaitEnds` (Seats.live) | liveness | A parked connection is never stuck while a seat of its database is free: it gets a seat unless its deadline ends it first or every seat is held by a busy session. A lost seat hint would leave it parked until its deadline. | D10; Q13 ("lost wakeup 을 주장과 mutant 로"); B1b C3 |
| C6b | `NoCrossBlock` (Seats), witness `NotCrossedBy` | safety + witness | A connection waits only behind its own database's wait list, never behind another database's; a connection to database B gets in while one to database A is parked. | D9 (Q13 (a): "DB A 가 가득 찬 동안 DB B 접속이 바로 붙는다") |
| C7 | `CleanStart` (SessionPool), witness `NotReused` | safety + witness | A reused thread starts its next session with none of the thread state the previous session left; reuse happens. | issue resolution 3; D12 |
| C8 | `OneSession` (SessionPool) | safety | A thread runs one session at a time. | design 9장 ("한 번에 접속 하나만 맡고") |
| C9 | `TableRight`, `TableExact` (SessionPool) | safety | Once the broker has read what was sent for a token, its table holds the token exactly when that token's thread runs an acked session. | B4 token table; ADR 0064. #673 lands before this change and draws the token per session; the model keeps the thread-id token, the harder case: with a token per session the next session never shares the previous one's token. |
| C10 | `CacheOwnHeap` (SessionPool) | safety | A thread's server-side TLS caches belong to the private heap of the thread entry it holds. | D11; AGENTS.md "per-thread mspaces" |
| C11 | `NoStuckHandoff` (SessionPool.live) | liveness | A handed-off connection eventually runs or is refused. | B1a liveness carried over |
| C12 | `AllEnd` (SessionPool.live) | liveness | After the server's stop, every session thread ends, idle pool threads included. | B1a stop claims; D7 |
| C13 | `DbaNotBlocked` (ReserveWait), witness `NotDbaIn` | safety + witness | A DBA is never kept out of a full server because waiting non-DBAs hold every reserve seat (a seat held by a connection still in its login frees at that login, as on #671); a DBA gets in. | orchestrator 2026-12-14 (Q14: "대가 2 를 없애는 설계"); #671 |
| C14 | `DevelopParity` (ReserveWait) | safety | A cleartext non-DBA is never refused where develop's job queue would have let it wait: its login on a full server sends it back to the broker's wait list of its database, marked to be admitted only to a normal seat. | Q14 (3), the user 2026-12-14 ("(3) 브로커로 되돌림") |

Not claimed: which idle session the server yields (any idle AUTO session of the server, as B1b's YIELD_TRY took any);
the DBA reserve moves (`CBRD-27430-reserve` verified them; its counters sit beside the normal seats unchanged); the
memory an idle pool thread keeps.

## Refinement map

Shared state of `Seats`:

| Variable | Code | Writers and protection |
|---|---|---|
| `used` (per database) | each server's `css_Conn_rules[CSS_CR_NORMAL_ONLY_IDX].num_curr_conn` | `css_increment_num_conn_fold` (`connection_sr.c:896`), `css_decrement_num_conn_fold` (`:931`), under `css_Conn_rule_lock` |
| `ks` | the server session: `SESSION_STATE` with `csc_kept` (`session.c:933`) and `ref_count` | `session_state_destroy (keep)`, `session_claim_kept_context` (`:3135`), `session_rekeep_client_context` (`:3187`), the daemon `session_remove_expired_sessions` (`:664`), under the state's mutex |
| `conn`, `seated` | the handoff (`handle_handoff`, `adoption.cpp:1397`) → `session_params::seat` → `conn->fold_seat`; "wait" is new: the parked handoff in the server's admission queue | the channel thread until `session_start_release`, then the session thread; the queue under `css_Conn_rule_lock` (or its own mutex taken after it) |
| `gen` (per database) | new: the server's seat hint generation, bumped with every seat given back under `css_Conn_rule_lock`, carried in the refusal and in the hint (the IDLE_HINT path) | `css_Conn_rule_lock` |
| `seen`, `last` | new: the broker's per-database wait list entry: the generation the refusal carried; the deadline passed | the broker's dispatch |
| `idle` | the readiness check before `registry_auto_ready ()` (`driver_session.cpp:507-513`: out of transaction, no holdable result, not XA prepared, no method callback state, no stream) | the session thread, published to the registry |
| `rounds` | model bound | — |

| Action | Code | One step because |
|---|---|---|
| `Connect` | `brd_dispatch_job`: a connection to a database with a wait list joins it; else the handoff goes to the server | the broker's dispatch reads its wait lists |
| `Try` | `handle_handoff` → `css_increment_num_conn_fold`: a free seat is taken, else HANDOFF_REJECT with the generation (or the refusal for good at the last try) | one `css_Conn_rule_lock` section reads the seats and the generation |
| `Park`, `Wake` | the broker parks the refused connection with the refusal's generation; a hint with a newer generation sends it again | the generation compare makes a hint sent between the refusal and the park count |
| `Deadline` | the 60 s deadline (`seat_wait_sweep`): one last try | the refusal for good is decided on the server, under its lock |
| `Yield` | new: the server's yield of an idle AUTO session for a waiter (today's `YIELD_TRY` handler, `adoption.cpp:2241`, called inside the server) | the session's own thread closes its connection at its request boundary; the seat is given back by `css_free_conn` of that connection |
| `Undo`, `Ack` | the failed `HANDOFF_ACK` path; `send_message (HANDOFF_ACK)` then `session_start_release` | |
| `Claim(d, ok)` | `driver_session_run`: `session_claim_kept_context` (a resume) or a new session; a failed login | the connection's seat becomes the session's: no seat operation |
| `GoIdle`, `GoBusy` | the driver's requests | environment |
| `Close` | the session's end: `session_destroy_attached_sessions`, `css_free_conn` gives back by `conn->fold_seat` | |
| `Detach` | `cubrid broker reset` (`adoption.cpp:2252` RESET) on an idle AUTO session; an ON drop (#689) | the session is kept; `css_free_conn` gives the seat back |
| `Expire` | `session_remove_expired_sessions` on a kept session | no seat to give back |

Shared state of `SessionPool`:

| Variable | Code | Writers and protection |
|---|---|---|
| `thr`, `given` | new: the pool (an idle list and a per-thread job slot) replacing `std::thread (session_thread_run, start).detach ()` (`adoption.cpp:1437`, `:1639`) and `session_start` (`:1304`) | pool mutex + condition variable; `given` is the flag the idle thread waits on |
| `ent` | the thread's `cubthread::entry`: claimed at the thread's start (`create_context` shape), recycled between sessions (`recycle_context` shape), retired at its end (`thread_entry_task.cpp:40-113`) | the thread itself |
| `cacheHeap` | a server-side TLS cache's memory, allocated by `db_private_alloc` from the entry's private heap (`memory_alloc.c:471-480`) | the thread itself |
| `dirty` | the libcubrid TLS block of the thread | the thread itself; the reset runs before it re-enters the pool |
| `job`, `on` | `session_entry` in `m.registry` | `registry_mutex` |
| `q`, `table` | the broker's channel and its token table (`broker_direct.cpp` channel reader, `tokens`) | channel send mutex; the broker's reader |
| `stopping` | `m.stopping` (and `session_pool::stopping`, which the threads read when they would go back to the pool) | `registry_mutex`; the pool's mutex |

| Action | Code | One step because |
|---|---|---|
| `Handoff` | `handle_handoff`: take an idle thread (pool mutex) or make one (it claims its entry) | one pool-mutex section |
| `Ack` | the thread wakes on `given`, registers, the channel thread sends `HANDOFF_ACK`; the session's server half fills or uses its TLS caches | the ACK is sent after the registration |
| `End`, `SendEnd` | `registry_session_finished` (`adoption.cpp:1227`): erase under `registry_mutex`, then `send_message (SESSION_END)` | two sections |
| `Rest` | new: the TLS reset, then back into the pool — or out (retiring the entry) when stopping or when the made threads exceed the seats | |
| `Read` | the broker's channel reader | one message |
| `Stop`, `Wake` | `stop()` sets `m.stopping` under `registry_mutex` and the pool's own `stopping` under its mutex; the pool's idle threads are woken, retire their entries and end. The pool (`session_pool`) is held by the manager and by every thread and outlives the manager: the stop frees the manager without waiting for a thread that still finishes its last session's steps, as before the pool (B1a C5), and that thread's later pool steps touch only the pool | |

## Fault table

| Fault | Where | Modeled |
|---|---|---|
| error return | the ACK send (`Undo`), the login (`Claim(d, FALSE)`), the admission deadline (`Timeout`) | yes |
| interrupt / cancel | a cancel names a token: a stale cancel for the previous session of a reused thread is refused by the client-port and session-id re-check (ADR 0064, unchanged; #673 draws tokens per session) | not applicable to the seats |
| lock timeout, deadlock | no lock manager request in the mapped code | not applicable |
| latch failure | no page latch | not applicable |
| OOM | `make_shared<session_binding>` / thread creation fail before the seat is taken or give it back (`adoption.cpp:1380-1445`) | as `Undo` |
| crash / kill -9 | the process: seats and sessions are memory only | not applicable |
| spurious wakeup | the idle thread's wait re-checks `given`; the admission waiter re-checks the seats | `given` (`wake_lost` mutant); `Admit`'s guard |
| concurrent DML, vacuum, checkpoint, HA apply, nested statement | none of the mapped state | not applicable |
| driver process death | a kept session no driver returns to: it holds no seat and expires (`Expire`) | yes |
| server stop | `Stop`, `Wake`, `Refuse`, `ShutSession` (SessionPool) | yes |

Environment assumptions: Seats' liveness has weak fairness on `Admit`, `Yield` and `Ack` (the server's steps), none on
the drivers' requests, the deadline or the reset. SessionPool's liveness has weak fairness on every thread step and the
broker's reader, none on `Stop` or on new handoffs.

## Mutants

| Mutant | Re-enables | Rejected by |
|---|---|---|
| Seats `yield_keeps_seat` | a yield that does not give the seat back | C1 `Seats` |
| Seats `admit_over` | an admission that does not check the seats | C1 `Seats` |
| Seats `yield_busy` | a yield of a session in a transaction | C2 `YieldIdleOnly` |
| Seats `claim_takes_seat` | a resume's claim takes a seat for the kept session besides the connection's own | C1 `Seats` |
| Seats `detach_keeps_seat` | a kept session that keeps its seat (the D1 before its correction) | C1 `Seats` |
| Seats `deadline_no_try` | the deadline refuses without a last try on the server | C3 `NoEarlyRefuse` |
| Seats `late_gen` | the broker parks a refused connection with the hint generation current when it parks, not the one the refusal carried: a hint sent in between is lost (lost wakeup) | C6 `WaitEnds` |
| Seats `one_queue` | one wait list for the whole broker | C6b `NoCrossBlock` |
| Seats `close_leaves_session` | the connection ends and its session stays attached | C5 `AttachedRuns` |
| Seats `no_yield` | a full server that never yields (the broker's yield taken out without the server's) | C6 `WaitEnds` |
| Seats `no_pass_on` | a connection that waited and got its seat does not pass the turn on (`broker_direct.cpp` `seat_pass_on`): a connection that joined the list behind it without a try is unknown to the server, which then neither hints for it nor yields for it (found by `Seats.live-2` on the first implementation, 2026-12-14) | C6 `WaitEnds` |
| SessionPool `no_tls_reset` | a thread re-enters the pool without the TLS reset | C7 `CleanStart` |
| SessionPool `double_take` | a thread handed to a handoff stays on the idle list | C8 `OneSession` |
| SessionPool `pool_before_end` | the thread re-enters the pool before its SESSION_END is sent (a finisher sends it later) | C9 `TableRight` |
| SessionPool `make_when_idle` | a thread is made while an idle one waits | C4 `ThreadBound` |
| SessionPool `no_trim` | a finishing thread re-enters the pool although the made threads exceed the seats | C4 `ThreadBound` |
| SessionPool `entry_per_session` | the reused thread claims an entry per session (the D7 before D11) | C10 `CacheOwnHeap` |
| SessionPool `wake_lost` | the pool hands a thread over without setting its flag | C11 `NoStuckHandoff` |
| SessionPool `stop_skips_idle` | the stop leaves idle pool threads waiting | C12 `AllEnd` |
| ReserveWait `hold` | a non-DBA waits in its reserve seat after its login (Q14 (a) as first proposed) | C13 `DbaNotBlocked` |
| ReserveWait `cap` (`mutant-opt-cap`) | waiting non-DBAs hold at most R-1 reserve seats, the next non-DBA gets -669 (option (1)) | C14 `DevelopParity` |

Q14 options (comparison cfgs, ReserveWait): `mutant-opt-cap-dba` and `mutant-opt-evict-dba` show options (1) and (2)
keep C13; `mutant-opt-cap` and `mutant-opt-evict` show both break C14 — (1) refuses the non-DBA that lands in the last
reserve seat while R-1 wait, (2) refuses a non-DBA let in over the reserve and cuts the longest waiting one for a
DBA. `mutant-opt-return-ssl` is the chosen design's one difference: SSL non-DBAs follow (1) (#662 spec-change line);
`ReserveWait.ssl` shows C13 holds for them.

The model of the decisions before their corrections (kept sessions holding seats, the pin of a cleartext resume, the
unseated SSL admission) is in this directory's history at workspace `6c529fd9`.

## Witnesses

| Witness | Outcome |
|---|---|
| Seats `NotYieldedFor` | the server yields an idle session for a refused handoff |
| Seats `NotCrossedBy` | a connection to database B runs while one to database A is parked |
| Seats `NotTimedOut` | a waiting handoff reaches its deadline while every seat is held by a busy session |
| Seats `NotResumed` | a kept session is resumed |
| SessionPool `NotReused` | a thread runs a second session |
| ReserveWait `NotDbaIn` | a DBA gets into a full server |

## Dead expressions

- ReserveWait.tla:75, ReserveWait.tla:109, ReserveWait.tla:110, ReserveWait.tla:111, ReserveWait.tla:113, ReserveWait.tla:114, ReserveWait.tla:115 — the login over the reserve and its outcomes: Mode "evict" only (a comparison option), exercised by `mutant-opt-evict*`.
- ReserveWait.tla:82, ReserveWait.tla:100 — Refuse: in the chosen Mode "return" only an SSL non-DBA beyond the cap is refused (`ReserveWait.ssl`, `mutant-opt-return-ssl`); a cleartext run refuses nobody (C14). TLC counts the operator's body at its call sites.
- ReserveWait.tla:95, ReserveWait.tla:96, ReserveWait.tla:120, ReserveWait.tla:121, ReserveWait.tla:122 — a non-DBA waiting in a reserve seat and its move to a normal seat: modes "hold", "cap", "evict" and SSL connections only; no cleartext connection waits in the reserve under "return".
- ReserveWait.tla:98, ReserveWait.tla:99 — the return to the broker: Mode "return" and a cleartext connection only (dead in the SSL and comparison cfgs).
- Seats.tla:145, Seats.tla:146, Seats.tla:147 — Deadline's refusal without a last try: the `deadline_no_try` mutant only.
- Seats.tla:220 — Detach's kept seat: the `detach_keeps_seat` mutant only.
- Seats.tla:181 — the pass-on of `Ack`: it needs a connection that waited to be admitted while another of its database waits, which takes two connections of one driver; `Seats.live` (MaxRounds 1) has one per driver, the main cfg and `Seats.live-2` (MaxRounds 2) reach it.
- SessionPool.tla:91 — Handoff's per-session entry claim: the `entry_per_session` mutant only.
- SessionPool.tla:140, SessionPool.tla:141 — LateEnd's body: the `pool_before_end` mutant only (`\* uncovered-ok` in the pass cfgs).

## Bounds

Seats: 3 drivers (2 of database A, 1 of B), `max_clients` 1 per server, 2 connections per driver, hint generations
wrap at 8; scale 4 drivers (3 of A), 2 seats; liveness 3 drivers, 1 seat, 1 connection each. SessionPool: 3 threads, 3 jobs, 3 entries, 2 seats, per-token queue up to 3 messages; scale 4/4/4/3;
liveness 2 threads, 2 jobs, 2 entries, 1 seat. IndInv by Apalache over `MaxN` 1–2, `MaxRounds` 1–3, `MaxGen` 1–4 (Seats) and `MaxN`
1–3 (SessionPool).

## Result

2026-12-14: `tools/tla/tla-check docs/tla/CBRD-27430-seats` → `RESULT: OK`, 31 cfgs, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-seats-20261214-172457-1290311`. TLAPS 요청 없음. Trace validation:
trace-exempt (design before implementation); the implementing build's trace replaces it.

| cfg | expect | states (distinct/total as TLC prints) | depth | time |
|---|---|---|---|---|
| Seats | pass | 609115/117686 | 34 | 13 s |
| Seats.live | pass | 5586/1336 | 21 | 3 s |
| Seats.mutant-admit-over | violation Seats | 74/51 | 6 | 1 s |
| Seats.mutant-claim-takes-seat | violation Seats | 2274/992 | 10 | 3 s |
| Seats.mutant-close-leaves-session | violation AttachedRuns | 227/138 | 8 | 1 s |
| Seats.mutant-deadline-no-try | violation NoEarlyRefuse | 552/288 | 8 | 2 s |
| Seats.mutant-detach-keeps-seat | violation Seats | 184/112 | 7 | 2 s |
| Seats.mutant-late-gen | liveness | 6894/1688 | 21 | 2 s |
| Seats.mutant-no-yield | liveness | 4306/1016 | 16 | 2 s |
| Seats.mutant-one-queue | violation NoCrossBlock | 190/116 | 7 | 2 s |
| Seats.mutant-yield-busy | violation YieldIdleOnly | 575/299 | 9 | 1 s |
| Seats.mutant-yield-keeps-seat | violation Seats | 1031/495 | 9 | 2 s |
| Seats.scale-4 | pass | 120728647/16775328 | 44 | 701 s |
| Seats.witness-crossed-by | violation NotCrossedBy | 1273/593 | 10 | 1 s |
| Seats.witness-resumed | violation NotResumed | 1687/753 | 10 | 1 s |
| Seats.witness-timed-out | violation NotTimedOut | 650/328 | 9 | 1 s |
| Seats.witness-yielded-for | violation NotYieldedFor | 945/458 | 9 | 1 s |
| SessionPool | pass | 527854/138365 | 23 | 9 s |
| SessionPool.live | pass | 3316/1253 | 16 | 2 s |
| SessionPool.mutant-double-take | violation OneSession | 10555/5194 | 8 | 1 s |
| SessionPool.mutant-entry-per-session | violation CacheOwnHeap | 14116/7150 | 8 | 1 s |
| SessionPool.mutant-make-when-idle | violation ThreadBound | 18061/4132 | 8 | 2 s |
| SessionPool.mutant-no-tls-reset | violation CleanStart | 9258/4701 | 8 | 2 s |
| SessionPool.mutant-no-trim | violation ThreadBound | 8102/4174 | 8 | 2 s |
| SessionPool.mutant-pool-before-end | violation TableRight | 457/337 | 5 | 1 s |
| SessionPool.mutant-stop-skips-idle | liveness | 3240/1253 | 16 | 2 s |
| SessionPool.mutant-wake-lost | liveness | 2924/1085 | 16 | 2 s |
| SessionPool.scale-4 | pass | 118511964/23329525 | 30 | 975 s |
| SessionPool.witness-reused | violation NotReused | 5108/2812 | 7 | 2 s |
| Seats.apalache-indinv | pass | Apalache | — | 15 s |
| SessionPool.apalache-indinv | pass | Apalache | — | 23 s |

Spec sha256 (summary.txt):

- `e8a98a88797dbfa0628a9ca8ce70fdd52e0cee7a2d3dab3ef0e931ca624fa3f1` Seats.tla
- `423fb51ab74545d07cec92847ebaaa6ba1b45e7acdd9bc0f8cc46d97c6fc6c77` SessionPool.tla
