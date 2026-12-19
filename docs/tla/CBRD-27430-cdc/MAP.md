# CBRD-27430 cdc — the CDC session on fold sessions (#719)

Map ticket [CDC API를 fold 세션 위로](https://github.com/xmilex-git/workspace/issues/719), part of the
[CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). On develop the CDC API (`src/api/cubrid_log.c`, in
`libcubridcs`) logged in with `db_restart`, checked the DBA group on the client, shut the client down and opened a
second, identity-less channel through cub_master (`css_connect_to_log_server`), proved its account with a
challenge (`NET_SERVER_CDC_AUTH_CHALLENGE`/`RESPONSE`, CBRD-27436) and drove the server's one CDC session with the
`NET_SERVER_CDC_*` requests. U4 removed that channel. In the fold the API opens a fold session through cub_master
(`FOLD_REQUEST`, `DIRECT_CONNECT`, as the HA log receiver and the remote thin csql do), the session's login is the
authentication, and each CDC request is a `CAS_FC_CSQL_REQUEST` sub-command served on the session's thread.

Module `CdcSession` (plain TLA+, state-shaped): which session owns the server's CDC session (`cdc_Session_owner`),
how another session's START takes it over, and what happens to the session that lost it. Code read at fork
`cas-fold-v2` `1613e4aead` (develop merge-base `7ccb5bc867`); the implementation's coordinates below are of `36ad4626bc`
on fork `cas-fold-v2` (the coordinates were grounded on `3d9e0b0569`; the files they name are unchanged since).

Decisions: orchestrator round 1 (2026-12-14): the change touches concurrency (grill-with-tla); the skeleton above;
taking over and an abnormal end give develop's output; a takeover must be shown never to end a session that is not
the CDC owner (claim C3); Q2 authentication by the fold session's login with the DBA-group check at START_SESSION
(remote cleartext as #682 Q3); Q1 (user): the API ships in a new `libcubridcdc.so` holding `cubrid_log.c` only.
Round 2 (orchestrator 2026-12-14): Q5 "revoke" — a START only moves the owner and the old owner's session ends
itself (principles "A lifetime bug is fixed at the owner"); Q6 (c) — the CDC session takes a seat for its login only
and gives it back after (develop measured: a running consumer beside ten csql at `max_clients=10`), through #671's
`CSS_FOLD_SEAT_NONE`; the expected output for a password-protected account is the passwordless one (develop cannot
log such an account into CDC: CBRD-27432's salted passwords and CBRD-27436's challenge client, recorded in #662).

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `NonDbaNeverOwns` | safety | A session whose user is outside the DBA group never owns CDC. | #719 resolution 4 ("인증은 develop 과 같은 조건"), develop `cubrid_log_db_login` `au_is_dba_group_member`, `scdc_auth_response` `is_dba` |
| C2 | `OwnerStable` | safety | CDC leaves its owner only by the owner's END_SESSION or another session's START_SESSION; a session's end (kill -9, a closed socket) releases nothing, as on develop. | develop `scdc_start_session` comment (restarted client reconnects), `cdc_Session_owner` writers; round 1 ("비정상 종료 뒤 상태는 develop 출력") |
| C3 | `NoForeignEnd` | safety | A takeover never ends a session other than the old owner it took CDC from; a session that sends no CDC request is ended by its own client only. | orchestrator round 1 (new claim) |
| C4 | `NoOkAfterTakeover` | safety | Once another session's START took CDC, no successful CDC reply reaches the old owner's connection: its next request, or the reply of the one it is serving, ends its session (its client reads -10, as develop's old client does). | develop probe `holdA extract rc=-10`, `finalize rc=-3` (`.git_ignored_dir/scratch/ws719/golden-develop.log`); round 2 Q5 |

Not claimed: the producer protocol (`cdc_pause_producer`, `cdc_wakeup_producer`, the loginfo queue) — the change
calls the same functions under the same locks, from a session thread instead of a legacy worker thread (fault
table); the order of two concurrent CDC requests of one session (a client waits for each reply).

## Refinement map

| Variable | Code | Writers, protection |
|---|---|---|
| `owner` | `cdc_Session_owner` {fd, client_id, busy} (`log_manager.c:211`) | `log_extract_owner_claim` / `_end_request` / `_release` under `owner->lock` (`log_manager.c:15702-15858`); a fold session's conn entry has no socket (`css_make_conn (INVALID_SOCKET)`, `driver_session.cpp:604,1157`), so its identity is `client_id` (`log_extract_owner_is_owner_locked`, `log_manager.c:15860`) |
| `st[s]` | the fold session's socket and registry entry | `driver_session.cpp` session loop / `retire` (the session's own thread); `ClientGone` = the client's close or kill -9 |
| `slot[s]` | the session's transaction index | `logtb_assign_tran_index` at login, freed at the end; reused by later sessions |
| `pc[s]` | the session thread inside `fn_csql_request` (`cas_csql.cpp`) on a CDC sub-command, in `cdc_request` (`network_interface_cl.c:6228`) | the session's own thread |
| `pend[s]` | mutants `end_*`: the old owner's handle the START recorded (`prev_fd`, `prev_client_id` on develop) | the START's thread |

| Action | Code | One step because |
|---|---|---|
| `Open` | `adoption.cpp` `handle_direct_connect` → `driver_session.cpp` login (`db_restart_ex`) | the session is invisible to CDC until it sends a request |
| `ClientGone` | the session thread's read fails → `retire` | no CDC code runs on it on develop (no hook on the close of a CDC connection) |
| `Send` | `cubrid_log.c` one request, then a blocking read | the client waits for each reply |
| `StartClaim` | `cdc_request`: the DBA check (`au_is_dba_group_member (Au_user)`, `network_interface_cl.c:6233`, before the request bracket), then `xcdc_start_session` (`network_interface_sr.cpp:1303`): `log_extract_owner_claim (&cdc_Session_owner, thread_p, true, …)`, the producer paused and the configuration set; the owner checked again before the reply | the claim is one `owner->lock` section; the DBA check reads the session's own user; the second check finds the claimer owning CDC unless another START came in between, which ends the claimer as `OpReply` does |
| `StartEndPrev` | mutants `end_*` only: develop's `css_find_conn_from_fd (prev_fd)` + `rmutex` check + `css_request_shutdown_conn` (`network_interface_sr.cpp:1747-1772`) | outside the owner lock, one conn `rmutex` section |
| `OpAdmit` | `log_extract_owner_is_owner` at the head of `xcdc_find_lsa` / `xcdc_get_loginfo_metadata` / `xcdc_get_loginfo` (`network_interface_sr.cpp:1497,1568,1681`), up to the step site `cdc.served` (`cdc.refused` for a refusal, `network_interface_cl.c:6274`) | one `owner->lock` section |
| `OpReply` | `cdc_request`: `log_extract_owner_is_owner` again before the reply (`owner_lost`), then `cas_csql.cpp` CAS_CSQL_SUB_CDC answers FN_CLOSE_CONN when lost; develop replies without it | one `owner->lock` section, then the send |
| `EndReq` | `xcdc_end_session` (`network_interface_sr.cpp:1701`): owner check, `cdc_cleanup`, `log_extract_owner_release`; a refusal ends the session (`owner_lost`) | the release is one `owner->lock` section; `cdc_cleanup` runs between the check and it (same as develop) |

## Fault table

| Fault | Where | Modeled |
|---|---|---|
| crash / kill -9 of the client | between any two requests and inside one | `ClientGone` at every state of an open session |
| error return | the DBA check (non-DBA, unknown user, wrong password: the login fails before any CDC request) | non-DBA: `StartClaim` refusal; a failed login never opens a session (not a CDC state) |
| interrupt / cancel | the metadata wait (`cdc_make_loginfo`) | not modeled: the wait ends by the producer or the extraction timeout, then `OpReply`; a closed connection only drops the reply |
| client id reuse | `css_get_next_client_id` (`connection_sr.c:219-240`) wraps at `INT_MAX - 1` and skips live ids | not modeled: ids are unique within a server run at any realistic count |
| transaction slot reuse | `logtb_assign_tran_index` | modeled: `slot`, reused by a later session (`witness-slot-reused`) — the handle of `mutant-end-by-slot` |
| producer pause/wakeup, queue | `cdc_pause_producer`, `cdc_set_configuration`, `cdc_reinitialize_queue` | not modeled: unchanged functions and locks; the only change is the calling thread (a session thread instead of a legacy worker), both run one request at a time per client |
| server stop | `adoption::stop` ends every session | covered by `ClientGone` (the session ends without END_SESSION) |
| the CDC session's seat | `driver_session.cpp` after the login: `css_decrement_num_conn_fold (conn->client_type, conn->fold_seat)`, then `conn->fold_seat = CSS_FOLD_SEAT_NONE` (round 2 Q6 (c)) | not modeled here: the give-back is the session end's own seat release (one `css_Conn_rule_lock` section, the `DbaReserve` model's `Seats` claim in `docs/tla/CBRD-27430-reserve`) taken earlier, and `fold_seat` is written and read (`css_free_conn`) by the session's thread alone; checked at runtime by `seats.sh` (a consumer beside `max_clients` sessions) |

## Mutants

| cfg | Mutant | Code it plants | Expect |
|---|---|---|---|
| `mutant-skip-dba` | `skip_dba` | no DBA-group check before `xcdc_start_session` (`cdc_request`'s `dba_group` always true) | violation `NonDbaNeverOwns` (C1) |
| `mutant-release-on-close` | `release_on_close` | a session end that clears `cdc_Session_owner` whoever owns it (in `xboot_unregister_client`) | violation `OwnerStable` (C2) |
| `mutant-end-by-slot` | `end_by_slot` | develop's START that ends the old owner's connection (marks it `CONN_CLOSING`), finding it by the transaction slot it held, and answers without the second check | violation `NoForeignEnd` (C3) |
| `mutant-no-recheck` | `no_recheck` | no owner check before the reply (`cdc_request`'s `owner_lost` of FIND_LSA / GET_LOGINFO_METADATA / GET_LOGINFO from the admission only) | violation `NoOkAfterTakeover` (C4) |
| `mutant-end-by-id` | `end_by_id` | develop's START that ends the old owner's connection by its identity (client id) and answers without the second check: its own reply can follow a third session's START | violation `NoOkAfterTakeover` (C4) |

The patches are `unit_tests/tla_paths/CBRD-27430-cdc/mutants/<Mutant>.patch` in the engine worktree; the end_* patches
add a step site `cdc.claimed` between the claim and the end of the old owner (`StartEndPrev`).

## Witnesses

| cfg | Outcome |
|---|---|
| `witness-taken-over` | another session's START takes CDC from an open owner |
| `witness-self-ended` | the session that lost CDC ends itself at its next request |
| `witness-slot-reused` | a session that sends no CDC request opens on a slot a CDC session gave back |
| `witness-nondba-refused` | a non-DBA session's START is refused |
| `witness-end-by-id-ends-owner` | under `end_by_id` (develop's shape) a takeover ends the session that owns CDC at that moment: the old owner started again between the claim and the shutdown |

Round 2 evidence for Q5 (run `.git_ignored_dir/scratch/tla/CBRD-27430-cdc-20261214-124726-1748734`, the model before
the decision, with a `Design` constant): design "end" passed C1–C3 and reached the owner-ending witness; its slot
handle failed C3 (a session `n` opened on the old owner's slot was ended).

## Dead expressions

| Lines | Why |
|---|---|
| CdcSession.tla:98, CdcSession.tla:99, CdcSession.tla:100 | the body of the operator `Close`: TLC counts its coverage at the uses (`ClientGone`, `Refuse`, `OpReply`, `StartEndPrev`), which fire |
| CdcSession.tla:135 | the body of the operator `Reply`: counted at its uses (`StartClaim`, `OpReply`, `EndReq`, `StartEndPrev`) |
| CdcSession.tla:117, CdcSession.tla:118 | `ClientGone`'s branch of `mutant-release-on-close` only |
| CdcSession.tla:154, CdcSession.tla:155, CdcSession.tla:156, CdcSession.tla:157 | `StartClaim`'s branch of the mutants `end_by_id` and `end_by_slot` only |
| CdcSession.tla:172, CdcSession.tla:173, CdcSession.tla:174, CdcSession.tla:177, CdcSession.tla:178, CdcSession.tla:179, CdcSession.tla:180, CdcSession.tla:181, CdcSession.tla:182, CdcSession.tla:184 | `StartEndPrev`, which only the mutants `end_by_id` and `end_by_slot` enable (`uncovered-ok` in the pass cfgs) |

## Bounds

`CdcS` 2 (`scale-3`: 3), `NonDba` 1, `Other` 1, `Slots` 3 (fewer than the sessions, so slots are reused),
`MaxReq` 2 (`scale-3`: 3).

## Trace

Instrumented build: scratch worktree `~/dev/cubrid-worktree/cas-fold-v2-719-trace` at `35d6ee2f21` plus 74 added
lines in five files (`TLATRACE seq=<n> p=c<client id> a=<event> ...` to `$CUBRID_TLA_TRACE.<pid>`, every event written
inside the step it names: Claim and the owner checks inside `owner->lock`; the script is
`tools/fold-v2/harness/r719/instrument.py`), optdebug install `~/optdebug/CUBRID-cas-fold-v2-719-trace`.
Events: `Open` (after the login and the seat give-back, with the transaction slot and the DBA group), `Send`
(`cdc_request`), `Claim` (`log_extract_owner_claim`, with the replaced owner; `refused` for a non-DBA START), `Admit`
(the owner check at the head of FIND_LSA / GET_LOGINFO_METADATA / GET_LOGINFO), `Reply` (the owner check before their
reply), `StartReply` (the owner check before a START's reply: not a model step, the model's START replies in
`StartClaim`), `EndReq` (END_SESSION's owner check), `Gone` (the session's end, before `boot_unregister_client`; a
session the server ended itself is already closed in the model, so its `Gone` stutters).

| Run | What ran | Events |
|---|---|---|
| `traces/run1.log` | `.git_ignored_dir/scratch/ws719/baseline.sh` on the instrumented install (the develop smoke: logins of DBA, non-DBA and a password account, extraction, takeover of an idle consumer, kill -9 and reconnect), output 0 lines from `golden-fold.log` | 690 |
| `traces/run2.log` | the second server process of `baseline.sh` (`supplemental_log=0`: the START fails) | 3 |
| `traces/run3.log` | `.git_ignored_dir/scratch/ws719/inflight.sh`: a consumer waits in an extraction while another client STARTs; the waiting request's reply finds it lost CDC (`Reply own=0`), its client reads -10 then -3 | 45 |

| cfg | Run | Result |
|---|---|---|
| `witness-trace-run1` | run1 | accepted: depth 691 = 690 events |
| `witness-trace-run2` | run2 | accepted: depth 4 = 3 events |
| `witness-trace-run3` | run3 | accepted: depth 46 = 45 events |
| `reject-drop-claim` | run1 without the takeover's `Claim prev=c237` | refused at event 356 |
| `reject-admit-owner` | run1 with the old owner's `Admit own=0` flipped to `own=1` | refused at event 371 |
| `reject-wrong-prev` | run1 with the takeover's `prev=c237` changed to `prev=c-1` | refused at event 356 |

The trace cfgs: the 13 sessions of the runs by client id (11 DBA, 2 non-DBA), `Other` empty (a session that sends no
CDC request logs nothing), `Slots` the two seen, `MaxReq` 400.

## Result

2026-12-14, `tools/tla/tla-check docs/tla/CBRD-27430-cdc`: `RESULT: OK`, run
`.git_ignored_dir/scratch/tla/CBRD-27430-cdc-20261214-140256-2482663` (19 PASS).

| cfg | Distinct / generated states | Depth |
|---|---|---|
| `CdcSession` | 252,552 / 1,295,957 | 21 |
| `scale-3` | 10,571,394 / 62,741,941 | 27 (634 s) |
| the 5 mutants | 472–27,125 / 912–97,284 | 5–10 |
| the 5 witnesses | 75–28,360 / 84–102,540 | 4–10 |
| `CdcSessionTrace.witness-trace-run1` / `run2` / `run3` | 691 / 4 / 46 | 691 / 4 / 46 |
| the 3 rejects | 356–371 | 356–371 |

Apalache `apalache-indinv` (IndInv inductive under `CInit`: `CdcS` 2, `NonDba` 1, `Other` 1, `Slots` 3, `MaxReq` 2):
pass. TLAPS 요청 없음. Spec sha256 (`summary.txt` of the run): `CdcSession.tla` 05c858b4…, `CdcSessionTrace.tla`
291b9dbc…, `CdcSessionTraceData.tla` ee270985…. Engine: `wip/719` on fork `cas-fold-v2` `803ae95ef8`; the traces
ran on the instrumented build of `35d6ee2f21` (`~/optdebug/CUBRID-cas-fold-v2-719-trace`), whose CDC code is the
landed commit's but for the step site `cdc.served`/`cdc.refused` and the place `owner_lost` is computed (after the
switch instead of in each case: the same expressions). Landed on fork `cas-fold-v2` as `36ad4626bc` (`3e59047fac` rebased onto
#718's `704f54c670`, which touches `src/cm_common` and the fold unit tests only). On `36ad4626bc`: unit build rc 0,
fold+tla `-j 8` 2096/2096 (optdebug unit build), `tools/tla/mutant-paths` RESULT: OK (5/5, no stale patch of another
spec), the develop-parity smoke (`tools/fold-v2/harness/r719/baseline.sh`, 54 lines) 0 lines from `golden-fold.log`
on optdebug (libcubrid `be85edb5f03a`), its `use_system_malloc=yes` copy under `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`,
and release (`91075f7ed2c6`).

## Path tests (cubrid-unit-test)

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_cdc_session_paths.cpp`, one item per witness, mutant, trace-witness and reject cfg (16 path
files in `unit_tests/tla_paths/CBRD-27430-cdc/`, each with its `_mc` twin: 30 items; `witness-end-by-id-ends-owner`
has no item: it is a behavior of the mutant `end_by_id`, develop's START, which the code does not have), mutant patches
in `mutants/` (one per `Mutant` value, 5). The server boots in-process with `supplemental_log` on; each session is an
actor thread with a socketless connection entry, a client context and a login (`db_restart_ex`, as DBA or as a user
outside the DBA group); StartClaim, OpAdmit and EndReq call `cdc_request ()` (START_SESSION, GET_LOGINFO,
END_SESSION), parked at the step site `cdc.served` (`cdc.refused` when the request was refused) between the work and
the owner's second check, and a request whose session lost CDC ends the session, as FN_CLOSE_CONN does. After every
step the driver compares the owner, each session's connection and its transaction slot (one to one between the
model's slots and the code's indexes); a reject's flipped event (`ev_prev` of a claim, `ev_own` of an admission) is
compared with the code's outcome. 30/30 (32/32 with the database fixture's setup and cleanup) pass on the optdebug
unit build of `3e59047fac`; `tools/tla/mutant-paths` RESULT: OK (5/5 KILLED, each build log shows the patched file
compiled).

The first mutant run had `end_by_id` SURVIVED: the driver kept a connection the mutant had marked `CONN_CLOSING`
"open" while that session's own thread was inside a START; the model counts it closed. The driver now reports a
connection marked closed as closed at once and ends the session after the request it is serving.
