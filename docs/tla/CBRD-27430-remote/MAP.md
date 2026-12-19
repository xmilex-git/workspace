# CBRD-27430 remote — a socket handed over by cub_master adopted as a fold session

Map ticket [원격 지정(db@host) 얇은 명령어 도구](https://github.com/xmilex-git/workspace/issues/682), part of
[CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618). A thin command tool that names
`db@otherhost` connects to that host's `cub_master`; `cub_master` passes the socket to the `cub_server`, and the
server adopts it as a fold session (ADR 0083 decision 7). The same path carries the log receiver's connection to
its peer server (decision 35) and `applyinfo -r` (decision 37) of
[U3](https://github.com/xmilex-git/workspace/issues/669).

This directory is the design's ledger (grill-with-tla) and, since the implementation (fork `cas-fold-v2`
worktree branch `cas-fold-v2-r682`, `1265c60c84` on `f40f72bd8e`), the model of that code: `MasterAdopt`'s steps are the code's
(refinement map below) and recorded runs of the build are checked against it (Trace validation).

Modules: `MasterAdopt` (the descriptor's references and owners from the tool's connect to the session's end,
against the server's stop, a `cub_master` crash and a broken master connection), `RemoteChannel` (what the first
frame of a remote channel may do: a session, a cancel, nothing else), `RemoteAdmit` (the decision table: which
connection becomes a session and which utility request it may run).

Code read at fork `cas-fold-v2` worktree head `f40f72bd8e` (read-only; the connection sources are those of
`2702fd0e00`).

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `SingleFdOwner`, `NoBadFdOp` | safety | A descriptor the server received from cub_master has one owner at a time (its channel until the session is registered, the session after), is closed once, and is never closed or shut down after its close or the reuse of its number. | ticket #682 "fd 소유권 이전 순서"; `docs/tla/CBRD-27430-B5` C2 (the same promise of `DIRECT_CONNECT`) |
| C2 | `NoUnownedFd`, `MasterNoCopy`, `NoStrandedInFlight`, `NoFdLeakAtFree` | safety | No reference to the tool's connection is left without someone who will serve or close it: cub_master keeps no descriptor of a connection it passed on or answered, a descriptor in flight does not outlive the server's end of the master connection, and every descriptor the server holds has an owner. So a tool that is not served reads a refusal or EOF. | ticket #682 "서버 종료·마스터 재시작·도구 종료와의 경합"; ADR 0083 decision 13 (the tool ends with an error, not a hang) |
| C3 | `NoSeatLeak`, `NoOrphanAtFree` | safety | The connection seat taken for a handed-over connection (by its client type, the rule of today's admin utilities) is given back on every path: a refusal, a session thread that cannot be made, the session's end, the server's stop. | [I5](https://github.com/xmilex-git/workspace/issues/671) decision 1 ("얇은 명령어 도구는 지금의 관리 유틸리티 자리 규칙을 그대로 쓴다"); `master_connector.cpp` `request_new_client` (develop takes the seat when the descriptor arrives) |
| C4 | `NoManagerUaf`, `NoLateArrival`, `NoOrphanAtFree` | safety | The server's stop never frees the adoption manager while a channel, an adoption or a session's end can still touch it, no channel or session appears behind its walk of their tables, and it leaves no session behind. | `adoption.cpp` `stop`; B5 C2 |
| C5 | `NoSessionEnd` | safety | The end of a session adopted from cub_master is reported to no broker: it holds no broker slot. | ADR 0083 decision 7 ("브로커를 거치지 않는다"); `adoption.cpp` `registry_session_finished` (`direct`) |
| R1 | `CancelNeedsNoSeat`, `IdleNotInterrupted` | safety | A tool's Ctrl-C reaches its session through cub_master whatever the connection seats are: the cancel connection takes no seat, and it interrupts only a request that runs. | ADR 0083 decision 8 ("Ctrl-C는 thin csql의 취소 경로로 서버 작업을 멈추며"); the admin utility seat is one beyond `max_clients` (`connection_globals.c` `css_Conn_rules`) and the tool's own session holds it; B5 C1, C3 |
| R2 | `NoBrokerOp` | safety | A remote channel takes a `DIRECT_CONNECT` or a `CANCEL` and no other op: the ops of a broker's channel (`HELLO`, `HANDOFF`, `RESYNC`, `YIELD_TRY`, `IDLE_WATCH`, `RESET`, `SESSION_CONFIG`, `STATUS`) are for the local socket, which the file mode keeps to the server's OS user. | `adoption.cpp` `start` ("restrict the adoption socket to owner-only"); ADR 0083 decision 47 |
| R3 | `NoSeatBeforeFrame` | safety | A handed-over connection holds a seat only after its `DIRECT_CONNECT` frame; one that sends nothing within `tcp_connection_timeout` is closed. | ADR 0083 decision 46 |
| R4 | `CancelNeedsSessionId` | safety | From another host a cancel interrupts a session only when it carries that session's id; one that names the session by its token alone (a thread id, which the transaction table shows) is not taken, whatever the session's protocol requires. | review of `174981f260`: `adoption.cpp` `binding_is_named_by` accepts a cancel without a session id for a session whose driver is older than `PROTOCOL_V13`, which on the local socket only a broker sends after it checked the peer |
| A1 | `NoPasswordOnlyNear`, `NearToolGoesIn` | safety | The admission is develop's (`boot_check_client_admission`). Without the declared user's password a connection becomes a session only when it is a log receiver from this host or an HA node, or an admin tool that asks for DBA on the word of its OS user (the connect header's mark, decision 16) and comes from this host or an HA node; and such a tool does go in. | user 2026-12-08 (round 1 Q1: "develop 규칙 그대로"), which replaces the ticket's locked decision 3 for this path; develop run `tools/fold-v2/harness/r682/probe_admission.sh` cases `pw-lan-lockdb`, `pw-lan-statdump` (in), `pw-far-lockdb`, `pw-far-statdump`, `pw-lan-csql-sysadm-nopw` (refused) |
| A2 | `CopierByAddress` | safety | A log receiver (`LOG_COPIER`) becomes a session from this host's or an HA node's address without a password, and from any other address is refused with `ER_INACCESSIBLE_IP`, password or not. | ADR 0083 decision 35; `boot_sr.c` `boot_check_client_admission` ("a log replicator is let in only from this host or an HA node; a password does not stand in for that") |
| A3 | `ProvenGoesIn` | safety | A csql or a thin command tool with the right password becomes a session from any address (from elsewhere than this host and the HA nodes, a client type that writes on a standby: only for the DBA group). | `boot_check_client_admission` ("an admin client with the proof goes in from anywhere"); develop run cases `pw-far-csql`, `pw-far-csql-sysadm`, `nopw-far-lockdb` |
| A4 | `StandbyWriteDbaOnly` | safety | From elsewhere than this host and the HA nodes, a client type that writes on a standby becomes a session only for a user of the DBA group (`ER_AU_DBA_ONLY` otherwise). | `boot_check_client_admission` (`writes_on_standby`, `proven_dba_group`; the address branch has no group check); ADR 0062 records the group mark as true because an admin type reached a session only through the local socket, which this path ends |
| A5 | `DbaOnlyRequest` | safety | A utility request that develop gives to the DBA group alone runs only for a session whose user is in the DBA group: every one but loaddb and unloaddb, whose tools log in as DBA on develop. | ticket #682 "참고 사실"; develop `util_common.c` `util_restart_as_dba` and the login of every tool in `util_cs.c`, `compactdb.c`, `checksumdb.c` (#712); `network_sr.c` `CHECK_AUTHORIZATION` on top |
| A6 | `SameErrors` | safety | A refused connection gets develop's error: `ER_AU_INVALID_PASSWORD` for a missing or wrong password, `ER_INACCESSIBLE_IP` for a log receiver from elsewhere, `ER_AU_DBA_ONLY` for a standby writer outside the DBA group. | ticket #682 resolution condition 2; develop run cases `pw-far-csql-nopw`, `nopw-far-csql-badpw` ("Invalid username or password.") |
| A7 | `NoToolFilesRemote` | safety | For a session that came through cub_master, whatever its address, the server opens no file by a path its tool names: only the local socket vouches for the OS user who names a path. | review of the change on `f40f72bd8e` (2026-12-08); `load_db.c` `loaddb_server_request`, `unloaddb.c` `unloaddb_server_request` (`util_server_set_tool`); ADR 0083 decision 48 |
| A8 | `FilesRunRemote` | safety | A loaddb or unloaddb request of such a session runs, for any user as on develop, and the files it names are opened by the tool on its own host. | [#693](https://github.com/xmilex-git/workspace/issues/693) (user 2026-12-08: the goal is develop's behavior), round 1 R1 (orchestrator 2026-12-08); develop run `far-loaddb`, `far-unloaddb` of `tools/fold-v2/harness/r682/probe_admission.sh`; how the files travel: `docs/tla/CBRD-27430-files` |
| G1 | — (gate, not a model property) | equivalence | A utility moved in U0 prints the same stdout, stderr and exit code with `db@otherhost` as the build before the move. | ticket #682 resolution condition 1; ADR 0083 decision 8 |

## Refinement map — MasterAdopt

The first-column steps at their code sites; rows read at `f40f72bd8e` before the implementation name the same
functions in `1265c60c84` (`adoption.cpp` `adopt_remote`, `channel_start`, `channel_thread_run`,
`handle_direct_connect`; `master_connector.cpp` `request_new_client`; `master.c` `css_process_new_connection`).

| Model step / variable | Code site (`f40f72bd8e`) | One step because |
|---|---|---|
| `ToolConnect`, `mRef` | `master.c` `css_process_new_connection` (`css_make_conn (fd)`), a new request kind beside `DATA_REQUEST` | cub_master is one thread; accept to dispatch is its own code |
| `MasterReject` | `master.c` `css_send_to_existing_server`: `css_reject_client_request` (`SERVER_NOT_FOUND`, `SERVER_HANG`, `SERVER_STARTED`, HA deactivation, a failed `css_transfer_fd`), then `css_free_conn` | the same thread |
| `MasterTransfer`, `qRef` | `tcp.c` `css_transfer_fd`: `send` of the packed request (request code and client type), `sendmsg` with `SCM_RIGHTS` | the descriptor is in the server's socket once `sendmsg` returns; a failure between the two sends is `MasterReject` plus `LinkDown` (fault table) |
| `MasterFree` | `css_send_to_existing_server`: `css_free_conn (conn)` after the transfer | the same thread, after the transfer |
| `MasterCrash`, `MasterRestart` | the process; the kernel closes its descriptors, the queued message stays in the server's socket | kernel |
| `LinkDown` | `master_connector.cpp` `dispose_master_connection` (EOF, reset, `css_open_new_socket_from_master` returning `INVALID_SOCKET` -> `result::Reset`); the kernel closes descriptors still queued in a closed UNIX socket | the connector thread, between two events |
| `LinkUp` | `master_connector.cpp` `try_to_reestablish_with_master` | the connector thread |
| `RecvInsert`, `chFd`, `chSt` | `master_connector.cpp` `request_new_client` (`SERVER_START_FOLD_CLIENT`) -> `tcp.c` `css_open_new_socket_from_master` (`recvmsg`), then `adoption.cpp` `adopt_remote` -> `channel_start`: the channel enters `m->channels` and its thread starts, both under `m->channels_mutex` (the accept thread and the connector both reap dead channels and read `ch->thread`) | the connector thread alone knows the descriptor until the channel is in the table |
| `RecvRefuse` | the same call: `css_check_accessibility` (`access_ip_control`), the bound of `accept_thread_run` (`NUM_NORMAL_TRANS + 16` channels), no memory: close | the connector thread owns the descriptor alone |
| `InsertOn` (the guard of both) | the call is made from the thread that runs `connector.execute ()` and later `adoption::stop ()` (`server_support.c` `css_init`) | thread identity: `mutant-late-insert` moves it to another thread |
| `ChanEnd` | `adoption.cpp` `channel_thread_run`: the read of the first frame fails or times out, an op the channel does not take, `handle_direct_connect` returning false, `handle_cancel` done; `channel_done:` closes `ch->fd` under `ch->send_mutex` | `ch->send_mutex` |
| `Prep`, `seat` | `adoption.cpp` `handle_direct_connect`: the checks, `css_increment_num_conn`, `std::thread (session_thread_run, start)` and the wait for its `tid` | the channel thread alone; the seat is an atomic counter of `css_Conn_rules` |
| `AbortPrep` | `handle_direct_connect`: `refused` under the mutexes -> `session_start_release (start, NULL)`, `css_decrement_num_conn`, `HANDOFF_REJECT`, return false. Only a stop undoes the start (the model's guard `Stopping`, 2026-12-11): the code's condition is `m.stopping.load () || ch.fd < 0` (`adoption.cpp:1612` at fork `7818d41443`), and `ch.fd < 0` cannot hold there. Every writer of a channel's `fd` in `adoption.cpp` (grep of `ch.fd`, `ch->fd`, `second->fd` at that commit; `channel` is a struct of this file alone): `handle_direct_connect` itself after this test (`:1583`), `channel_thread_run`'s `channel_done:` (`:2107`), both on the channel's own thread, and `accept_thread_run` (`:2193`, `:2198`) and `adopt_remote` (`:2234`) before the channel's thread exists or when it was never started. `stop ()` only calls `shutdown ()` on it (`:2365`-`:2367`); no error path of another thread closes it | as B5 `DirectAbortPrep` |
| `Commit`, `inReg`, `sessFd` | `handle_direct_connect`: under `ch.send_mutex` -> `m.registry_mutex`, `m.stopping` read again (so the entry is made before `stop()`'s walk of the registry or not at all: the model's guard is that phase, not the flag), `ch.fd = -1`, `m.registry.emplace` (`entry.direct = true`), then `session_start_release` | both mutexes; `stop()` walks the channels under `send_mutex` and the registry under `registry_mutex` |
| `ChanExit` | `channel_thread_run` `channel_done:` with `ch->fd == -1` | as B5 `ChannelExitAfterTransfer` |
| `SessUnregister` | `driver_session.cpp` `run` teardown: `css_free_conn` (seat), `adoption.cpp` `registry_session_finished` up to the erase (`active_finishers` goes up, the entry leaves the registry under `registry_mutex`) | `registry_mutex` for the erase |
| `SessSignOff` | `registry_session_finished`: no `SESSION_END` for `direct`, `active_finishers` goes back down | one atomic decrement; `stop()` waits for it before it frees the manager |
| `SessClose` | `driver_session.cpp` `run`: `close (params.client_fd)` after the sign-off; it may run after `stop()` freed the manager and reads nothing of it | the session thread owns the descriptor alone |
| `LoopExit`, `loop` | `master_connector.cpp` `execute` (`while (!m_stop)`); `m_stop` is set by `SERVER_START_SHUTDOWN` or by an HA server that lost cub_master | the loop ends between two events |
| `StopBegin` .. `StopJoinFree` | `server_support.c` `css_init`: `connector.run ()` returns, then `cubconn::adoption::stop ()` on the same thread; `adoption.cpp` `stop` (stopping, shutdown of the channels, shutdown of the registry, the two waits, the join of the channel threads, `delete m`) | as B5 |
| `ProcClose` | `css_init` after `stop ()`: the master connection is disposed, or the process exits | kernel |

Not in the model, by a code fact:
- what the session does with the connection after `Commit` (the login, requests): the session thread alone uses
  the descriptor; every way it ends is `SessUnregister` then `SessClose`.
- `stop()` giving up after `shutdown_wait_time_in_secs` with sessions still registered: it leaks the manager
  instead of freeing it (`adoption.cpp` `stop`, "leaking manager"), so nothing is freed under a session.

## Refinement map — RemoteChannel

| Model | Code site (`f40f72bd8e`) |
|---|---|
| `Frame` | `adoption.cpp` `channel_thread_run`: `recv_with_fd` of the header and the body (design: with a receive time limit on a remote channel) |
| `Connect`, `free`, `chSeat` | `handle_direct_connect`: `css_increment_num_conn` (`CLIENTS_EXCEEDED` reject otherwise) |
| `TokenCancel` | `adoption.cpp` `channel_thread_run`: a remote channel leaves a `CANCEL` whose `has_session_id` is 0 unread by `handle_cancel` |
| `Cancel`, `interrupted`, `hit` | `adoption.cpp` `handle_cancel`: under `binding->mutex`, `executing || upload_open` sets the transaction interrupt; `CANCEL_REPLY` |
| `Broker` | the `switch` of `channel_thread_run` (design: a remote channel leaves it for every op but the two) |
| `Timeout` | the read of the first frame fails with the time limit: `channel_done:` |
| `RequestEnd` | `adoption.cpp` `registry_request_end` |

## Refinement map — RemoteAdmit

| Model | Code site (`f40f72bd8e`) |
|---|---|
| `ctype` | the client type in cub_master's packed request (`CSS_PACK_SERVER_REQUEST`) and the connect frame; `boot.h` `BOOT_ADMIN_CLIENT_TYPE`, `BOOT_LOG_REPLICATOR_TYPE`, `BOOT_CSQL_CLIENT_TYPE`, `BOOT_THIN_UTILITY_CLIENT_TYPE` |
| `addr` | `server_support.c` `css_peer_is_this_host`, `css_is_ha_node_address`, on the adopted descriptor (the session's conn entry has no socket) |
| `pw`, `Decide` | `driver_session.cpp` `run`: `db_restart_ex` with the connect frame's user and password; `boot_sr.c` `boot_check_client_admission` |
| `trust` | `driver_session.cpp` `run`: `UTIL_CONNECT_TRUST_OS_USER` in the connect header (`AU_DISABLE_PASSWORDS`), today only for `params.direct` |
| `wos`, `dba` | `boot_check_client_admission` (`writes_on_standby`, `proven_dba_group`); the fold boundary's proof record (ADR 0062) |
| `Request`, `reqDba` | `cas_csql.cpp` `CAS_CSQL_SUB_UTILITY` -> `util_cs.c` `util_server_request`. develop's tools log in as DBA (`util_restart_as_dba`, `db_login ("DBA", ...)`), all but loaddb and unloaddb, so `reqDba` is `~reqFiles` and the boundary refuses every other utility outside the DBA group (`au_is_dba_group_member`, `ER_AU_DBA_ONLY`). Engine `adfa6bdae9` (`5cc5a4f37a` before its rebase) had dropped that check for the request table's `CHECK_AUTHORIZATION` alone (the path `witness-tool-from-other` then ran tranlist for a user outside the group); #712 found that it let a user outside the group run tde, cleanfiledb, plandump, acldb and tranlist from another host, and restored it. The stub of each `CHECK_AUTHORIZATION` request still asks `net_server_request_is_refused` after `enter_server` (`network_interface_cl.c` `RETURN_IF_AUTHORIZATION_REFUSED`), as `net_server_request` does; it takes the user DBA alone (`logtb_am_i_dba_client`), a stricter check the model does not split from `dba`, and no path reaches it past the boundary's. The driver sends tranlist as the DBA-only request: the request table gives `LOG_GETPACK_TRANTB` to any user, so the boundary's check alone refuses it, which `mutant-no-request-auth` (`mutants/no_request_auth.patch`, the boundary's check off) shows |
| `reqFiles`, `opens` | `cas_csql.cpp` `CAS_CSQL_SUB_UTILITY`: `UTIL_OPTION_LOADDB`, `UTIL_OPTION_UNLOADDB`, which skip the DBA check, as develop gives them to any user. At `26f2e65d2c` they are refused when the session's conn entry has `fold_remote` (set in `driver_session.cpp` from `params.remote`) and the tool ends before the connect (`csql_wire.c` `csql_wire_connect`): that is `mutant-files-refused`. The design of #693 runs them with `util_cs.c` `util_server_open` and its siblings sending a file operation to the tool instead of opening the path (`docs/tla/CBRD-27430-files`) |

## Fault model

| Fault | Modeled | How / why not |
|---|---|---|
| error return (refusals, a thread that cannot be made) | yes | `RecvRefuse`, `ChanEnd`, `AbortPrep`, `MasterReject` |
| `cub_master` crash and restart at any point | yes | `MasterCrash`, `MasterRestart`, `LinkDown`, `LinkUp` |
| a transfer that fails between its two sends | yes | `MasterReject` (cub_master answers the tool and closes) and `LinkDown` (the server reads a message without a descriptor and resets the connection) |
| server stop at any point | yes | `LoopExit`, `StopBegin` .. `ProcClose` |
| server crash / `kill -9` | no | the kernel closes every descriptor of the process, the tool reads EOF or a reset |
| the tool exits or is killed at any point | yes | the channel reads EOF: `ChanEnd`; after `Commit` the session reads EOF: `SessUnregister` |
| a peer that connects and sends nothing | yes | `ChanEnd` (the first frame's time limit), `RemoteChannel` `Timeout`; it holds a channel slot, bounded by `NUM_NORMAL_TRANS + 16`, and no seat |
| OS descriptor number reuse | yes | `fdGen` |
| OOM | yes | `RecvRefuse`, `ChanEnd`, `AbortPrep` |
| interrupt, lock timeout, deadlock, latch, DML, vacuum, checkpoint, HA log apply, nested statement | not applicable | the model ends where the session starts its login; the session's requests are U0's, unchanged |
| spurious wakeup | not applicable | the only wait is `session_start`'s condition, re-checked by its predicate (`session_thread_run`) |

No liveness claim, so no fairness assumption.

## Mutants

| Mutant cfg | Removes | Rejected by |
|---|---|---|
| `MasterAdopt.mutant-late-insert` | the channel being entered by the thread that stops the manager | C4 `NoLateArrival` |
| `MasterAdopt.mutant-no-stop-recheck` | `m.stopping` read again under the mutexes at the handover | C4 `NoLateArrival` |
| `MasterAdopt.mutant-no-join` | the join of the channel threads before `delete m` | C4 `NoManagerUaf` |
| `MasterAdopt.mutant-double-close` | the channel forgetting the descriptor at `Commit` | C1 `SingleFdOwner` |
| `MasterAdopt.mutant-no-close-on-refuse` | the close on the refusal path | C2 `NoUnownedFd` |
| `MasterAdopt.mutant-master-keeps-copy` | cub_master's `css_free_conn` after the transfer | C2 `MasterNoCopy` |
| `MasterAdopt.mutant-leak-seat` | the seat's return when the session start is undone | C3 `NoSeatLeak` |
| `MasterAdopt.mutant-session-end` | `direct` on the registry entry | C5 `NoSessionEnd` |
| `RemoteChannel.mutant-cancel-takes-seat` | the cancel connection needing no seat (with the tool's session on the only seat the cancel is refused) | R1 `CancelNeedsNoSeat` |
| `RemoteChannel.mutant-broker-ops` | the two-op limit of a remote channel | R2 `NoBrokerOp` |
| `RemoteChannel.mutant-seat-before-frame` | the seat being taken after the first frame | R3 `NoSeatBeforeFrame` |
| `RemoteChannel.mutant-cancel-by-token` | the session id a remote cancel must carry | R4 `CancelNeedsSessionId` |
| `RemoteAdmit.mutant-policy-password` | (the option the user refused in Q1) the tool's word for DBA from this host or an HA node: every login checks the password | A1 `NearToolGoesIn` |
| `RemoteAdmit.mutant-policy-addr-and-pw` | (option of Q1) the address and the password both | A3 `ProvenGoesIn` |
| `RemoteAdmit.mutant-trust-remote` | the address condition of the OS-user mark | A1 `NoPasswordOnlyNear` |
| `RemoteAdmit.mutant-copier-by-password` | "a password does not stand in for the address" of a log receiver | A2 `CopierByAddress` |
| `RemoteAdmit.mutant-no-dba-group` | the real DBA-group mark in the proof record | A4 `StandbyWriteDbaOnly` |
| `RemoteAdmit.mutant-no-request-auth` | the DBA check of a utility request | A5 `DbaOnlyRequest` |
| `RemoteAdmit.mutant-files-remote` | the tool's opening of the files of a loaddb or unloaddb request: the server opens them by the tool's paths | A7 `NoToolFilesRemote` |
| `RemoteAdmit.mutant-files-refused` | (the boundary of #682, the code at `26f2e65d2c`) the run of such a request: it ends as not supported | A8 `FilesRunRemote` |

Removed 2026-12-11 ([#705](https://github.com/xmilex-git/workspace/issues/705)): `MasterAdopt.mutant-close-before-unreg`
(the session closing its descriptor before it leaves the registry, against C1 `NoBadFdOp`). Written into the code
(`close (params.client_fd)` moved in front of `registry_session_finished` in `driver_session.cpp`), its path test
passed: the defect is masked. `registry_begin_session_cleanup` (`adoption.cpp:519`, called at
`driver_session.cpp:583` and `:1018`, before either order of the two calls) sets `binding->client_fd = -1` under the
binding's mutex after the pins have drained (`:539`), so `stop ()`'s walk of the registry finds no descriptor to shut
down in an entry whose session is ending, whatever the order of the erase and the close. `NoBadFdOp` stays an
invariant of the main and scale cfgs; the recorded run with the two events swapped is still refused
(`MasterAdoptTrace.reject-close-before-unreg`).

## Witnesses

`MasterAdopt.witness-stop-with-session` (the stop finds a running session), `-close-after-free` (a session that signed off closes its descriptor after the manager was freed), `-stop-with-channel` (the stop
finds a session start in progress), `-end-after-reuse` (everything is closed after a descriptor number was used
twice), `-fd-reused`, `-dropped-in-flight` (a descriptor in flight is dropped with the master connection: the
tool reads EOF), `-session-outlives-master` (a session runs on after cub_master died), `-served-after-reconnect`
(a connection is served after the server registered again).
`RemoteChannel.witness-cancel-hit-full-seats` (a cancel through cub_master stops the running request while no
seat is free), `-second-session`, `-exceeded` (a second session is refused for seats).
`RemoteAdmit.witness-copier-in` (a log receiver without a password), `-near-without-password` (an admin tool
from this host or an HA node without a password), `-tool-from-other` (a tool's request runs from a host that is
neither this one nor an HA node), `-request-refused`, `-files-by-tool` (a loaddb or unloaddb request runs with
the tool opening its files).

## Dead expressions

| Lines | Why |
|---|---|
| MasterAdopt.tla:281 | the branch of `MasterAdopt.mutant-no-close-on-refuse` only |
| MasterAdopt.tla:343, MasterAdopt.tla:344 | `ChanExit` closing a descriptor the channel kept: `MasterAdopt.mutant-double-close` only |
| RemoteChannel.tla:62, RemoteChannel.tla:63 | `EarlySeat`: `RemoteChannel.mutant-seat-before-frame` only |
| RemoteChannel.tla:74 | `Connect` with the seat already held: `RemoteChannel.mutant-seat-before-frame` only |
| RemoteChannel.tla:75 | a free seat for the second session: none at `Seats = 1`; `RemoteChannel.scale-2` fires it |
| RemoteChannel.tla:76 | no free seat: `RemoteChannel.cfg` (`Seats = 1`) fires it, `scale-2` has one |
| RemoteChannel.tla:83 | the branch of `RemoteChannel.mutant-cancel-takes-seat` only |
| RemoteChannel.tla:91 | the branch of `RemoteChannel.mutant-cancel-by-token` only |

## Bounds

`MasterAdopt.cfg`: 2 connections, 2 descriptor numbers; scale: 3 and 3. `IndInv` by Apalache at 2 and 2.
`RemoteChannel`: 1 seat (the running session holds it); scale: 2; `IndInv` by Apalache for 1 to 3 seats.
`RemoteAdmit`: every input combination (3 client types, 3 address classes, 5 booleans); it has no size to scale.

## Decisions of round 1 (2026-12-08)

- Q1 (user): the admission is develop's rule as it is; `RemoteAdmit`'s `Policy = "develop"`. "Every login checks
  the password" is `mutant-policy-password`: it refuses the admin command develop runs from an HA node's address.
- Q2 (orchestrator, by the rule that a statement of develop keeps running): the thin csql's `db@otherhost` takes
  this path; a broker only when `CUBRID_CSQL_BROKER_PORT` is set. No model change: the csql client types are input
  classes of `RemoteAdmit`. develop run: `nopw-far-csql`, `pw-far-csql`, `*-far-csql-sysadm` (rc 0, the row),
  `*-far-csql-ro` ("Attempted to update the database when updates are disabled.").
- Q3 (user): the password travels as the driver protocol carries it (in the clear without SSL). Not a model
  property; weaker than develop's challenge proof (CBRD-27445), listed as a spec change of the final gate.
- Q4 (orchestrator): a connection whose first frame does not come within `tcp_connection_timeout` is closed
  (`ChanEnd`); since the revision below it holds no seat while it waits (R3). develop has no such limit:
  `master_connector.cpp` `request_new_client` takes the seat when the descriptor arrives and neither it nor
  `connection_worker.cpp` / `connection_pool.cpp` times an unregistered connection out (only the TCP keepalive of
  `opt_socket`), read at develop `7ccb5bc867`.

## Revision after the grilling (2026-12-08, orchestrator: yes)

The confirmed design had the master connector take the seat and start the session itself. It left no way for a
tool's Ctrl-C (ADR 0083 decision 8): the cancel is a second connection, and one that needs a seat is refused,
because the tool's own session holds the one admin seat (`RemoteChannel.mutant-cancel-takes-seat`). The
descriptor is now entered as a channel and the channel's thread reads the first frame, as for the local socket:
a `DIRECT_CONNECT` follows the order B5 verified, a `CANCEL` is `handle_cancel`. ADR 0083 decision 47 says so.
Claims C1–C5 and A1–A6 are unchanged; R1–R3 are added.

## Trace validation

Recorded 2026-12-08 from the optdebug build of `cas-fold-v2-r682` `1265c60c84` (on `f40f72bd8e`) with
`tools/fold-v2/harness/r682/tla/instrument.py` applied (`libcubrid.so.11.5` `0032ed18e336`; the patch is
`r682-instrumented.diff` beside it, reverted after the capture; gated builds of the same commit: optdebug
`8c5af107e351`, release `1271ecd1abde`). `capture.sh` runs the cases from a network namespace as the other host;
`convert.py` numbers connections by peer port and descriptor numbers by first appearance, and makes
`MasterAdoptTraceData.tla`. Events of cub_master and cub_server carry `CLOCK_MONOTONIC` stamps; no hidden step.
One normalization: cub_master stamps `MasterTransfer` after `sendmsg` returned, so when the server stamped its
receive first the converter moves `MasterTransfer` in front of it.

| Run | Raw log | Events | Covers |
|---|---|---|---|
| `lifecycle` | `traces/lifecycle.log` | 50 | a peer that sends nothing and a cancel that names nobody (`RecvInsert`, `ChanEnd`); `cubrid lockdb db@host` and `csql db@host` served (`Prep`, `Commit`, `ChanExit`, `SessUnregister`, `SessSignOff`, `SessClose`); a database cub_master does not have (`MasterReject`); the server stopped under a running `statdump -i` (`LoopExit`, `StopBegin` .. `StopJoinFree`, `ProcClose`) |
| `abort` | `traces/abort.log` | 14 | the server stopped between a session's start and its registry entry (`Prep`, the stop, `AbortPrep`); the window is held open by `R682_TLA_PREP_SLEEP_MS` |
| `master` | `traces/master.log` | 32 | cub_master killed under a running session (`MasterCrash`, `LinkDown`), a new cub_master (`MasterRestart`, `LinkUp`), a tool served through it, the stop |
| `refuse` | `traces/refuse.log` | 12 | `access_ip_control` turning the other host away (`RecvRefuse`) |

Every action of `MasterAdopt` but the mutant-only ones is in a run. Refused runs (`expect: pass` on
`TraceNotDone`): `reject-close-before-unreg` (`lifecycle` with a session's `SessClose` and `SessUnregister`
swapped; refused at event 18), `reject-late-commit` (`lifecycle` with its last `Commit` moved behind
`StopWaitReg`; refused at event 38).

`RemoteChannel` and `RemoteAdmit` are decision tables without interleavings; their runs are the OBS lines of
`tools/fold-v2/harness/r682/probe_admission.sh` (below and in the ticket's resolution).

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_master_adopt_paths.cpp` of the engine fork drives the code along the paths of
`MasterAdopt` (cubrid-unit-test `TLA-PATHS.md`; [#705](https://github.com/xmilex-git/workspace/issues/705)); the path
files are `unit_tests/tla_paths/CBRD-27430-remote/MasterAdopt*.path`. The server is booted in-process on a database of
the test's own and the test starts the adoption manager. The channel and session threads are the adoption manager's
own: a thread of the engine that reaches `adopt.chan.start` or `drv.sess.start` takes the name the driver has ready
for it and parks at its sites from then on.

| Step | In the path test |
|---|---|
| `RecvInsert`, `RecvRefuse` | engine: `css_open_new_socket_from_master ()` and `cubconn::adoption::adopt_remote ()` on the connector's actor, as `request_new_client ()` calls them (the refusal with `INACCESSIBLE_IP`, as `access_ip_control` gives it). The descriptor is moved to a number the test keeps for the model's `f`, so `fdOpen` is read off the process's table |
| `ChanEnd`, `Prep`, `AbortPrep`, `Commit`, `ChanExit` | engine: the channel thread, parked at `adopt.chan.start`, `adopt.direct.prepped`, `adopt.direct.committed`, `adopt.chan.closed` (`adoption.cpp`) |
| `SessUnregister`, `SessSignOff`, `SessClose` | engine: the session thread (`driver_session_run`), parked at `drv.sess.start`, `adopt.finish.erased`, `adopt.finish.done`, `drv.sess.closed`; the tool's socket is shut so its login ends |
| `StopBegin` .. `StopJoinFree` | engine: `cubconn::adoption::stop ()` on the connector's actor, parked at `adopt.stop.begun`, `.channels_shut`, `.registry_shut`, `.drained`, `.finished` |
| `MasterTransfer` | engine call, at the receive: the reference in flight is kept by the test and `css_transfer_fd ()` sends it into a socket pair that stands for the server's connection with cub_master when the path's `RecvInsert` or `RecvRefuse` takes it. The model receives what is in flight in any order (`qRef` is a set), the socket in the order sent |
| `ToolConnect`, `MasterReject`, `MasterFree`, `MasterCrash`, `MasterRestart` | marks of the test, which is cub_master: a loopback connection to a port of the test, the test's descriptors closed. cub_master's own code is covered by the fold items `test_fold_thin_csql_remote`, `test_fold_remote_admission_*`, `test_fold_connect_limit_*` |
| `LinkDown`, `LinkUp`, `ProcClose`, `LoopExit` | marks: the test closes (and makes again) its end of the socket pair and what is in flight; the connector's loop has no code here |

Compared after every step: the open descriptors (`fdOpen`), which descriptor a channel and a registered session hold
(`chFd`, `sessFd` with `inReg`, through `bridge_adoption_peek`), the registry's size, `finishers`, the seats taken
(`css_Conn_rules`), `stopPhase` (by the site the stop is parked at), where each connection's threads are (`ss`), and
`sessEnd` (a registered entry that is not `direct`).

Items: one per witness (8), mutant (6) and trace-witness (4) cfg, and the two reject cfgs
`reject-close-before-unreg` and `reject-late-commit` (2026-12-13: `tools/tla/tla2path --reject` writes the `lifecycle`
run's steps in the reject's order; each item leaves the path at the moved event, `SessClose` before the unregister and
the last `Commit` after the stop's registry wait), each with its `_mc` twin. Not items:
`mutant-master-keeps-copy` (the defect is cub_master's, a process the test stands for); `mutant-late-insert` (thread
identity: the channel is entered by the thread that later stops the manager). Its probe (2026-12-11): the driver
with the late `RecvInsert` on a second thread while the connector's thread is parked inside the stop. On the code the
descriptor is refused (`adopt_remote` reads `m->stopping`, `SHUTDOWN`) and the path is left at `RecvInsert` with no
channel; with that read removed (`m == NULL` alone) the code follows the path to its end, a channel entered after
`stop ()` shut the channels down. The second guard holds the claim where the first is a call order;
`MasterAdoptPaths` (2026-12-11) is `MasterAdopt` with a
session's `Commit` only before the stop begins: the model lets it commit until `stop ()` walks the registry, the code
refuses once `m.stopping` is set (`adoption.cpp` `handle_direct_connect`, read again under the mutexes). The checked
model keeps the wider guard; `witness-stop-with-session` is generated from `MasterAdoptPaths.witness-stop-with-session`
(its first path committed after `StopShutChannels`, which the code cannot). `mutant-paths` (2026-12-11, engine
`wip/705-conn-tla-paths`): `RESULT: OK`, 6 of 6 killed by "the code followed the mutant path to the end"; on the build
without a patch `mutant-leak-seat` leaves its path at `AbortPrep` with 0 seats held (1 in the model).

`RemoteChannel` runs in the same binary (`unit_tests/tla_paths/CBRD-27430-remote/RemoteChannel*.path`). Before the
path the test takes every seat of a csql but `Seats` (`css_increment_num_conn`), makes the tool's session on one of
them (a `DIRECT_CONNECT` that commits; its thread parks at `drv.sess.start`), gives it a transaction
(`registry_set_tran_index`) and has it begin a request in its own thread (`registry_session_begin`,
`registry_request_begin`).

| Step | In the path test |
|---|---|
| `EarlySeat` | engine: the second connection's adoption (`css_transfer_fd`, `adopt_remote`); only the mutant takes a seat there |
| `Frame(k)` | the same adoption, then the tool's frame: `DIRECT_CONNECT`, `CANCEL` with or without the session id, a broker's `HELLO`, or nothing (`tcp_connection_timeout` set to one second) |
| `Connect`, `Cancel`, `TokenCancel`, `Broker`, `Timeout` | engine: the channel thread from `adopt.chan.start` to `adopt.direct.committed` or `adopt.chan.closed` |
| `RequestEnd` | engine: `registry_request_end` in the session's thread |

Compared: the free seats (`free`), whether the second connection holds one (`chSeat`), the session's running request
(`exec`, through `bridge_adoption_session`), its transaction's interrupt (`interrupted`), and the answer the tool
reads (`outcome`: `CANCEL_REPLY`, `HANDOFF_REJECT` `CLIENTS_EXCEEDED`, `DIRECT_ACCEPT`, `HELLO_ACK`, or the close).
Items: 3 witnesses, 4 mutants, each with its `_mc` twin. `mutant-paths` over the directory (2026-12-11): `RESULT: OK`,
10 of 10 killed by "the code followed the mutant path to the end".

`RemoteAdmit` runs in the same binary (`unit_tests/tla_paths/CBRD-27430-remote/RemoteAdmit*.path`); the path's first
state holds its inputs. The fixture makes the users: DBA with a password, a member of the DBA group without one, a user
outside the group, and a table an unload finds.

| Step | In the path test |
|---|---|
| `Decide` | engine: the connection's adoption (`css_transfer_fd`, `adopt_remote`), where it comes from being the answer to the choice `adopt.peer_near` (`handle_direct_connect`); the tool's `DIRECT_CONNECT` with the path's client type (csql 2, admin 7 or 17 with `wos`, log receiver 9), user, password and the mark `UTIL_CONNECT_TRUST_OS_USER`; the session's login (`driver_session_run`, `boot_check_client_admission`). `outcome` is the answer the tool reads: the session, `HANDOFF_REJECT` `INACCESSIBLE_IP`, or the login's error code (a wrong password is `ER_AU_INVALID_PASSWORD` from `boot_check_client_admission` or `ER_AU_REJECT_LOGIN` from the client half's `au_login`: both are the model's refusal) |
| `Request` | engine: one `CAS_CSQL_SUB_UTILITY` request on that session: `unloaddb` of the schema into a directory of the test for `reqFiles`, else `tranlist` (`reqDba`: its tool logs in as DBA on develop, and the request table gives `LOG_GETPACK_TRANTB` to any user, so the boundary's DBA check alone refuses it; #712). The test answers the file operations the session asks its tool for (#693, `CAS_CSQL_CHUNK_FILE`) and counts them: `opens = tool`; the unload's files in the directory with no frame: `server` |

Compared: `outcome`, `req` (`run`, `ER_AU_DBA_ONLY` from the reply's error record, `not_supported`) and `opens`.
`witness-tool-from-other` (a tool from another host whose user is outside the DBA group asks for a request develop
gives any user) did not follow on the code: every utility but loaddb and unloaddb was refused outside the DBA group.
Probe on develop `7ccb5bc867` (a client linked to `libcubridcs`, a user outside the group): the transaction table
and the lock dump are answered, a kill gets `-140` `Operation "" can only be performed by the DBA or a DBA group
member.`; the fold now gives the same code, message and one error record (orchestrator 2026-12-11: B, the code
keeps develop's rule). Fail before / pass: `witness-tool-from-other` fails on the code without `5cc5a4f37a` and passes
with it, the model unchanged; the fold item `raw-far-util-public` reads `UTILITY ran` (lockdb), as on develop.
**Superseded (#712, 2026-12-13):** the probe above is a client of develop's request table, not of its tools: every
develop tool but loaddb and unloaddb logs in as DBA (`util_restart_as_dba`), so on develop a user outside the DBA
group runs none of them, and a session of a thin tool is that tool's client. Without the boundary's check a user
outside the group ran from another host `tde` (the server host's key file: its master keys printed, a key added and
one deleted), `cleanfiledb`, `plandump`, `acldb` and `tranlist`. The check is back; `reqDba` is `~reqFiles`, the paths
were regenerated (`witness-tool-from-other` is now an unload of a user outside the group from another host), and the
fold items `raw-far-util-public*` read `UTILITY refused: DBA only`.
Items: 5 witnesses, 8 mutants, each with its `_mc` twin. The two `mutant-policy-*` cfgs set `Policy`, not `Mutant`;
`tools/tla/mutant-paths` names their patches by the cfg. `mutant-paths` over the directory (2026-12-11, engine `fd296cbf5b`): `RESULT: OK`, 18 of 18 killed by "the code followed the mutant path to the end" (MasterAdopt 6, RemoteChannel 4, RemoteAdmit 8).

## develop run

`tools/fold-v2/harness/r682/probe_admission.sh` on a copy of the develop optdebug install `7ccb5bc867`
(`libcubrid.so.11.5` `2036fefc74a1`), 2026-12-08, log `.git_ignored_dir/scratch/ws682/probe-develop.log`. The
"other host" is a network namespace (peer `10.82.0.2`, not an address of this host); "this host" is the LAN
address. HA is off, so the HA-node half of `css_peer_is_this_host || css_is_ha_node_address` is not run.

| Case | DBA password | From | Result |
|---|---|---|---|
| `csql -u dba db@host` | none / set and given | other | rc 0 |
| `csql -u dba db@host`, no or wrong password | set | other, this | "Invalid username or password.", rc 1 |
| `csql --sysadm`, `--read-only` with the password | set | other | rc 0 / the read-only error |
| `csql --sysadm`, no password | set | this | "Invalid username or password.", rc 1 (the csql's own login checks it) |
| `cubrid lockdb`, `statdump` | none | other | rc 0 |
| `cubrid lockdb`, `statdump` | set | other | "Invalid username or password.", rc 1 |
| `cubrid lockdb`, `statdump` | set | this | rc 0 (the address) |

## Result

Design spec verified and the shared understanding confirmed (2026-12-08, orchestrator on the user's answers);
the implementation refines it (refinement map, trace validation).

- 2026-12-08, on the pushed head's tree (`cas-fold-v2-r682` `1265c60c84` on `f40f72bd8e`):
  `tools/tla/tla-check docs/tla/CBRD-27430-remote` prints `RESULT: OK`, run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-remote-20261208-094520-1859505`, 50 cfgs, 0 failed: 20 mutants rejected
  by the property their row names, 16 witnesses reached, `IndInv` inductive by Apalache for the three modules,
  4 recorded runs accepted, 2 tampered runs refused. The runs were recorded again on this tree.
- Smoke (optdebug `8c5af107e351`, release `1271ecd1abde`, the optdebug copy under `use_system_malloc=yes` with
  `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`): `tools/fold-v2/harness/r682/probe_admission.sh` against develop
  `7ccb5bc867`, 253 OBS lines each, 48 lines differ (24 a side), the same 24 in the three fold runs: 14
  `raw_client.py` cases (develop has no such request) and `cubrid loaddb db@host` / `cubrid unloaddb -C db@host`
  in both phases (develop loads and unloads with the tool's files; the fold ends with "connecting to a database
  server on another host is not supported", A7). `cubrid compactdb -C db@host` and loaddb / unloaddb of `public`
  by the local socket are equal to develop. No new core. `probe_ha.sh`: from an HA node's address the fold runs
  `cubrid lockdb` and `statdump` without the DBA password, as develop does (develop's run: the earlier baseline).
- Pushed as fork `cas-fold-v2` `8fe013239b` (2026-12-08): `1265c60c84` plus one line join by the CI formatter
  in `csql_wire.c` (`indent -l120 -lc120`; no token changed). Rebuilt (optdebug `588b1b5a66ed`, release
  `349edff3fa6e`); the optdebug probe run again: 253 OBS lines, 0 differ from the run above. The traces and the
  other runs are those of `1265c60c84`.
- The memory-check run's server had `use_system_malloc` true (read with gdb from `prm_Def` of a live server of
  the install copy, default false) and `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` in its environment.
- A7 is this ticket's boundary, not the end state: remote loaddb and unloaddb get the tool host's files in
  workspace #693 (ADR 0083 decision 48, user 2026-12-08).
- 2026-12-08, [#693](https://github.com/xmilex-git/workspace/issues/693) round 1: A7 reworded and A8 added in
  `RemoteAdmit` (new variable `opens`, mutant `files_refused`, witness `files-by-tool` in place of
  `files-refused`). This part is design ahead of the code: at `26f2e65d2c` the code is `mutant-files-refused`,
  until #693 is implemented. `tools/tla/tla-check --only 'RemoteAdmit*' docs/tla/CBRD-27430-remote`: 15 cfgs,
  0 failed, run dir 
  `.git_ignored_dir/scratch/tla/CBRD-27430-remote-20261208-160608-1308920`; `MasterAdopt` and `RemoteChannel` are not edited and
  keep the whole-directory run above.
- 2026-12-11, path tests ([#705](https://github.com/xmilex-git/workspace/issues/705)): `AbortPrep` takes only a stop
  (`/\ Stopping`, the refinement map's row has the code's evidence) and `mutant-close-before-unreg` is removed (masked,
  `## Mutants`). `tools/tla/tla-check docs/tla/CBRD-27430-remote` prints `RESULT: OK`, run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-remote-20261211-133038-135889`, 50 cfgs, 0 failed: 20 mutants rejected,
  20 witnesses reached (16 model, 4 recorded runs accepted), `IndInv` inductive by Apalache for the three modules,
  4 tampered runs refused, the main and scale cfgs pass with the dead expressions `## Dead expressions` names.
  `MasterAdopt.tla` sha256 `b4025f00d8b1…`. No witness became unreachable.
- TLAPS 요청 없음.
