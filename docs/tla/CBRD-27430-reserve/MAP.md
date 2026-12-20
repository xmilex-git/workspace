# CBRD-27430 reserve — the DBA reserve among a fold server's seats (#671, I5)

Map ticket [관리자 접속용 예약 자리](https://github.com/xmilex-git/workspace/issues/671), part of the
[CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). On develop a server counts its clients by client
type in `css_Conn_rules` under `css_Conn_rule_lock`: `max_clients` normal seats, one seat beyond them for an admin
client type (a command tool, `csql --sysadm`) that finds them full, and the HA seats. A CAS took its seat when it
connected with its user known. In the fold the server takes a session's seat when it adopts the connection, before
the login: the change adds a DBA reserve (`reserved_dba_clients`, default 3) that a normal client type enters when
the normal seats are full, and the login keeps it for a member of the DBA group, moves any other user to a normal
seat given back since the admission, or refuses it with -669 (`ER_CSS_CLIENTS_EXCEEDED`).

Module `DbaReserve` (plain TLA+, state-shaped): the four counters and each connection's conn flag; every action is
one `css_Conn_rule_lock` section of the code. Code read at fork `cas-fold-v2` `35069aa1cd` (after U4) plus the
change, branch `ws671` `c6ceb68160` (worktree `~/dev/cubrid-worktree/cas-fold-v2-671`).

Decisions (ADR 0084 I5 line; issue body, user 2026-12-07): the thin command tools keep the admin rule's one seat;
the reserve is one server parameter, default 3; a connection enters it only when the normal seats are full and a
non-DBA is cut with -669 after its login; a pool of the `dba` account filling the reserve is a manual caution.
Round 1 (orchestrator 2026-12-14): Q1 the parameter is `reserved_dba_clients` (server, integer 0–100, default 3,
restart only, 0 = develop's behavior); Q2 no new login time limit (cleartext handoffs and DIRECT_CONNECT carry the
login; SSL keeps its 60 s per read, as a develop CAS has); Q3 a non-DBA connection whose login finds a normal seat
given back moves to it, else -669, in one `css_Conn_rule_lock` section; Q4 a DBA connection in the reserve moves to
a normal seat given back through the admin rule's own move (`css_decrement_num_conn_internal`, CR_NORMAL_ONLY), no
new move path; Q5 claims C1–C5, plus a mutant that drops the decrement of the reserve → normal move.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `NonDbaNormal` | safety | A logged-in connection of a user outside the DBA group never holds a reserve seat. | issue body decision 2; round 1 Q5 |
| C2 | `Seats` | safety | The normal seats taken stay within `max_clients`, the reserve within `reserved_dba_clients`, the admin rule within its one seat, and the counters always equal the seats the connections hold, on every path (refusal at admission, failed login, -669, session end, kill). | round 1 Q5 |
| C3 | `NoEarlyRefuse` | safety | A connection of a normal client type is refused at admission only when the normal seats and the reserve are all taken. | issue body decision 2 ("일반 자리가 가득 찼을 때만 ... 예약 자리에 임시로 받고"); round 1 Q5 |
| C4 | `DbaNotCut`, witness `NotDbaReserved` | safety + witness | A DBA connection that arrives when the normal seats are full and a reserve seat is left gets through its login: its login never cuts it, and the outcome is reachable. | issue resolution 1; round 1 Q5 |
| C5 | `Quiet` | safety | When no connection holds a seat, every counter is 0. | round 1 Q5 ("모든 접속이 끝나면 두 카운터는 0 으로") |
| C6 | `NoEarlyCut` | safety | A non-DBA connection is cut at its login only when no normal seat is free (else it moves to one). | round 1 Q3. **Changed by #672 (Q14 (3), the user 2026-12-14):** a cleartext non-DBA whose login finds no normal seat is not cut: the server ends its session and sends the connection back to the broker's wait list of its database, marked to be admitted only to a normal seat; an SSL non-DBA waits in its reserve seat while fewer than `reserved_dba_clients`-1 non-DBAs wait there, else -669. Verified at the design level in `docs/tla/CBRD-27430-seats` (ReserveWait C13 `DbaNotBlocked`, C14 `DevelopParity`); this model's `Login` and its traces are rewritten with the implementing build of #672, whose trace replaces the run recorded here. |
| C7 | `ResOnlyWhenFull` | safety | A connection sits in the DBA reserve only while the normal seats are all taken. | round 1 Q4 (the admin rule's move) |
| C8 | `WaitCap` | safety | The SSL logins that wait in their reserve seat for a normal seat are counted, and fewer than `reserved_dba_clients` of them wait at once; only SSL connections in a reserve seat wait. | #672 D14 / Q14 (3) (the user 2026-12-14): an SSL non-DBA waits in its reserve seat while fewer than R - 1 others wait there |
| C9 | `DbaNotBlocked` | safety | A DBA connection is never refused because waiting SSL logins hold every reserve seat. | #672 Q14 (3): the wait leaves a reserve seat for a DBA |
| C10 | `KnownNormalOnly`, witness `NotReturned` | safety + witness | A connection its broker hands over again after its login went back (SESSION_RETURN) never enters the reserve: its next admission takes a normal seat only. | #672 D14 / Q14 (3): the returned cleartext non-DBA waits at its broker for a normal seat |
| C11 | `DbaNotHeld` | safety | A new connection does not wait at its broker behind connections that wait for a normal seat only, so a DBA reaches a free reserve seat while non-DBA connections wait there. | #672 resolution condition "가득 찬 서버에 DBA 가 붙는다" (orchestrator 2026-12-14); found by `test_fold_dba_reserve_connects` on 2026-12-14, which the models of the seats (the broker's list, no DBA) and of the reserve (no broker list) each missed |
| C12 | `Seats` (mutant `read_after_dealloc`), witness `NotReusedEntry` | safety + witness | `css_free_conn` reads `client_type` and `fold_seat` from locals saved before `css_dealloc_conn` returns the entry to the LIFO free list and unlocks `css_Rwlock_free_conn_anchor`, so concurrent reuse of that entry (`css_make_conn` setting `DB_CLIENT_TYPE_UNKNOWN` or a new seat) cannot leak or decrement the wrong seat. | #750 (ADR 0082); found by ws-658 seat probe on `aa763905c4` |

Not claimed: which connection a normal seat given back moves over (seats are pools, as the admin rule's are), the
order of the admin rule and the reserve in that move (the admin rule is first, `css_Conn_rules` order), and the
HA seats (HA off: their rule is `CR_RESERVED_FIRST` and takes a normal seat through the same `CR_NORMAL_ONLY`
functions the model's `DecN` covers).

## Refinement map

Shared state, all under `css_Conn_rule_lock` (`connection_sr.c`):

| Variable | Code | Writers |
|---|---|---|
| `cnt.n` | `css_Conn_rules[CSS_CR_NORMAL_ONLY_IDX].num_curr_conn` | `css_increment_num_conn_internal`, `css_decrement_num_conn_internal`, through the three fold functions below |
| `cnt.a` | `css_Conn_rules[1].num_curr_conn` (admin rule, CR_NORMAL_FIRST) | same |
| `cnt.rc` | `css_Conn_rules[CSS_CR_DBA_RESERVE_IDX].num_curr_conn` (CR_NORMAL_FIRST, admits no client type: `css_is_no_client`) | `css_increment_num_conn_fold`, `css_settle_fold_seat`, `css_decrement_num_conn_fold`, the CR_NORMAL_ONLY move |
| `cnt.k` | `css_Dba_reserve_admitted` | the three fold functions |
| `seat[x]` | the session's seat: `seat` local of `handle_handoff` / `handle_direct_connect`, then `session_params::seat`, then `conn->fold_seat` (`CSS_FOLD_SEAT_RULE` = normal or admin by client type, `_DBA_RESERVE` = res, `_NONE` after a cut); in `css_free_conn`, the local copies `client_type` and `fold_seat` saved before `css_dealloc_conn` | single owner: the adoption thread until `session_start_release`, then the session thread |
| `connSeat[x]` | the entry's `client_type`/`fold_seat` fields while `pc[x] = "freeing"`, after `css_dealloc_conn` returned it to the LIFO free list and unlocked `css_Rwlock_free_conn_anchor` | session thread on `Dealloc`/`KillDealloc`, then any `Admit` via `MayReuse` (simulating `css_make_conn` / `css_initialize_conn` / `driver_session_run`) |
| `reusedEntry` | ghost boolean set when `FreeRel` sees `connSeat[x] # seat[x]` | `FreeRel` |
| `pc[x]` | where the session is: `adm` from the adoption to `registered = true` (`driver_session.cpp`), `in` after its `css_settle_fold_seat`, `freeing` between `css_dealloc_conn` and `css_decrement_num_conn_fold` (when `ReuseWindow = TRUE`) | control state |

| Action | Code | One step because |
|---|---|---|
| `Admit` (normal, res, admin, refused) | `adoption.cpp` `handle_handoff` → `css_increment_num_conn_fold` (`connection_sr.c`); `handle_direct_connect` the same | the whole decision is one `css_Conn_rule_lock` section; a refusal sends `HANDOFF_REJECT CLIENTS_EXCEEDED` after it, outside the lock, touching no counter |
| `Login` (kept, moved, cut) | `driver_session.cpp` `driver_session_run` after `registered = true` → `css_settle_fold_seat (&conn->fold_seat, au_is_dba_group_member (Au_user))` | `is_dba` is the session's own state read before the call; the decision, the move and the cut's give-back are one `css_Conn_rule_lock` section (Q3); the -669 reply and the retire come after it |
| `LoginFail` | an adoption undone after its seat: `adopt.clients_exceeded` choice, thread creation failure, a stop's refusal, a failed ACK (`adoption.cpp` `handle_handoff`), the stop's refusal of a direct connect (`handle_direct_connect`); `driver_session_run`'s missing thread entry and missing conn entry; a failed login, SSL handshake or health check (`goto retire` → `css_free_conn`) | each calls `css_decrement_num_conn_fold` with the seat the admission took: one `css_Conn_rule_lock` section |
| `End` | `driver_session_run` `retire:` → `css_free_conn` → `css_decrement_num_conn_fold (client_type, fold_seat)` (atomic when `ReuseWindow = FALSE`) | one section on configs without entry reuse (`scale-2`, `ssl`) |
| `Kill` | `KILL TRANSACTION` (`css_wake_session_of_tran`), the server's stop (`manager::stop` shuts the session's fd down), the client's process killed: the request loop ends, `retire:` as `End` (atomic when `ReuseWindow = FALSE`) | the same call as `End` |
| `Dealloc` / `KillDealloc` | `css_free_conn` step 1 when `ReuseWindow = TRUE`: `css_dealloc_conn(conn)` returns the entry to the LIFO free list and unlocks `css_Rwlock_free_conn_anchor` | models the reuse window before `css_decrement_num_conn_fold` |
| `MayReuse` (in `Admit`) | `css_make_conn` popping a freed entry (`css_initialize_conn` sets `DB_CLIENT_TYPE_UNKNOWN`, then `driver_session_run` writes the new seat) | runs inside `Admit` whenever a connection is in `"freeing"` and `ReuseWindow = TRUE` |
| `FreeRel` | `css_free_conn` step 2 when `ReuseWindow = TRUE`: `css_decrement_num_conn_fold` reads `connSeat[x]` under `read_after_dealloc` (pre-fix) or `seat[x]` (fixed local snapshot) | one `css_Conn_rule_lock` section |
| `DecN` (in `Rel`) | `css_decrement_num_conn_internal`, `CR_NORMAL_ONLY` case: the loop over `CR_NORMAL_FIRST` rules (admin first, then the reserve), else `num_curr_conn--` | called inside the caller's section |
| `Rel` | `css_decrement_num_conn_fold`: `RULE` → `css_decrement_num_conn` by client type; `DBA_RESERVE` → `css_Dba_reserve_admitted--`, then a moved session gives its normal seat back (`DecN`) or the reserve seat (`num_curr_conn--`); `NONE` → nothing | one section |
| `Held` (in `Admit`) | `broker_direct.cpp` `brd_dispatch_job`: a new connection (`!pj->waiting`) is parked behind its database's wait list only when a job there is not `normal_seat_only`; the returned ones (`seat_return`, `normal_seat_only`) are the model's `known` idle connections | the check and the park are one `waits_mutex` section |
| `Done` | none: every client has made its connections | stutter at the end of a run |

Callers of the protocol entries (code-index `callers`): `css_increment_num_conn_fold` — `handle_handoff`,
`handle_direct_connect`; `css_settle_fold_seat` — `driver_session_run`; `css_decrement_num_conn_fold` —
`handle_handoff` (4 sites), `handle_direct_connect` (2), `driver_session_run` (2), `css_free_conn`. The two other
admissions, `master_connector.cpp` (an early client type cub_master hands over) and `internal_session_run` (the HA
applier), keep `css_increment_num_conn` by client type and a conn flag `RULE`: they never enter the reserve, and
their `css_free_conn` gives back what develop gave back.

## Fault table

| Fault | Modeled | Where |
|---|---|---|
| error return | yes: `LoginFail` from `adm` | every adoption failure after the seat, a failed login, SSL handshake or health check |
| interrupt / KILL TRANSACTION | yes: `Kill` from `adm` or `in` | the session's loop ends at `retire:` |
| lock timeout, deadlock victim | not applicable | `css_Conn_rule_lock` is a mutex taken without a wait bound; no lock manager request in the steps |
| conditional latch failure | not applicable | no page latch |
| OOM | yes, as `LoginFail` | `std::thread` creation after the seat; a `bad_alloc` of the binding comes before the seat (no counter) |
| crash / `kill -9` of the server | not applicable | the counters are process memory and die with it |
| spurious wakeup | not applicable | no condition wait |
| concurrent DML, vacuum, checkpoint, HA log apply, nested statement | not applicable | no page, version or snapshot read |
| a seat given back while a login decides | yes | `End`/`Kill` (or `FreeRel`) of another connection between this connection's `Admit` and `Login` (the move of Q3 meets the move of `DecN`: `witness-moved`, `witness-dba-moved`) |
| `css_free_conn` entry reused between `css_dealloc_conn` and `css_decrement_num_conn_fold` | yes (`ReuseWindow = TRUE` in `DbaReserve`, `scale-freeconn`, `apalache-indinv`, `mutant-read-after-dealloc`, `witness-reused-entry`, `DbaReserveTrace*`; `FALSE` in `scale-2`/`ssl` to keep state space bounded) | `Dealloc`/`KillDealloc`, `MayReuse`, `FreeRel` |

## Mutants

| cfg | Mutant | Code it plants | Expect |
|---|---|---|---|
| `mutant-no-reserve-cap` | `no_reserve_cap` | the reserve's bound dropped in `css_increment_num_conn_fold` | violation `Seats` (C2) |
| `mutant-reserve-first` | `reserve_first` | a normal client type enters the reserve before the normal seats | violation `ResOnlyWhenFull` (C7) |
| `mutant-no-login-check` | `no_login_check` | `css_settle_fold_seat` keeps every user's reserve seat | violation `NonDbaNormal` (C1) |
| `mutant-login-move-no-dec` | `login_move_no_dec` | the reserve → normal move of a login without its decrement of `css_Dba_reserve_admitted` (round 1 Q5) | violation `Seats` (C2) |
| `mutant-login-any-move` | `login_any_move` | the cut replaced by a move that takes a normal seat with none free | violation `Seats` (C2) |
| `mutant-cut-leak` | `cut_leak` | the cut leaves its reserve seat counted | violation `Seats` (C2) |
| `mutant-res-end-plain` | `res_end_plain` | the end of a reserve session always gives a reserve seat back, moved or not | violation `Seats` (C2) |
| `mutant-abort-by-type` | `abort_by_type` | a reserve session's seat given back by its client type (the develop call `css_decrement_num_conn`) | violation `Seats` (C2) |
| `mutant-no-migrate` | `no_migrate` | the CR_NORMAL_ONLY move skips the reserve | violation `ResOnlyWhenFull` (C7) |
| `mutant-migrate-no-dec` | `migrate_no_dec` | the move to a normal seat without the reserve's decrement | violation `Seats` (C2) |
| `mutant-dba-cut` | `dba_cut` | `css_settle_fold_seat` cuts a member of the DBA group as well | violation `DbaNotCut` (C4) |
| `mutant-wait-no-cap` | `wait_no_cap` | the SSL wait without its bound (`css_fold_seat_wait_begin` admits every SSL login) | violation `DbaNotBlocked` (C9) |
| `mutant-returned-takes-reserve` | `returned_takes_reserve` | a returned connection's admission without `normal_only` | violation `KnownNormalOnly` (C10) |
| `mutant-behind-returned` | `behind_returned` | `brd_dispatch_job` parks a new connection behind any waiting one, the returned ones too (the code before 2026-12-14) | violation `DbaNotHeld` (C11) |
| `mutant-read-after-dealloc` | `read_after_dealloc` | `css_free_conn` reads `conn->client_type` and `conn->fold_seat` after `css_dealloc_conn` unlocked the free list (`FreeRel` reads `connSeat[x]` instead of `seat[x]`; pre-fix `aa763905c4`) | violation `Seats` (C12) |

C8's count is checked by `WaitCap` itself and its bound by `wait_no_cap` through C9. C3, C5 and C6 are each a consequence the mutants above also break where they break `Seats`; no mutant targets
them alone: C3's guard is the reserve's bound (`no_reserve_cap` turns a refusal into an admission, never the
other way), C5 is `Seats` with no seat held, and C6's alternative (cut without the move) is `no_migrate`'s shape.

## Witnesses

| cfg | Outcome |
|---|---|
| `witness-dba-reserved` | C4: a DBA connection logged in on a reserve seat |
| `witness-cut` | a non-DBA connection cut with -669 at its login |
| `witness-moved` | a non-DBA connection admitted into the reserve takes, at its login, the normal seat a session gave back |
| `witness-dba-moved` | a logged-in DBA connection of the reserve moved to a normal seat another session gave back |
| `witness-admin-reserved` | an admin client type on its own seat with the normal seats full |
| `witness-refused-full` | a normal client type refused at admission with everything full |
| `witness-finished` | the run to its end: every client made its connections and none holds a seat |
| `witness-waited` | an SSL login got a normal seat after a wait in its reserve seat |
| `witness-returned` | C10: a returned connection admitted again, on a normal seat |
| `witness-reused-entry` | C12: `FreeRel` runs after `MayReuse` overwrote the freed entry (`connSeat[x] # seat[x]`) |

## Dead expressions

| Lines | Why |
|---|---|
| DbaReserve.tla:125 | `Admit`'s branch of `mutant-behind-returned` only (a new connection held behind returned ones) |
| DbaReserve.tla:136, DbaReserve.tla:137 | `Admit`'s branch of `mutant-reserve-first` only |
| DbaReserve.tla:154, DbaReserve.tla:155, DbaReserve.tla:156, DbaReserve.tla:157 | `Login`'s branch of `mutant-dba-cut` only |
| DbaReserve.tla:168, DbaReserve.tla:169, DbaReserve.tla:170 | `Login`'s branch of `mutant-login-any-move` only |
| DbaReserve.tla:165, DbaReserve.tla:166, DbaReserve.tla:185, DbaReserve.tla:187, DbaReserve.tla:188, DbaReserve.tla:189, DbaReserve.tla:190, DbaReserve.tla:191, DbaReserve.tla:192, DbaReserve.tla:193, DbaReserve.tla:194 | the SSL wait (`Login`'s wait branch, `WaitEnd`) in `DbaReserve.cfg` (`SSL = {}`, `R` 1: no wait below R - 1 = 0): it fires in `DbaReserve.ssl.cfg` and `scale-2` (`SSL` {u3}, `R` 2) |
| DbaReserve.tla:134 | the admin refusal (the admin seat taken and the normal seats full) in `scale-2`, which has one admin client: it fires in `DbaReserve.cfg` (two admins) |
| `End` / `Kill` (`ReuseWindow = FALSE`) | disabled when `ReuseWindow = TRUE` (`DbaReserve`, `scale-freeconn`); replaced by `Dealloc`/`KillDealloc` + `FreeRel` |
| `Dealloc` / `KillDealloc` / `FreeRel` (`ReuseWindow = TRUE`) | disabled when `ReuseWindow = FALSE` (`scale-2`, `ssl`); replaced by atomic `End`/`Kill` |

## Bounds

`DbaReserve.cfg`: Users {u1, u2}, Dbas {d1}, Admins {t1, t2} (two, so the admin refusal is reached), `MaxN` 1,
`R` 1, 2 connections per client, 1 kill, `ReuseWindow` TRUE. `scale-2`: Users {u1, u2, u3}, Dbas {d1}, Admins {t1}, `MaxN` 2, `R` 2, `ReuseWindow` FALSE. `scale-freeconn`: Users {u1, u2}, Dbas {d1}, Admins {t1}, SSL {}, `MaxN` 1, `R` 2, 2 connections per client, 1 kill, `ReuseWindow` TRUE. `ssl`: `ReuseWindow` FALSE.
The trace cfgs: 11 users, 3 DBA users, 3 admin clients, `MaxN` 10, `R` 2, 6 connections each, no kill, `ReuseWindow` TRUE (`DbaReserveTrace.tla` runs an unlogged `DeallocEv` before each `Rel` of an `"in"` connection).
The inductive check (Apalache, `apalache-indinv`): the role sets of the main cfg, `MaxN` 1..3, `R` 0..3,
`MaxRounds` 1..3, `MaxKill` 0..2, `ReuseWindow` TRUE.

## Trace validation

Instrumented build: scratch worktree `~/dev/cubrid-worktree/cas-fold-v2-671-trace` at `c6ceb68160` plus 48 added
lines in `connection_sr.c` (`TLATRACE seq=<n> p=- a=<Admit|Login|Rel> ...` with the four counters after the step,
written inside every `css_Conn_rule_lock` section of a fold seat, to `$CUBRID_TLA_TRACE.<pid>`; the script that adds
them is `tools/fold-v2/harness/r671/instrument.py`), optdebug install `~/optdebug/CUBRID-cas-fold-v2-671-trace`.
Run `traces/run1.log`: `tools/fold-v2/harness/r671/smoke.sh` on that install (max_clients=10, reserved_dba_clients=2,
thin csql sessions, 12 cases RESULT: OK), 76 events: Admit normal / res / admin / refused, Login kept / moved / cut,
Rel of a rule seat and of a reserve seat, before a login (a wrong password on a normal seat and on a reserve seat)
and after it.

`DbaReserveTrace.tla` picks the connection an event is about with CHOOSE among the interchangeable ones of its role
and place (11 users do not fit TLC's bound on a SYMMETRY permutation set, and a free choice per event explodes:
1.9M distinct states at depth 13 of a 20-event prefix); what it leaves open is what the build does not log —
whether a reserve connection's user is in the DBA group, and whether a seat given back was before or after a login.
A login that keeps a normal or admin seat changes no counter and is not logged (`css_settle_fold_seat` is called
only for a reserve seat): such a connection stays at `adm` in the trace spec and gives its seat back through
`LoginFail`, whose counter change is `End`'s.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-run1` | the run | accepted: depth 77 = 76 events |
| `reject-drop-move` | the first `Login moved` dropped | refused at event 55 (depth 55) |
| `reject-cut-as-kept` | the cut reported as a DBA's kept seat | refused at event 24 |
| `reject-swap-admit-rel` | the first reserve admission swapped with the release after it | refused at event 23 |

Not in a recorded run: the broker handoff's admission (`handle_handoff`: the same `css_increment_num_conn_fold`
as DIRECT_CONNECT; the fold items `test_fold_dba_reserve_*` drive it through a broker with CCI) and `Kill` (the same
`css_free_conn` call as `End`).

## Result

2026-12-20, after adding `ReuseWindow`, `connSeat`, `reusedEntry`, `Dealloc`/`KillDealloc`/`FreeRel`/`MayReuse`,
C12, `mutant-read-after-dealloc`, `witness-reused-entry`, and `DbaReserve.scale-freeconn.cfg` (#750, ADR 0082),
`tools/tla/tla-check --final docs/tla/CBRD-27430-reserve`: `RESULT: OK`, run
`.git_ignored_dir/scratch/tla/CBRD-27430-reserve-20261220-204534-314153` (34/34 PASS; `DbaReserve.apalache-indinv`
by Apalache, 26 s). TLAPS 요청 없음. Engine: `cf750` branch `ws750` `36b3fcbbe6` (on `aa763905c4`).
Spec sha256: `DbaReserve.tla` `21f5c3c4f38c…`, `DbaReserveTrace.tla` `61a1d84dcb4b…`, `DbaReserveTraceData.tla` `104ce0f4c76c…`.

| cfg | Distinct / generated states | Depth |
|---|---|---|
| `DbaReserve` (`ReuseWindow = TRUE`) | 8,959,958 / 52,433,178 | 29 |
| `scale-2` (`SSL = {u3}`, `ReuseWindow = FALSE`) | 3,016,725 / 20,911,624 | 26 |
| `scale-freeconn` (`ReuseWindow = TRUE`) | 1,643,027 / 9,027,689 | 26 |
| `ssl` (`ReuseWindow = FALSE`) | 1,074,811 / 6,631,553 | 26 |
| `witness-finished` | 408,915 / 1,997,674 | 15 |
| `witness-reused-entry` | 265 / 336 (violation `NotReusedEntry` at depth 6) | 6 |
| `mutant-read-after-dealloc` | 299 / 375 (violation `Seats` at depth 6) | 6 |
| `DbaReserveTrace.witness-trace-run1` (`ReuseWindow = TRUE`) | 1,002 / 1,429 | 84 |

The runs below are the records before #750.

2026-12-14, after the SSL wait in the reserve seat, `known` (normal_only), C8–C10 and then C11 (`DbaNotHeld`, the
broker's park behind returned connections) were added (#672, Q14 = 3), `tools/tla/tla-check
docs/tla/CBRD-27430-reserve`: `RESULT: OK`, run `.git_ignored_dir/scratch/tla/CBRD-27430-reserve-20261214-234638-3559015`
(31 PASS; `DbaReserve.apalache-indinv` by Apalache, 12 s). TLAPS 요청 없음.

| cfg | Distinct / generated states | Depth |
|---|---|---|
| `DbaReserve` | 605,935 / 3,501,509 | 24 |
| `scale-2` (`SSL = {u3}`) | 3,016,725 / 20,911,624 | 26 |
| `ssl` | 1,074,811 / 6,631,553 | 26 |
| `witness-finished` | 431,365 / 2,138,435 | 15 |
| `mutant-behind-returned` | 198 / 252 (violation `DbaNotHeld` at depth 5) | 5 |
| `DbaReserveTrace.witness-trace-run1` (the run of 2026-12-14 morning, still accepted) | 369 / 488 | 77 |

The run below is the record of the model before #672.

2026-12-14, `tools/tla/tla-check docs/tla/CBRD-27430-reserve`: `RESULT: OK`, run
`.git_ignored_dir/scratch/tla/CBRD-27430-reserve-20261214-105757-455558` (25 PASS).

| cfg | Distinct / generated states | Depth |
|---|---|---|
| `DbaReserve` | 451,589 / 2,720,355 | 23 |
| `scale-2` | 1,139,399 / 8,472,505 | 23 |
| `witness-finished` | 357,072 / 1,884,521 | 15 |
| the other witnesses, the 11 mutants | under 1,200 each | 2–6 |
| `DbaReserveTrace.witness-trace-run1` | 806 / 1,066 | 77 |
| the 3 rejects | 23–118 | 23–55 |

Apalache `apalache-indinv` (IndInv inductive over `MaxN` 1..3, `R` 0..3, `MaxRounds` 1..3, `MaxKill` 0..2): pass.
TLAPS 요청 없음. Spec sha256 (`summary.txt` of the run): `DbaReserve.tla` 46d36097…, `DbaReserveTrace.tla` 2fc65028…,
`DbaReserveTraceData.tla` 104ce0f4…. Engine: fork `cas-fold-v2` `35069aa1cd` + `ws671` `c6ceb68160`; the trace ran
on the instrumented build of `c6ceb68160` (`~/optdebug/CUBRID-cas-fold-v2-671-trace`). Landed on fork `cas-fold-v2` as
`803ae95ef8` (rebased onto #716 and #720; its engine code is `c6ceb68160`'s: the commits between touch the unit tests
and the RemoteChannel items' environment only). Path tests 44/44 on the optdebug and release unit builds; fold+tla
`-j 8`: optdebug 2034/2036 on `51ff1a008a` (the two RemoteChannel witness-exceeded items, fixed in the landed commit:
17/17 after), release 2028/2028 on `f8ada84e1c`; `tools/tla/mutant-paths` RESULT: OK for this directory (11/11) and
the regenerated B1a, B5, remote patches.

## Path tests (cubrid-unit-test)

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_dba_reserve_paths.cpp`, one item per witness, mutant, trace-witness and reject cfg
(22 path files in `unit_tests/tla_paths/CBRD-27430-reserve/`, each with its `_mc` twin: 44 items), mutant patches
in `mutants/` (one per `Mutant` value, 11). The test's thread takes every action in the path's order (each is one
`css_Conn_rule_lock` section), calling the three fold functions, and compares the counters (`bridge_css_seats`) and
each connection's seat after every step; a reject path's flipped event (`ev_dba`, `ev_out`) is compared with the
code's outcome.

`mutant-behind-returned` has no path item: the rule it breaks is the broker's (`brd_dispatch_job`), which this
driver, calling the server's seat functions only, does not run. Its check is the fold item
`test_fold_dba_reserve_connects`: on the code before the fix its DBA session waited behind a returned public
connection and was refused at its 5 s login timeout (`ut-census`, 2026-12-14); after it, the DBA gets a reserve
seat. 44/44 pass on the optdebug unit build of `c6ceb68160`.
