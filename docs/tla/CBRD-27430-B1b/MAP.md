# CBRD-27430 B1b — KEEP_CONNECTION=AUTO in the folded server: a session yields its slot and is resumed

Code coordinates are re-grounded on `cas-fold-v2` `7d3b5d5b5a` (2026-12-06, map ticket #664, develop `7ccb5bc867` merge); a coordinate that carries its own revision stays at that revision.

Map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618), ticket
[B1b TLA+ 검증·이식](https://github.com/xmilex-git/workspace/issues/632). An AUTO broker's session that waits for
a request at a boundary where nothing of the connection would be lost may be told to leave its client: the session
thread closes the driver connection, keeps the server session with its client context, and gives the handoff slot
back (a **yield**; the CAS's CHANGE CLIENT). The client's next connection presents the driver session it was given
and goes on with the kept session (a **resume**).

**#689 (2026-12-16, [ON 세션 보관](https://github.com/xmilex-git/workspace/issues/689), ADR 0097)**: a
`KEEP_CONNECTION=ON` broker's session (`OnT`) is kept at the ends develop's CAS keeps a session at — a broker reset
(`CRCas`, `Rst`), a memory reclaim or an HA boundary reset after a request (`KeepEnd`), an HA idle close (the I12
model's yield, the same compare-and-swap idle → yielded as `CRCas`) — and ended by the driver's close, a socket
failure, KILL TRANSACTION and SESSION_TIMEOUT (`ClientClose`). It never yields for a seat. Its driver gets the
session secret, and a connection through any broker claims the kept session. The HA boundary reset keeps an AUTO
session too. The design is verified before its implementation, which lands on #680 (`40d28f3500`); the rows marked
**#689** name the code the fix changes, at fork `e0427a5e14` and cf680 `40d28f3500` (I12); the trace witnesses of the
ON paths are recorded on the implementation (step 8).

**#726** ([한 번 읽기](https://github.com/xmilex-git/workspace/issues/726)): the reads that carry a request (the header, the
body and the read-ahead between them) are `docs/tla/CBRD-27430-readahead` (`ReadAhead`): this model's `Request` and
`WakeSeen` are there split into the reads; C6 holds for a header the read-ahead hands out after a yield, which only
`registry_auto_begin_request` refuses.

Code: fork branch `cas-fold-v2`, B1b commit on `7327db817` (worktree `~/dev/cubrid-worktree/cas-fold-v2`); the
line numbers below are at that commit, except the seat rows (#672: `BTop`, `BSlot`, `BTimeout`, `CStart`, `CTCas`,
`CTWake`, `Wch`, `Send`, `seats`, `wanted`), which are at the #672 worktree `cas-fold-v2-672` on `29d7f767cc`. Old implementation: `cas-merge` @ `cdb9da11e`, the attribution table's late
B1 commits `8eff88291c` (detach/resume by a nonce), `dedb016f13` (executor reuse), `a6e936fe26` (arbitration, slots
borrowed across databases), `ae4a8e6081` (a consumed demand handed back), `c5cda0993a` (broker reset); diffs in the
tooling scratch `fold-v2/b1b/*.diff`.

What this stage took from the old implementation and what it did not:

- **Resume rides develop's session secret, not a new nonce.** develop's CBRD-27434 (`7d9720559`, not in the old
  branch) put an 8-byte session secret in the last 8 bytes of the 20-byte driver session — the bytes the old code
  used for its nonce — and made a kept session's timeout run from the moment its client left, with a second check
  under the state mutex before the daemon erases it. The old `auto_nonce`, `auto_detached`, `auto_expires` and
  `auto_user` fields are not ported: a yield is develop's keep-session end (`session_state_destroy (keep)`), marked
  `csc_kept`; a resume is one claim under the state mutex.
- **The server asks for the yield (#672, ADR 0084 I4).** The old dispatcher counted the broker's slots and asked
  the servers for a yield (`yield_requested`, then YIELD_TRY + IDLE_WATCH). Since #672 the seats are the server's
  `max_clients`, counted over every broker: a handoff the full server refuses marks the seats wanted
  (`seats_wanted`) and the server's channel thread yields one idle AUTO session in the same message; a session that
  goes idle while the mark is set takes it and yields itself. The broker waits in its per-database list
  (CBRD-27430-seats `Seats`) and holds no slot count. TLC shows the claims hold (`AutoSession.live.cfg`, the mutants
  `no-refusal-scan` and `no-self-yield`).
- **No executor reuse** (user decision 2026-11-17): a session thread per handed-over connection, as in B1a.

## Claim and sources

The feature has no design ticket in [CAS 통합 지도](https://github.com/xmilex-git/workspace/issues/112); the claims
were put to the user and confirmed on 2026-11-17 (ticket #632, Q1–Q7).

| # | Claim | Source |
|---|---|---|
| C1 | A kept session is taken up by at most one connection, and only with the session's server key and secret, by the user the session's connection logged in as (`client_session_context::connect_user`; map ticket #653, ADR 0074 — until then the context's current user), after the password login. A connection that loses, or whose login fails, does not change the session and gets an error, not a new session. Whatever the broker (AUTO or ON) of the connection that kept the session and of the one that claims it (#689 Q6). A user the client switched to with `login ()` is given back after the login by develop CBRD-27950's rule (`ux_restore_session_state`: the connect user is in the DBA group or the target has no password); a refusal (-1422) is a failed login in the model: the session is kept again. | user Q1; develop CBRD-27434 (session secret, `ER_SES_SESSION_SECRET_MISMATCH`); old `8eff88291c` `session_auto_claim` |
| C2 | A session is torn down exactly once, and never while a connection is attached to it. A resume that arrives after the session was removed starts a new session without an error. The timeout is counted from the yield. | user Q2; develop `session_remove_expired_sessions` (second check under the lock); A4 claim "one teardown per context" |
| C3 | A connection waiting for a seat of a full server does not stay behind an AUTO session of that server that waits idle, whatever its broker (an ON session holds its seat while its connection lasts, C10) (liveness, under weak fairness of the session threads, the control channel threads and the dispatcher). A refusal may yield more than one session (its scan and a session going idle before the scan clears the mark); a yield whose connection already left is allowed. | user Q5; #672 D3 (the seats are `max_clients`), Q13 |
| C4 | A session thread starts with no thread-local state of another session. | user Q6 (no executor reuse); B1a's reliance on empty `CAS_TLS` (`need_database_reconnect ()`, `cas_server_session_slot_begin`) |
| C5 | A server's seats are the sessions attached to a connection, whatever their broker: a yield gives exactly its one seat back (`css_free_conn`, then SEAT_HINT). | user Q7; #672 D3; B1a C1 |
| C6 | A session is yielded only while it waits for a request with no transaction, no holdable cursor, no XA prepare and no method/SP callback resource; a request that arrives after the yield is not executed. | user Q3; legacy `cas_network.c` CHANGE CLIENT, `cas.c` `restart_is_needed`; old `csc_prepare_detach` |
| C7 | The resumed connection finds the session's client state as the yield left it (session variables and parameters, workspace, current schema); a kept session holds no connection, slot, transaction index or thread. CAS statement handles are not kept. An ON session's resume finds `@v`, the isolation and the lock timeout as develop's reattach does (`ux_restore_session_state`; a session the reclaim kept without its context too, I8 C7·C10; the value equivalence is the runtime compare of #689). | user Q4; legacy CAS change (the driver prepares again); #689 Q7 C5 |
| C8 | After a broker reset every session of the broker, AUTO or ON, that is ever idle yields at its next idle point and keeps its session (#689 Q2: develop's ON CAS closes on RESET and keeps the session; ADR 0096 decision 7's ON skip superseded by ADR 0097). | user Q7; old `c5cda0993a`; develop CBRD-27612; #689 Q2 and the develop run `out-develop4` |
| C9 | A connection's end keeps its session exactly when the end is a keep end — a yield (a seat's refusal, a broker reset, an HA idle close) or, after a request at a boundary that allows a detach, a memory reclaim or an HA boundary reset — whatever its broker; the driver's close, a socket failure, KILL TRANSACTION and SESSION_TIMEOUT roll back and end it. A keep end happens only outside a transaction with nothing tied to the connection (C6). | #689 Q1, Q4, Q5 (user 2026-12-16); develop runs `out-develop{,2,3,4}` (ADR 0097 table) |
| C10 | An ON session is never yielded for a seat; a broker reset and an HA idle close close it only while it waits idle. | #689 Q3; develop: CHANGE CLIENT is AUTO's only |
| C11 | An ON connection's driver gets the session secret, and a connection that presents a session that is still there gets that session or an error, never a new session in its place. | #689 Q7 C7; ADR 0060 Amended; develop `cas_make_session_for_driver` |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `BStart` | `brd_dispatch_job` (`broker_direct.cpp:1938`) takes the job | the dispatcher's own |
| `BTop` | the HANDOFF: `handle_handoff` (`adoption.cpp:1637`) takes a seat under `seat_mutex` (`css_increment_num_conn_fold`, `:1696`), or marks the seats wanted (`seats_wanted.store (true)`, `:1705`), scans (`yield_idle_session`, `:1115`; `CStart`'s "try" and the `CTCas` pass) and sends HANDOFF_REJECT; the dispatcher parks the job (`seat_wait`, `broker_direct.cpp:652`) | the seat take and the mark are one `seat_mutex` section; the scan is the next message's work of the same thread (the path module makes it the next step, `RefusalInMessage`) |
| `Admitted` (in `BTop`, `BSlot`) | the HANDOFF and its ACK (B1a's `DAdmit` … `SHSpawn`, `docs/tla/CBRD-27430-B1a`) | B1a's model; here one step |
| `BSlot` | a SEAT_HINT of a later generation (`seat_wake`, `:680`) puts the job back into the queue; its next dispatch is admitted | the hint is read after the seat was given back (`registry_seat_given_back`, `adoption.cpp:1323`) |
| `BTimeout` | `seat_wait_sweep` (`:768`): the deadline's last try, refused again; the driver gets the retryable error | the peek thread's own; the last try is one more `BTop` refusal (`TimeoutRefused` in the path module) |
| `EReset(d)` | a RESET message on the control channel (`msg_op::RESET`) — its sender, `cubrid broker reset` through the broker's session control socket, is B2 | — |
| `CStart(d)` | `channel_thread_run` reads one message and enters its handler (`adoption.cpp` switch); a "try" is the refusal's scan in `handle_handoff` | the channel thread handles one message at a time |
| `CTCas(d, u)` | `yield_idle_session` (`adoption.cpp:1115`): `state.compare_exchange_strong (idle, yielded)` on one registry entry, whatever its broker; an ON binding is skipped (`!binding->keep_auto`, cf680 `40d28f3500`; `SeatYieldable`) | one atomic; the pass holds `registry_mutex`, so the set of entries is fixed |
| `CTWake(d)` | `wake_session` (`:1102`) writes the eventfd through a `binding_pin`; the scan that yielded clears the mark (`seats_wanted.store (false)`, `:1719`) | the write; the pin keeps the descriptor open (B1a's pin/drain) |
| `CRMark(d, u)`, `CRCas(d)` | `handle_reset` (`:2102`): `reset_requested.store (true)`, then the compare-and-swap idle → yielded and the wake. **#689**: the ON skip I12 added (`|| !binding->keep_auto`, cf680 `40d28f3500`) goes; `on_reset_skip` is that code | two atomics on one binding |
| `Create(t)` | `db_restart_ex` (`driver_session.cpp:852`): the client boot creates the session; `session_adopt_client_context`; `make_session_for_driver` writes the secret (`sec`). **#689**: an ON connection reaches the claim with the id it presents instead of `apply_driver_session_id`'s empty key (`driver_session.cpp:404`, `on_drops_id`), and gets the secret (`make_session_for_driver (…, params.keep_con_auto)` at `:1353`, `on_no_secret`) | the session is not reachable by another connection before its id and secret are sent |
| `Claim(t)` | `session_claim_kept_context` (`session.c:3135`): key, find, secret, `csc_kept && ref_count == 0`, then `csc_kept = false`, `active_time`, the reference and the conn entry (`:3171`). **#689**: called for an ON connection too (today inside `if (params.keep_con_auto)`, `driver_session.cpp:1063`) | under the session's state mutex (the hash map's `find` returns it locked) |
| `Swap(t)` | `csc_deactivate`, `csc_retire_and_delete` of the thread's own context, `csc_activate (kept)` (`driver_session.cpp:795-798`) | `bracket_mutex` of the kept context |
| `Auth(t)` | `boot_resume_client` (`boot_cl.c`): the user is the one the context's connection logged in as (`connect_user`), then `ux_restore_session_state` in `driver_session.cpp` (the `login ()` user; a refusal retires the connection with `db_set_keep_session (true)`), `boot_register_client` (the fold boundary records the password proof CBRD-27445 asks for on the session's own connection, `network_interface_cl.c:4455`), `au_login` checks the password, commit; a failure aborts and unregisters | the thread's own bracket and transaction |
| `Top(t, c)` | the request loop's condition (`driver_session.cpp:500-509`) and `registry_auto_ready`'s `state.store (idle)` (`adoption.cpp:1080`) | the condition reads the thread's own state; the store is one atomic |
| `Rst(t)` | `reset_requested.load ()`, the compare-and-swap idle → yielded, `wake_session` (`adoption.cpp:1082-1087`). **#689**: before I12's `if (!current_binding->keep_auto) return;` in `registry_auto_ready`, so an ON session reads it too | a load and a compare-and-swap of the thread's own binding; either order with `CRCas` leaves it yielded |
| `Wch(t)` | `registry_auto_ready`: `seats_wanted.exchange (false)` (`adoption.cpp:1187`), then the compare-and-swap idle → yielded and the wake; an ON session returns before the exchange (`if (!current_binding->keep_auto) return;`, cf680 `40d28f3500`) | one exchange; the compare-and-swap fails only when a scan or a reset yielded the session meanwhile, which gave the seat too |
| `WakeSeen(t)` | `read_buffer`'s poll returns the wake descriptor and the binding is yielded (`cas_network.c:645-655`) | the thread's own descriptor |
| `Request(t)` | a request header was read; `registry_auto_begin_request` (`adoption.cpp:1102`, called at `cas_conn_helpers.c:290`): compare-and-swap idle → busy, or the binding is yielded and the connection ends as CHANGE CLIENT (`cas_dispatch.c:593`) | one atomic |
| `Exec(t)` | `cas_process_request` runs the function | the thread's own session |
| `KeepEnd(t)` | **#689**: `request_loop` (`driver_session.cpp:557`) after `cas_process_request`: `cas_server_memory_reclaim_due ()` → `registry_auto_reclaim ()` (yields an AUTO binding today), or `FN_KEEP_SESS` from the boundary reset (`cas_dispatch.c:1019`, `reset_flag` set by `ux_end_tran`, `cas_execute.c:1949`), which nobody reads today; the fix yields the thread's own binding (store busy → yielded) for both, AUTO and ON, and leaves the loop (`request_loop` after its loop: `FN_KEEP_SESS` at a detachable boundary of a session not yielded already → site `drv.sess.keep_sess`, `registry_auto_reclaim`). `keep_ignored` is today's code | the thread's own binding: other threads change it only by a compare-and-swap from idle |
| `ClientClose(t)` | `net_read_int_keep_con_auto` / the ON read returns an error (the peer closed, the socket failed, KILL TRANSACTION shut the socket, `css_shutdown_conn_by_tran_index`), the driver's CON_CLOSE (`FN_CLOSE_CONN`), or **#689** an ON session's SESSION_TIMEOUT outside a transaction (`cas_dispatch.c:248-270`, develop `net_read_header_keep_con_on`) | — |
| `Finish(t)` | `registry_auto_finish` (`adoption.cpp:1129`): `state.exchange (closing)` (`:1137`). **#689**: `keep = yielded && current_binding->keep_auto` (cf680 `40d28f3500`) becomes `keep = yielded` (`on_not_kept` is the I12 code) | one atomic |
| `EndSession(t)` | `driver_session.cpp:991-1003`: rollback unless yielded, `db_set_keep_session (yielded)`, `ux_end_session` → `session_state_destroy` (`session.c:898`; keep: `active_time`, `csc_kept` at `:933`; else uninit and erase, the context orphaned inside its own bracket); after a failed login `session_rekeep_client_context` (`session.c:3187`) | under the state mutex |
| `FreeConn(t)` | `css_free_conn` (`driver_session.cpp:1055`): `session_state_decrease_ref_count` | an atomic decrement |
| `Deact(t)` | `csc_deactivate` (`driver_session.cpp:1069`): an orphaned context is torn down and deleted | `bracket_mutex` (A4) |
| `Send(t)` | `registry_session_finished` (`adoption.cpp:1250`): the registry erase, SESSION_END; `registry_seat_given_back` (`:1323`): the seat generation, the mark cleared, SEAT_HINT to every broker | `registry_mutex`, then `seat_mutex`; the seat's counter was given back at `FreeConn` (`css_free_conn`), which the path test's compare allows for |
| `Timeout(s)` | `time (NULL) - active_time >= session_state_timeout` for a kept session | the environment |
| `XScan(s)` | `session_remove_expired_sessions` (`session.c:1066`) iterating, `session_check_timeout` (`:1230`); the active connections' session ids are read once per pass | the iterator holds the entry's state mutex |
| `XRecheck` | the second `session_check_timeout` under the state mutex (`session.c:1148`) | the state mutex, kept until the erase |
| `XTear` | `session_state_uninit` → `csc_retire_and_delete` (`session.c:445`) enters the context's bracket, tears it down; `erase_locked` | `bracket_mutex`, then the erase under the state mutex |
| `pc`, `st`, `wake`, `rreq` | the session thread's position; `session_binding::state`, the eventfd, `reset_requested` | |
| `att`, `ref`, `kept`, `present`, `exp` | `conn->session_p`, `session_state::ref_count`, `csc_kept`, the hash map entry, `active_time` against the timeout | |
| `holder`, `cx`, `orphan`, `tear` | `client_session_context::bracket_mutex`, the thread's active context, `orphaned`, a ghost | |
| `wanted[d]` | `manager::seats_wanted` of server d | |
| `seats[d]`, `slot` | `css_Conn_rules[CSS_CR_NORMAL_ONLY_IDX].num_curr_conn` of server d; the session holds a seat | |
| `q`, `qn` | the control channel socket d (broker → server), read in order by one thread | |
| `clean`, `yld`, `obs`, `verK`, `resumed`, `fail`, `dirtyStart`, `badExec`, `expInUse`, `failDestroyed`, `tlsDirty`, `selfYield` | ghosts and the thread's local flags | — |
| `OnT` (operator, `{}` in the cfgs from before #689) | `session_binding::keep_auto == false`: the connection's broker has `KEEP_CONNECTION=ON` (`params.keep_con_auto`) | fixed at the registration |
| `KeepEnds` (operator) | the keep ends after a request are enabled (`KeepEnd`); FALSE in the cfgs from before #689, whose claims read no state they write (P96) | — |
| `sec[s]` | the driver session's last 8 bytes the driver was given (`make_session_for_driver`) | — |
| `kreq`, `ykeep`, `lostKeep`, `keptOnClose`, `badRefuse`, `renewLive`, `onSeat` | ghosts: a keep end asked; the end was a keep end; C9, C9, C11, C11, C10 violations | — |

Callers of the protocol entry points (code-index `callers`): `registry_auto_ready` — `request_loop` only;
`registry_auto_begin_request` — `net_read_int_keep_con_auto` only (the read path of every request of an AUTO
session, in and out of a transaction); `registry_auto_is_yielded` — `read_buffer` only; `registry_auto_finish` —
`driver_session_run`'s `retire` label, which every exit path of the thread after `claim_entry` reaches;
`session_claim_kept_context`, `session_rekeep_client_context`, `boot_resume_client` — `driver_session_run` only.
`session_state_destroy (keep = true)` is reached in the server only through `db_end_session` with
`db_set_keep_session (true)`, which `driver_session_run` sets to `yielded` right before the call.

## Properties

| Property | Kind | Claim |
|---|---|---|
| `OneAttachment` (`ref` is the number of attached connections, at most one) | safety | C1, C7 |
| `NoIntruder` (no attachment with a wrong secret; no resumed connection runs with a failed login) | safety | C1 |
| `FailedLoginKeeps` | safety | C1 |
| `OneTeardown`, `NoExpiryInUse`, `AttachedIsPresent`, `ContextAlive` | safety | C2 |
| `NoStuck` (`Stuck ~> ~Stuck`, `FairSpec`: a job parked while the seats are full gets out) | liveness | C3 |
| `StartClean` | safety | C4 |
| `SeatExact` | safety | C5 |
| `CleanDetach`, `NoExecAfterYield` | safety | C6 |
| `Retained`, `KeptHoldsNothing` | safety | C7 |
| `NoParkedReset` | safety | C8 |
| `WakeMeansYielded` | safety | the wait ends on the wake descriptor only for a yield (`cas_network.c:652`) |
| `NoLostKeep`, `NoKeepOnClose` | safety | C9 |
| `OnNotSeatYielded` | safety | C10 |
| `NoNeedlessRenew`, `NoBadRefusal` | safety | C11, C1 |

## Fault model

| Fault | Modelled | Where |
|---|---|---|
| error return | yes | the login of a resume (`Auth` fails → the session is kept again); the claim's refusals; the wait's deadline (`BTimeout`) |
| error return: the boot of a new session fails, `eventfd` fails, the connect reply cannot be written | no | the thread goes to `retire` with no session or with `registered`: the session is ended (not kept), the same path as `ClientClose` → `EndSession` (destroy) |
| the client closes or the socket fails | yes | `ClientClose` at every wait |
| KILL TRANSACTION, SESSION_TIMEOUT of an ON session outside a transaction (#689) | yes | `ClientClose`: the session ends (develop `out-develop3`); KILL inside a request is CBRD-27430-kill |
| memory reclaim, HA boundary reset (#689) | yes | `KeepEnd` after any request at a boundary that allows a detach, enabled in the cfgs with `KeepEnds <- Yes` |
| HA idle close (#689) | as `CRCas` | the I12 model (`docs/tla/CBRD-27430-I12`) checks when it fires; its step on the binding is the compare-and-swap idle → yielded and the wake, `CRCas`'s, and the keep decision is `Finish`'s for every yield |
| HANDOFF reply timeout (`CHANNEL_REPLY_TIMEOUT_SEC`) | no | the dispatcher kills the channel (B1a); a session the refusal's scan yields afterwards is a late yield, allowed by C3 |
| the eventfd write fails | not applicable | a non-blocking eventfd write of 1 fails only at a counter of 2^64 - 2 |
| spurious wakeup | yes | `WakeSeen` on a binding that is not yielded stays in the wait (`goto retry_poll`); a SEAT_HINT whose seat another connection took is a refusal again (CBRD-27430-seats `Seats`) |
| OOM | no | `registry_auto_enable` catches `bad_alloc`: the session is refused; the broker's wait list is CBRD-27430-seats' |
| crash / `kill -9` of the server | not applicable | kept sessions are memory only; a client's next connection presents another server key and starts a new session (`session_claim_kept_context`'s key check) |
| broker restart | B1a | the token table is re-synced (B1a); the wait list is the broker's and starts empty, a dead channel wakes its waiters (CBRD-27430-seats) |
| interrupt / query cancel | not applicable | a session that waits for a request runs no query |
| lock timeout, deadlock victim, conditional latch, vacuum, checkpoint, HA log apply, concurrent DML, nested statement | not applicable | no page, lock or snapshot is read by the protocol; `boot_resume_client`'s login runs in the thread's own transaction and a failure there is `Auth` failing |
| environment: a daemon pass is shorter than `session_state_timeout` | assumed | `Timeout` is not enabled inside a pass (`~snapTaken`); a pass reads memory only, the minimum timeout is one minute |
| environment: an attached session's `active_time` | assumed | an attached session is on the active connections' list, which refreshes it (`session_check_timeout`); the model lets only a kept, unreferenced session time out |
| fairness (C3) | assumed | weak fairness of every session thread's own steps, of each control channel thread and of the dispatcher; none for drivers, resets, the daemon and the deadline. The session thread and the channel thread run to their next blocking point; a parked job is put back into the queue by the broker's reader at the SEAT_HINT |

## Mutants

| cfg | `Mutant` | Removes | Violates | Claim |
|---|---|---|---|---|
| `mutant-no-excl` | `no_excl` | the claim's `csc_kept && ref_count == 0` | `OneAttachment` | C1 |
| `mutant-no-secret` | `no_secret` | the secret comparison | `NoIntruder` | C1 |
| `mutant-no-auth` | `no_auth` | the login of a resume | `NoIntruder` | C1 |
| `mutant-fail-destroys` | `fail_destroys` | the re-keep after a failed login (the session is ended) | `FailedLoginKeeps` | C1 |
| `mutant-no-renew` | `no_renew` | `active_time` renewed by the claim | `NoExpiryInUse` | C2 |
| `mutant-no-recheck` | `no_recheck` | the daemon's second check under the state mutex | `NoExpiryInUse` | C2 |
| `mutant-no-refusal-scan` | `no_refusal_scan` | the refusal's scan for an idle session (`yield_idle_session` in `handle_handoff`) | `NoStuck` | C3 |
| `mutant-no-self-yield` | `no_self_yield` | a session going idle taking the seats' mark (`registry_auto_ready`) | `NoStuck` | C3 |
| `mutant-reuse` | `reuse` | a fresh thread per connection | `StartClean` | C4 |
| `mutant-leak-on-yield` | `leak_on_yield` | a yielded session giving its seat back | `SeatExact` | C5 |
| `mutant-idle-dirty` | `idle_dirty` | the boundary condition before `registry_auto_ready` | `CleanDetach` | C6 |
| `mutant-fresh-ctx` | `fresh_ctx` | the swap to the kept context | `Retained` | C7 |
| `mutant-no-reset-check` | `no_reset_check` | the session reading `reset_requested` when it goes idle | `NoParkedReset` | C8 |
| `mutant-reset-no-cas` | `reset_no_cas` | the reset yielding a session that is idle now | `NoParkedReset` | C8 |
| `mutant-on-reset-skip` | `on_reset_skip` | the reset yielding an ON session (I12's skip, cf680 `40d28f3500`) | `NoParkedReset` | C8 |
| `mutant-on-not-kept` | `on_not_kept` | an ON session's yield keeping it (I12's `keep = yielded && keep_auto`) | `NoLostKeep` | C9 |
| `mutant-keep-ignored` | `keep_ignored` | a reclaim or a boundary reset yielding the thread's binding (today: `FN_KEEP_SESS` read by nobody), AUTO sessions only | `NoLostKeep` | C9 |
| `mutant-close-keeps` | `close_keeps` | an ON close ending the session | `NoKeepOnClose` | C9 |
| `mutant-on-seat-yield` | `on_seat_yield` | the seat's refusal skipping an ON session | `OnNotSeatYielded` | C10 |
| `mutant-on-drops-id` | `on_drops_id` | an ON connection claiming the session it presents (`apply_driver_session_id`) | `NoNeedlessRenew` | C11 |
| `mutant-on-no-secret` | `on_no_secret` | an ON connection's driver getting the secret (`make_session_for_driver (…, keep_con_auto)`) | `NoBadRefusal` | C11, C1 |

`NoExecAfterYield` (C6) has no mutant: a request that comes after the session yielded is stopped twice, and the
model keeps the claim as an invariant only. `registry_auto_begin_request` (`src/connection/adoption.cpp:1110`, the
compare-and-swap idle -> busy that a yield wins) refuses it, and `read_buffer` reading the request's body
(`src/broker/cas_network.c:652`, the wake descriptor's `registry_auto_is_yielded ()`) ends the connection as CHANGE
CLIENT. The mutant `no_begin` (the first check gone) was removed on 2026-12-12 as masked by the second (user rule of
2026-12-11, "a mutant masked by other code leaves the model"): its planted build leaves the path at the request's
`Exec` for `adopt.auto.exit`, and a probe build without both checks follows the path to the end (#705).

## Witnesses

| cfg | Outcome |
|---|---|
| `witness-resumed` | a resumed connection runs a request on a session that already ran one |
| `witness-expired-fresh` | a connection that presented a removed session runs on a new one |
| `witness-rejected` | a connection with the right secret is refused because the session is attached |
| `witness-login-failed` | a failed login leaves the session kept |
| `witness-self-yield` | a session going idle takes the seats' mark and yields itself |
| `witness-reset-yield` | a reset yields a session (no connection ever waits: `MaxSeats = NT`) |
| `witness-lost-request` | a request arrives after the yield and is not executed |
| `witness-expired` | the daemon removes a kept session |
| `witness-on-reset-kept` | a broker reset yields an ON session and keeps it (#689) |
| `witness-on-keep-end` | a keep end after a request keeps an ON session (#689) |
| `witness-on-resumed` | an ON connection resumes a session an ON connection kept, and runs a request on it (`OnT <- OnBoth`) |
| `witness-on-cross` | an AUTO connection resumes the session an ON connection kept (`OnT <- OnOne`) |
| `witness-on-closed` | an ON connection's close ends its session |

## Counterexamples (correct variant) and their classification

None from a correct-variant cfg. Two model errors found while writing the spec, fixed in the spec:

- `Create`'s guard evaluated `present[0]`: a disjunction is not short-circuited when TLC splits an action.
- The first YIELD_TRY model scanned for an idle binding and then swapped it (two steps, a retry on failure); the code
  makes one pass with a compare-and-swap per entry, and finds none when every swap failed although a binding went
  idle behind the pass. The model takes the code's pass (`CTCas (d, u)` over `rset`), and the liveness holds because
  a session that goes idle after the pass takes the mark the refusal left (`Wch`).
- #672: the first seat model gave the mark only to refusals and let a refused connection's second wait rest on its
  own refusal; `CBRD-27430-seats` `Seats.live-2` found the lost wakeup of a connection behind another (no refusal of
  its own, no scan), fixed in the code by the pass-on at the ACK and by SEAT_HINT on every seat given back.

## Findings

Differences from the old implementation that the model or the reading decided (each a port decision, none a hole
reproduced at runtime, since the old code is not built here):

- **F1 (old `handle_idle_watch`)**: the old watch was dropped when no AUTO session of the broker had registered yet
  (`auto_pressure.find` → return), so a dispatcher that watched while every slot holder was still connecting was
  never hinted. The port creates the broker's group on the watch (`auto_group_of`).
- **F2 (old `registry_auto_ready (false)`)**: the old loop stored `busy` over a `yielded` binding after the request
  returned; the port never stores over `yielded` (only `registry_auto_finish` leaves it).
- **F3 (old `try_yield_idle`)**: a YIELD_TRY whose wake could not be written answered "no" although the session was
  yielded, so the dispatcher went on to a second session. The port answers "yes" whenever the swap succeeded.

## Dead expressions

Lines of `AutoSession.tla` the main cfg never evaluates; `tla-check` lists them per cfg.

| Line | Expression | Why it is dead |
|---|---|---|
| AutoSession.tla:416 | `Create`: no session id left, the connection is refused | a model bound, not code (session ids are 32 bits): reached only with more connections than `NS`; fires in `scale-nt3` |
| AutoSession.tla:417 | the same branch's `UNCHANGED` | as above |
| AutoSession.tla:684 | `XScan`: a session past its timeout that is on the active connections' list gets its `active_time` refreshed | mutant-only (`no_renew`): the model lets only a kept, unreferenced session time out, and the claim renews `active_time`; in the code the branch serves attached sessions (`session_check_timeout`, `session.c:1230`), which the model keeps out of `exp` (Fault model, "an attached session's `active_time`") |
| AutoSession.tla:561 | `KeepEnd`'s body after its `KeepEnds` guard (lines 561-567) | the cfgs from before #689 set no `KeepEnds <- Yes` (P96: their claims read nothing a keep end writes); every #689 cfg turns it on and fires it |
| AutoSession.tla:562 | as 561 | as above |
| AutoSession.tla:563 | as 561 | as above |
| AutoSession.tla:564 | as 561 | as above |
| AutoSession.tla:565 | as 561 | as above |
| AutoSession.tla:566 | as 561 | as above |
| AutoSession.tla:567 | as 561 | as above |
| AutoSession.tla:504 | `Wch`: an AUTO session going idle takes the seats' mark and yields itself (lines 504-508) | in `OnT <- OnOne` / `OnBoth` with two connections the only session that can wait idle while the second one's handoff is refused is the first, ON one, which returns before the exchange (C10); fires in every cfg from before #689 and in `scale-on-nt3`, whose first connection is AUTO |
| AutoSession.tla:506 | as 504 | as above |
| AutoSession.tla:507 | as 504 (`onSeat'`) | as above; with no mutant it never sets the ghost (`SeatYieldable`) |
| AutoSession.tla:508 | as 504 | as above |
| AutoSession.tla:347 | `CTCas`: the refusal's scan yields an idle session (lines 347-349) | `on-both` only: every connection is ON, so no session yields for a seat (C10; its `uncovered-ok: CTWake`) |
| AutoSession.tla:348 | as 347 | as above |
| AutoSession.tla:349 | as 347 (`onSeat'`) | as above |
| AutoSession.tla:363 | `CTWake`'s body (lines 363-371) | as 347 |
| AutoSession.tla:364 | as 363 | as above |
| AutoSession.tla:365 | as 363 | as above |
| AutoSession.tla:367 | as 363 | as above |
| AutoSession.tla:368 | as 363 | as above |
| AutoSession.tla:369 | as 363 | as above |
| AutoSession.tla:370 | as 363 | as above |
| AutoSession.tla:371 | as 363 | as above |

## Bounds

| cfg | NT | NS | ND | MaxSeats | MaxReq | MaxPass | MaxResets | QMax |
|---|---|---|---|---|---|---|---|---|
| `AutoSession.cfg`, `AutoSession.live.cfg` | 2 | 2 | 1 | 1 | 1 | 1 | 1 | 3 |
| `AutoSession.scale-nt3.cfg` | 3 | 2 | 1 | 1 | 1 | 1 | 1 | 3 |
| `AutoSession.scale-nd2.cfg` | 2 | 2 | 2 | 1 | 1 | 1 | 1 | 3 |
| `AutoSession.apalache-indinv.cfg` (`CInit`) | 2 | 2 | 1 | 1 | 1 | Nat | Nat | 3 |
| `AutoSession.apalache-indinv3.cfg` (`CInit3`) | 3 | 3 | 2 | 2 | 2 | Nat | Nat | 3 |
| `AutoSession.on.cfg`, `live-on` (`OnT <- OnOne`), `on-both` (`OnBoth`), #689 mutants and witnesses (`OnOne`, `OnTwo` for `on-drops-id`, `OnBoth` for `witness-on-resumed`, `{}` for `keep-ignored`) | 2 | 2 | 1 | 1 | 1 | 1 | 1 | 3 |
| `AutoSession.scale-on-nt3.cfg` (`OnTwo`: AUTO, ON, AUTO) | 3 | 2 | 1 | 1 | 1 | 1 | 1 | 3 |
| `AutoSession.scale-on-nd2.cfg` (`OnOne`) | 2 | 2 | 2 | 1 | 1 | 1 | 1 | 3 |
| `AutoSession.apalache-indinv-on.cfg` (`CInit`, `OnOne`), `apalache-indinv-on3` (`CInit3`, `OnTwo`) | as `CInit`, `CInit3` | | | | | | | |

- #689: every cfg from before #689 keeps `OnT = {}` and `KeepEnds = FALSE` (both operators, replaced only in the #689
  cfgs), so its behaviors are the ones it had. In `OnT <- OnOne` the first connection is ON: it creates the session the
  second one, AUTO, may claim (the cross-broker resume); `OnBoth` adds the ON-to-ON resume; `scale-on-nt3`'s ON
  connection sits between two AUTO ones, so it can claim an AUTO session and have its own claimed, while the AUTO
  ones yield for seats around it.

- Threads are interchangeable until they start, so `BStart` starts the least one that has not started (a symmetry
  reduction written into the action; TLC's SYMMETRY is not used, the liveness cfg needs the same spec).
- Two threads are a yielding session and its dispatcher's connection, or a kept session's two claimants; the third
  thread of `scale-nt3` adds a second claimant beside a holder and a third session id's exhaustion. Two databases
  (`scale-nd2`, `CInit3`) add a second server with its own seats and mark.
- `IndInv`'s inductiveness is checked by Apalache for every value of `MaxPass` and `MaxResets`; the sizes of the role
  sets and the bounds that are domains or codomains of functions (`MaxReq`, `QMax`) are fixed per cfg. The liveness
  property is checked by TLC inside the main cfg's bounds only.
- Not modelled: the handoff itself and the token table (B1a's model: `Admitted` and `Send` are its admission and
  SESSION_END), the broker's wait list and its generations (CBRD-27430-seats `Seats`), the DBA reserve
  (CBRD-27430-reserve), the control channel's death and the broker's restart (B1a), SSL, the access log and the sql log
  (B2), CAS statement handles (thread-local, gone with the thread), more than one broker (groups are per broker
  name; a second broker's sessions are another instance of the model).

## Trace validation

Recorded again for #672 (2026-12-14) on the instrumented scratch worktree `cas-fold-v2-tla672` (fork `29d7f767cc` with the
#672 changes), optdebug; instrumentation `tools/fold-v2/harness/r672/instrument_b1b.py` (lines added only; the B1b
session-thread events of the earlier runs, with the seat events in place of the slot wait: the broker's dispatch `Disp`
with whether the job waited and whether it is its last try, the server's answer `HOk` / `HRefuse` logged before its
scan, the scan `CStart op=try` / `TCasTry` / `TCasOk` / `TEnd` / `TWake`, the mark taken `Wch go`), runner
`tools/fold-v2/harness/r672/trace-b1b.sh`, converter `events_b1b.py`, module and cfgs `mk_b1b.py`. The server has
`max_clients=10`, no DBA reserve and `session_state_timeout=60`; nine sessions of a KEEP_CONNECTION=ON broker
(`Hold.java`, inside a transaction, not logged) hold nine seats, so the AUTO broker's clients share the last one
(`MaxSeats = 1`), as the 1-slot broker of the earlier runs did. The broker and the server append to one file; the
converter orders the lines by CLOCK_MONOTONIC and renames dispatch jobs to threads (in dispatch order), tokens to the
admitted jobs in order, session ids to 1..NS in creation order.

Steps the converter derives from a logged evaluation, each bounded by what the model can take:

- `BStart`'s session and credential are read ahead from the thread's own `Claim`/`Auth` events.
- The server's `HOk` / `HRefuse` is the model's `BTop` (a job's first dispatch) or `BSlot` (a job the broker put back),
  logged in the HANDOFF's own message before the refusal's scan and before the broker reads the reply; a job put back
  and refused again, or a last try refused, stops the conversion (not a step of this model: CBRD-27430-seats).
- `CTCas (d, u)` failing is logged as "try u" with no "ok" before the pass's next entry.
- A request that ends the loop (CON_CLOSE) is `Exec`, `Top (FALSE)`, `ClientClose`; the read after a `WakeSeen` is
  dropped (the model leaves the wait at the wake). `EReset` precedes the `CStart` of a RESET; `Timeout (s)` precedes
  the daemon pass that scans s, `XEndPass` follows a pass that scanned.
- A connection refused at the claim logs no `Finish`/`FreeConn`/`Deact` (it never left the claim in the model).

| cfg | Run | Events | Verdict |
|---|---|---|---|
| `witness-trace-resume` | two JDBC clients share the last seat: 6 refusals, each serving the waiter by the scan's yield, 4 resumes, each keeps its session variable | 213 | accepted |
| `witness-trace-intran` | a client holds a transaction: the refusal's scan finds no idle session, the commit, the session takes the mark and yields itself | 105 | accepted |
| `witness-trace-probe` | raw wire: yield, a resume with a wrong password (the session kept again), with a wrong secret (refused), the right one; RESET yields; resume after a broker restart | 99 | accepted |
| `witness-trace-expire` | a kept session nobody resumes: the daemon's scan, second check and teardown; the client's next connection starts a new session | 90 | accepted |
| `reject-auth-flipped` | the probe run with the failed login logged as a success | — | refused at event 58 |
| `reject-yield-flipped` | the resume run with the first yielded `Finish` logged as an ordinary end | — | refused at event 37 |
| `reject-wake-without-cas` | the resume run with the first successful compare-and-swap of a refusal's scan dropped | — | refused at event 34 |

Actions no accepted run takes: `BTimeout` (the 60-second deadline), `Request` losing to a yield (a request in flight at
the yield; `witness-lost-request` reaches it in the model). Two databases are not recorded (one server in the runs).

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_master_adopt_paths.cpp` of the engine fork drives the code along the paths of
`AutoSessionPaths` and the recorded runs (cubrid-unit-test `TLA-PATHS.md`; [#705](https://github.com/xmilex-git/workspace/issues/705));
the path files are `unit_tests/tla_paths/CBRD-27430-B1b/*.path`, the driver `auto_session_driver`. The binary is the
remote specs' one: the server is booted in-process on the test's database and `broker_direct.cpp` is compiled into it,
an AUTO broker (ON while it dispatches a connection of the cfg's `OnT`, which the #689 cfgs of `AutoSessionPaths` write
into their CONSTANTS block so the path file carries it), and the server's seats are the path's `MaxSeats` (`bridge_css_seats_reset`, no DBA reserve). A thread of the model is a driver's loopback connection whose db_info the test
queues for the dispatch (`bridge_brd_queue_job`; a resume presents the session id and secret its connect reply gave,
`badsecret` a changed secret, `badauth` a wrong password). Actors: the dispatch, each session thread (named at
`drv.sess.start`), the server's channel thread (it parks at each control message and at the steps of one, and at a
refused HANDOFF's scan; it runs free between them, where it serves the dispatch's admitted HANDOFFs), and the session control daemon (its rounds through
`bridge_session_remove_expired_sessions`, `session_state_timeout` one second).

| Step | In the path test |
|---|---|
| `BStart`, `BTop`, `BSlot`, `BTimeout` | `brd_dispatch_job` to `brd.disp.start`; an admission runs to the end of the dispatch and the session thread starts; a refusal leaves the channel thread at `adopt.yield.cas` (its scan ran with the refusal) and the dispatch ends when the pass does; a job the broker puts back into its queue (the SEAT_HINT, or the deadline by `UNIT_TEST_CHOICE ("brd.seat.expired")`) the test takes out and dispatches again |
| `EReset` | `bridge_brd_reset_broker`: a RESET on the channel, as `cubrid broker reset` gives it |
| `CStart`, `CTCas`, `CTWake`, `CRMark`, `CRCas` | a "try" is the refusal's scan, already at `adopt.yield.cas`; a reset at `adopt.ctl.recv` and `handle_reset` (its pass in one hold) |
| `Create`, `Claim`, `Swap`, `Auth` | the session to `drv.sess.login` and on to `drv.sess.top` (the connect reply read there); `drv.sess.claimed`, `.claim_refused`, `.claim_gone`; `drv.sess.swapped`; `drv.sess.authed` |
| `Top`, `Rst`, `Wch` | `registry_auto_ready`: `adopt.auto.idle`, `.reset_yielded` / `.no_reset`, `.seat_yielded` / `.seat_unwanted`; a dirty boundary publishes nothing; an ON session's `Wch` is no step of the code (it returns before the seats' mark): the thread stays at `.no_reset` until its wait (#689) |
| `Request`, `Exec`, `WakeSeen`, `ClientClose` | a request whose end is the next `Top`'s boundary (END_TRAN commit, or an INSERT in a transaction) to `adopt.auto.begin`, run to `drv.sess.top`; a wake or the end of the stream to `adopt.auto.exit` |
| `KeepEnd` (#689) | the `Exec` before it ends its commit with the reset of a transaction's end (`UNIT_TEST_CHOICE ("cas.reset_flag")` in `cas_dispatch.c`): `FN_KEEP_SESS`, and the thread stops at `drv.sess.keep_sess`; then `adopt.auto.reclaim_yielded` (the thread's own binding yielded) and `adopt.auto.exit` |
| `Finish`, `EndSession`, `FreeConn`, `Deact`, `Send` | `adopt.auto.finished` / `.yield_ended` by the model's `st` before the step (the exchange's yield; whether it keeps is `EndSession`'s, so `on_not_kept` and `close_keeps` are seen there); `drv.sess.kept` / `.ended`; `drv.sess.conn_freed`; `drv.sess.deact`; `adopt.finish.done` |
| `Timeout`, `XScan`, `XRecheck`, `XTear`, `XEndPass` | a second passes; the round to `expiry.scanned` (between the iteration and the check under each candidate's mutex), `session.expire.locked`, `.erased` |

Compared after every step: the server's normal seats (`bridge_css_seats`; the model's `seats` less the threads past `FreeConn`, since the code gives the seat back at `css_free_conn`), each attached session's AUTO state by its driver's port
(`bridge_adoption_auto_state`, not while the channel thread is inside a pass the code does in one hold), the context a
resumed thread enters (the session's first context exactly when the model's `obs` equals `ver`). A session thread
comes from the pool (#672) and may have served a connection before: that it starts clean (the model's `dirtyStart`)
is the optdebug TLS-block check at its reset, not a comparison here. Under the planted `leak_on_yield` a yielded
session gives no seat back at either `FreeConn` or `Send`, and the seat comparison counts it so. A refused handoff
records whether the channel thread passed the scan's step (`adopt.yield.cas`); the model's `CStart` of the queued try
must agree: it scans when it finds a registered session, and the code passes the step with none registered too (the
planted `no_refusal_scan` passes neither). The sites tell what the model branches on: the claim's
result, whether the session was kept, whether the seats' mark was taken, whether the connection ended by a yield.

`AutoSessionPaths` is `AutoSession` with `ACTION_CONSTRAINT Followable`: `RefusalScanAtomic`, `ResetAtomic` (each pass in
one hold of `registry_mutex`), `RefusalInMessage` (a refusal comes when the channel thread is free with nothing queued
and the code's seats are full, and its scan is the next step), `TimeoutRefused` (the deadline's last try is refused
again with no idle session), `FirstTopDirty` (a connection starts in a transaction), `AdmitAfterQueue` (the channel
thread serves a HANDOFF after the control messages queued before it), `ExitNotYielded` (the end of the stream is read as
a request header, and `registry_auto_begin_request` takes the session from idle). `mutant-no-begin` was removed (see
Mutants); `reuse` has no path: the code starts a thread per connection, and the kernel-thread compare checks that on
every path. Every path has one database (`ND = 1`).

Items (`ctest -L CBRD-27430-B1b`; since #689 the 34 `AutoSessionPaths` cfgs, 14 witnesses and 20 mutants, with the 4
recorded runs and 3 rejects: 85 with the fixtures and `_mc` twins, all passing on engine `bfa6983d4b`, landed as fork `b704101610`): at first the 24 `AutoSessionPaths` cfgs (9 witnesses, 14 mutants, `witness-finished-live`), the
4 recorded runs and 3 rejects (`wake-without-cas` an event dropped, `auth-flipped` and `yield-flipped` an outcome
changed, `--flip`), each with its `_mc` twin: 65 with the fixtures, all passing (2026-12-13, engine `8ba92ce5cc`).
`tools/tla/mutant-paths`: `RESULT: OK`, 14 of 14, each build compiling its patched file and following its mutant path to
the end; `no_recheck` and `no_renew` drop optdebug's `assert (state->ref_count == 0)` (`session.c`) with the defect, the
same claim; a mutant path that ends with the daemon tearing a session a thread holds ends the run after its verdict
(the two threads wait on each other).


`tools/tla/mutant-paths` (2026-12-15, engine worktree `cas-fold-v2-672` at `799d70c342` on fork `c5bfd9b0c5`):
AutoSessionPaths 13 of 13 mutants killed (`RESULT: OK`); the 61 B1b items (with `_mc`) pass on the same build.

## Result

2026-12-16, after #689 (a KEEP_CONNECTION=ON session: the `OnT` connections, `KeepEnd`, ON sessions kept at a yield, a
broker reset marking ON sessions too; 7 mutants and 5 witnesses of `AutoSessionPaths` for it), `tools/tla/tla-check
--final docs/tla/CBRD-27430-B1b`: **`RESULT: OK`**, 88 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B1b-20261216-063754-1775615`: `AutoSession` and `AutoSession.live` 787,683 /
293,692 states, depth 48; `on` 375,649 / 143,476, depth 47; `on-both` 314,005 / 118,878, depth 42; `live-on`;
`scale-nd2` 2,219,479 / 779,010, depth 48; `scale-nt3` 100,914,459 / 32,624,843, depth 68 (3296 s); `scale-on-nd2`
1,687,609 / 582,774, depth 47; `scale-on-nt3` 74,699,085 / 24,128,051, depth 68 (2406 s); the 4 Apalache cfgs
(`apalache-indinv`, `-indinv3`, `-indinv-on`, `-indinv-on3`; 25 s to 50 s); 21 mutant and 13 witness cfgs of
`AutoSession`; 20 mutant and 14 witness cfgs of `AutoSessionPaths`; 4 trace witnesses and 3 rejects. Every pass cfg's
dead expressions carry their `dead-ok` reason. TLAPS 요청 없음. Path tests: the 85 B1b items (with `_mc`) pass on
the optdebug unit build of engine `bfa6983d4b` (on fork `ce364a1380`; landed as fork `b704101610` on `216e4b2a1e`, where B4 `TokenTable` 8 of 8 and B5 `DirectConnectFd` 5 of 5 mutants were killed again); `tools/tla/mutant-paths`: `AutoSessionPaths`
20 of 20 killed, and the patches the change broke were regenerated and killed again (`CBRD-27430-B3`
`reset_no_close`, `HaGate` 9 of 9; `CBRD-27430-stream` `yield_with_download`, `_tied_res`, `_upload`,
`StreamOwnership` 8 of 8). spec sha256: `AutoSession.tla` `a356f40b4b67…`, `AutoSession.cfg` `0e4d3264aaa0…`,
`AutoSessionTrace.tla` `b0a5c40ac080…`, `AutoSessionTraceData.tla` `d79e3a3c551c…`.

2026-12-14, after #672 (the seat wait at the broker: `BTop` refused, `BSlot`, `BTimeout` taking a free seat or
refused; `wanted` and the refusal's scan in the handoff's message; the stale cfgs removed), `tools/tla/tla-check
docs/tla/CBRD-27430-B1b`: **`RESULT: OK`**, 57 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B1b-20261214-230508-3445625`: `AutoSession` and `AutoSession.live` 293,692 /
787,683 states, depth 48; `scale-nd2` 779,010 / 2,219,479, depth 48; `scale-nt3` 32,624,843 / 100,914,459, depth 68
(3052 s); the 2 Apalache cfgs (23 s, 48 s); 14 mutant and 8 witness cfgs of `AutoSession`; 13 mutant and 9 witness
cfgs of `AutoSessionPaths`; 4 trace witnesses re-recorded on the #672 build (`tools/fold-v2/harness/r672/trace-b1b.sh`)
and 3 rejects. TLAPS 요청 없음. Path tests: the 61 B1b items (with `_mc`) pass on the optdebug unit build of the
#672 worktree (2026-12-14).

2026-12-13, after `no_begin` left the model and `NotFinished`, `AutoSessionPaths` and its cfgs were added (#705),
`tools/tla/tla-check docs/tla/CBRD-27430-B1b`: **`RESULT: OK`**, 61 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B1b-20261213-015929-603084`: `AutoSession`, `AutoSession.live` and the two
scale cfgs as before (706,024 / 288,207 states, depth 61; `scale-nt3` 68,219,331 / 23,409,425, depth 84); 15 mutant
and 9 witness cfgs of `AutoSession` (`mutant-reuse` among them: no path, see Path tests), the 2 Apalache cfgs, 14
mutant and 10 witness cfgs of `AutoSessionPaths` (`witness-finished-live` among them), 4 trace witnesses and 3
rejects.

2026-11-17, `tools/tla/tla-check docs/tla/CBRD-27430-B1b`: **`RESULT: OK`**, 38 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B1b-20261117-141118-3374099` (copy of the verdicts: tooling scratch
`fold-v2/b1b/tla-check-record.out`). The Result section was written after the run; the spec and cfg files are the
run's.

| cfg | Verdict | States (generated / distinct) | Depth |
|---|---|---|---|
| `AutoSession` (16 invariants + `IndInv`) | pass | 706,024 / 288,207 | 61 |
| `AutoSession.live` (`NoStuck`, `FairSpec`) | pass | 706,024 / 288,207 | 61 |
| `AutoSession.scale-nd2` | pass | 2,155,627 / 830,484 | 61 |
| `AutoSession.scale-nt3` | pass | 68,219,331 / 23,409,425 | 84 |
| 16 mutant cfgs | each the expected violation (14 invariants, 2 liveness) | 245 … 642,976 generated | 8 … 51 |
| 9 witness cfgs | each reached | 302 … 196,844 generated | 8 … 25 |
| `AutoSession.apalache-indinv` (`CInit`), `AutoSession.apalache-indinv3` (`CInit3`) | pass: `IndInv /\ Next => IndInv'` | Apalache, 39 s and 65 s | — |
| 4 `witness-trace-*` cfgs | accepted (the whole run consumed) | 93, 121, 102, 226 states | = events + 1 |
| 3 `reject-*` cfgs | refused | 60, 35, 39 states | — |

TLAPS: not requested. Engine: `cas-fold-v2` `d564c755e`; trace build libcubrid `526cc2beb905…` (optdebug, scratch
worktree of that commit, removed after the runs). Gate builds: optdebug libcubrid `aaffbceb2d72…`, release
`1f779e1f31de…`.

spec sha256:

```
5d515572385fa361d592b1758cd7fbf13667b44cc97b32d22e1a1aabb8cc5cbd  AutoSession.tla
58b762721597a30b1408a9920ee4091b4b73c3d62853f27b7ffde822234b4dc5  AutoSessionTrace.tla
23b69b32fac45ea0169eb1017038b0d401d24ed9ec4e17b89944a7d0f3326eed  AutoSessionTraceData.tla
e900b117a2082e5813120878d5a6253d23f1e86d7abe38e1f21e54227df74495  AutoSession.cfg
```

