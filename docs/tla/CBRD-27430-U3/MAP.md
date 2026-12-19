# CBRD-27430 U3 — HA thread groups inside the server

Map ticket [U3 — HA 데몬(copylogdb·applylogdb)과 applyinfo 를 서버 안으로](https://github.com/xmilex-git/workspace/issues/669).
The copylogdb and applylogdb processes become thread groups of the node's cub_server (ADR 0083 decisions 11, 12,
31–41). This directory is the design's ledger (grill-with-tla) and, since the implementation (fork `cas-fold-v2`
commit `26f2e65d2c`), the ledger of the code: `HaGroupImpl` is the control plane as it is implemented and refines
`HaGroup`, and recorded runs of an instrumented build of that commit are checked against `HaGroupImpl`,
`ApplySlots`, `ApplyOwner` and `CopyLogFd` (`## Trace validation`).

Modules: `HaGroup` (the control plane of the design: cub_master's process entries, the server's thread groups, the
connection between them), `HaGroupImpl` (the same as implemented: the server's notice queue, a server that stops
with its cub_master), `ApplyOwner` (which applier may apply to the database), `ApplySlots` (the server's table
of applier states and the promotion it gates), `CopyLogFd` (the receiver's copy-log descriptor), `RecvStop` (a
receiver told to stop while it waits for its peer's log, and what the applier reads in the copy log's header:
[workspace #702](https://github.com/xmilex-git/workspace/issues/702), grounded at `d5d97d3225` plus the fix).

The design was read at fork `cas-fold-v2` worktree head `f40f72bd8e`; the implementation's map is grounded at
`26f2e65d2c`.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `OneGroup` | safety | A server never runs two thread groups of one kind for one peer. | `log_applier.c` `la_check_duplicated` (two appliers on one copy-log path are refused); `util_service.c` `us_hb_copylogdb_start` (`ha_is_registered` skips a start that is already registered); ADR 0083 decision 40 |
| C2 | `TruthfulEntry` | safety | An entry cub_master shows as registered has its thread group in the server it is connected to, or the notice of that group's end is on its way. | ADR 0083 decision 12 ("status의 항목은 남고"); `master_heartbeat.c` `hb_cleanup_conn_and_start_process` ("Process failure detected": a process that ended leaves the registered state) |
| C3 | `NoOrphanGroup` | safety | A thread group that was not told to stop belongs to an entry of the cub_master its server is registered with. | `master_heartbeat.c` `hb_resource_job_confirm_dereg` (a deregistered process is gone before its entry is removed); `heartbeat.c` (a process that loses cub_master shuts itself down, `hb_Proc_shutdown`) |
| C4 | `Restarted` | liveness | An entry whose group ended by itself (an error, the memory limit, the death of the server) does not stay dead: the group is started again. | ADR 0083 decision 12 ("에러로 끝난 수신기·적용기는 … 지금 프로세스를 다시 띄우던 규칙으로 다시 시작"); `master_heartbeat.c` `hb_resource_job_proc_start` |
| C5 | `StopDone` | liveness | A deregistered entry goes away, whatever its threads do. | user 2026-12-08, ADR 0083 decision 33: the SIGKILL of `hb_resource_job_confirm_dereg` gave "반드시 끝나고 cub_master가 다시 시작할 수 있는 상태"; after the confirm retries cub_master kills the server |
| C6 | `Settles` | liveness | After the last user command, failure and crash, every entry is either gone or registered. | C4 and C5 together, ADR 0083 decision 41 |
| C7 | `QuitRemoves` | safety | An entry whose group ended for good (an error a new start would meet again, or a copy a user asked for once) is gone until a user starts it again. | `log_writer.c` `logwr_copy_log_file`: on `ER_HA_LW_FAILED_GET_LOG_PAGE` the process called `hb_deregister_from_master ()` before it ended ("Encountered an unrecoverable error and will shut itself down"); a `copylogdb --start-page-id` ran outside the heartbeat |
| R1 | `Refines` | refinement | Every run of the implemented control plane is a run of the design's: C1–C3 and C7 hold of the code's steps. | ticket resolution condition ("구현 spec 이 설계 spec 을 refine 한다") |

| A1 | `OneHolder` | safety | Two log appliers never hold the database at once. | `log_applier.c` `la_lock_dbname` before a committed transaction is applied; `file_io.c` `fileio_lock_la_dbname` (`fileio_lock_file_write` on `$CUBRID/var/APPLYLOGDB/<db>`) |
| A2 | `NoSteal` | safety | An applier never takes the database while the owner record names another peer's copy-log path, whether that peer's applier runs or not. | `fileio_lock_la_dbname`: a record with another `log_path` is `ER_IO_MOUNT_LOCKED` before the lock is tried; the record is cleared only by its owner (`fileio_unlock_la_dbname`, `clear_owner`) |
| S1 | `PromoteAfterApply` | safety | The server becomes active only when every peer has a registered applier session whose last word is done. | `server_support.c` `css_check_ha_log_applier_done` ("check all log appliers have done"), called from `css_change_ha_server_state` and `css_notify_ha_log_applier_state` |
| S2 | `NoLostState` | safety | What a running applier last told the server is in the table. | `log_applier.c` `la_change_state`: `la_Info.apply_state` is set only after `boot_notify_ha_log_applier_state` returned no error, and a state is told once |
| S3 | `NoStaleSlot` | safety | A table entry that is not unregistered is the last word of a live applier session, one entry per applier. | `boot_sr.c` (`xboot_unregister_client` and the connection-close path): an applier that leaves is told as `HA_LOG_APPLIER_STATE_UNREGISTERED` |
| F1 | `OwnLogOnly` | safety | The server's lookup of its own active log by volume number is never answered with a copy log. | `file_io.c` `fileio_cache`, `fileio_get_volume_descriptor` (a system volume is found by its number in a list); `log_writer.c` `logwr_initialize`, `logwr_writev_append_pages` (the copy log is mounted and formatted as `LOG_DBLOG_ACTIVE_VOLID`); ADR 0083 decision 40 |
| D1 | `DeadOnlyWhenPeerDied` | safety | The header of a copy log says its source is dead only after an exchange the peer's server broke; a receiver that is told to stop writes no such header. | develop's copylogdb: SIGTERM sets `logwr_need_shutdown` (`log_writer.c` `logwr_shutdown_by_signal`) and the process leaves its loop at the peer's next answer, with `ER_HA_LW_STOPPED_BY_SIGNAL` and no header write; `HA_SERVER_STATE_DEAD` is written only on `ER_NET_SERVER_CRASHED` ("Write the server is dead at the log header"); [#702](https://github.com/xmilex-git/workspace/issues/702) (develop passes `FoldHa.ReceiverStopsAndStarts`) |
| D2 | `ApplierSleepsOnlyOnDeath` | safety | The applier reports done and sleeps the 60 seconds of a dead source only on a header written after the peer's server died: a stop and start of the receiver alone leaves the applier applying. | `log_applier.c` `la_change_state` (done on a dead source at the end of the log), `la_apply_log_file` and `la_unlock_dbname` (`clear_owner`: `LA_SLEEP (60, 0)`); #702's acceptance (`test_fold_ha_receiver*` pass, the row arrives within 40 seconds) |

`HaGroupImpl.liveness` checks C4–C6 on the implementation (`LiveSpec`: the same fairness on its steps, with the
connector's `QSend` and a stopping server's `ServerExit`), so that cub_master's own steps have mutants there.

Fairness C4–C6 need (`Fairness`): cub_master's resource jobs run (`Restart`, `MasterRecv`,
`MasterSeesServerGone`, `MasterStart`), the server reads its requests and registers (`ServerRecv`,
`ServerRegister`, `ServerSeesMasterGone`, `ServerStart`). No fairness on a group's own end: the two liveness cfgs are the two answers that were on the table (`FairEscalate`: cub_master's confirm job runs and kills
the server; `FairStop`: a group told to stop ends).

## Decisions kept as constants

| Constant | Options | State |
|---|---|---|
| `Escalate` | `kill_server` (cub_master sends SIGKILL to the server after the confirm retries), `none` | settled `kill_server` (user 2026-12-08, decision 33): `HaGroup.liveness` passes with `kill_server` and no assumption on the threads, `HaGroup.mutant-no-escalation` fails `StopDone` with `none`, `HaGroup.liveness-stop-assumed` passes with `none` only under `FairStop` |
| `UseGen` | cub_master and the server compare a generation number carried by every message, or not | settled by TLC: not needed. The design is `UseGen = FALSE` (every cfg but `HaGroup.usegen`, which passes too); `entGen` and the `n` of a message stay in the model as ghosts the properties read. `GenReset` (a restarted cub_master counts from 1 again) is then only a ghost choice: both values pass (`HaGroup.cfg`, `HaGroup.genkeep`) |

## Refinement map — HaGroup (design; code sites are today's, to be re-grounded at implementation)

| Model | Code today | In the design | One step because |
|---|---|---|---|
| `ent[g]` | `master_heartbeat.c` `HB_PROC_ENTRY.state` (`HB_PSTATE_*`): none = no entry, started = `STARTED`/`NOT_REGISTERED`, registered = `REGISTERED`, dead = `DEAD`, dereg = `DEREGISTERED` | the same entry, found by its args (several entries have the server's pid) | read and written under `hb_Resource->lock` |
| `UserStart` | `util_service.c` `us_hb_copylogdb_start`, `us_hb_applylogdb_start` (`proc_execute`), `commdb` `COMMDB_HA_START_UTIL_PROCESS` → `hb_start_util_process` | cub_master creates the entry and sends a start request to the server | one `hb_Resource->lock` section and one send |
| `Restart` | `hb_resource_job_proc_start` (fork, exec) | the same job sends a start request | same |
| `UserStop` | `hb_deregister_by_args` → `hb_resource_job_proc_dereg` (SIGTERM) | the job sends a stop request | same |
| `MasterRecv` started | `hb_register_new_process`, `hb_resource_job_confirm_start` | the server's "started" notice | one lock section |
| `MasterRecv` ended | `hb_cleanup_conn_and_start_process` (the process's socket closed), `hb_resource_job_confirm_dereg` (`kill (pid, 0)` says ESRCH) | the server's "ended" notice | one lock section |
| `MasterSeesServerGone` | `hb_cleanup_conn_and_start_process` for the server's entry | the same function also turns that server's receiver and applier entries dead | one lock section |
| `MasterEscalate` | `hb_resource_job_confirm_dereg`: `kill (proc->pid, SIGKILL)` after `ha_max_process_dereg_confirm` retries | the same line; the pid is the server's | a signal |
| `link`, `toSrv[g]`, `toMas[g]` | the connection the server registered on (`master_connector.cpp`; `SERVER_CHANGE_HA_MODE`, `SERVER_GET_EOF` go over it) | new request and notice kinds on it | a TCP stream: in order, lost together when either end closes. The model keeps the order per group only, so it allows every run of the stream and more |
| `ServerRegister` | `master_connector.cpp` (`SERVER_REGISTER_HA_PROCESS`) | unchanged; `sConn` is a count of it kept by the server | — |
| `ServerRecv` start | — (new) | the server starts the group's threads unless a group of that kind and peer exists, and answers started or ended | one section of the server's group table mutex |
| `ServerRecv` stop | `log_applier.c` `la_shutdown_by_signal`, `log_writer.c` `logwr_shutdown_by_signal` (SIGTERM handlers) | shutdown flag, interrupt of the applier session's transaction, shutdown of the receiver's socket | one section of the same mutex |
| `GroupFails`, `GroupStopped` | the process exits (`util_cs.c` `copylogdb`, `applylogdb`: return) | the group's last thread removes it from the table and the server sends ended, only on the connection the group was started on | one section of the same mutex |
| `ServerSeesMasterGone` | `heartbeat.c` `hb_Proc_shutdown` ("Disconnected with the cub_master and will shut itself down") | the server tells every group to stop | one section |
| `ServerCrash`, `ServerStart` | the process | every group is gone with it | — |

## Refinement map — HaGroupImpl (the implementation, at `26f2e65d2c`)

One action per section of cub_master's `hb_Resource->lock` or of the server's `css_Ha_group_mutex`. The mapping to
`HaGroup` is at the end of `HaGroupImpl.tla`: a server that stops its groups (`stopping`) is, for the design's
model, a server that is gone.

| Model | Code | Protection, and why one step |
|---|---|---|
| `ent[g]` | `master_heartbeat.c` `HB_PROC_ENTRY.state` of the entry whose `args` are the group's (`hb_return_proc_by_args`) | `hb_Resource->lock` |
| `entGen`, `sConn`, the `n` of a message | — (ghosts: a request and a notice carry the group's args only) | — |
| `UserStart` | `master_heartbeat.c` `hb_start_util_process` (from `commdb -t`: `util_service.c` `us_hb_copylogdb_start`, `us_hb_applylogdb_start`, `util_cs.c` `ha_tool_run`): the entry is made and `hb_group_send (SERVER_START_HA_GROUP)` goes out | one section of `hb_Resource->lock`; an entry of those args that exists makes it a no-op |
| `Restart` | `hb_resource_job_proc_start`, the branch of a group's entry: `HB_PSTATE_DEAD` and a registered server | one section |
| `UserStop` | `hb_deregister_by_args` → `hb_deregister_process`: `HB_PSTATE_DEREGISTERED` and `hb_group_send (SERVER_STOP_HA_GROUP)`; a dead entry is removed | one section. `HaGroupImpl.mutant-stop-from-job` is the two sections a process had (the state now, the signal from the job) |
| `MasterRecv` | `hb_resource_receive_group_notice` (`master_request.c` dispatches `SERVER_HA_GROUP_NOTICE`) | one section |
| `MasterSeesServerGone` | `hb_cleanup_conn_and_start_process` → `hb_group_server_gone` | one section |
| `MasterEscalate` | `hb_resource_job_confirm_dereg`: `kill (proc->pid, SIGKILL)` after `ha_max_process_dereg_confirm` retries, the pid being the server's | a signal; `ProcessEnds` is what the kernel does with the process |
| `link`, `toSrv[g]`, `wire[g]` | the connection the server registered on (`master_connector.cpp`) | a stream: in order, lost with either end. The model keeps the order per group |
| `q` | `master_connector.cpp` `ha_notices` (`post_ha_group_notice`) | `ha_notice_mutex`; a post is inside the group table's section that decides it |
| `QSend` | `connector::send_ha_group_notice`: one notice from `ha_notices` to the connection, when it is established and between two requests | the connector's thread only |
| `ServerRegister` | `connector::handle_master_transmission` (`prepare_heartbeat_register`); `registered`: an HA server registers once | the connector's thread |
| `ServerRecv` start | `connector::ha_group_request` → `server_support.c` `css_ha_group_start`: refused when a group of that kind and copy-log path exists (`Key`), said to nobody when `css_Ha_groups_stopping` | one section of `css_Ha_group_mutex`, the post included |
| `ServerRecv` stop | `css_ha_group_stop` → `css_ha_group_request_stop` (the flag, the condition, `shutdown` of the receiver's socket, the interrupt of the applier's transaction) | one section |
| `GroupFails`, `GroupStopped`, `GroupQuits`, `GroupEndsSilent` | `css_ha_group_thread`, its last section: the group leaves `css_Ha_groups`, and unless the server is stopping its end is posted (`HB_GROUP_ENDED`, or `HB_GROUP_ENDED_FOR_GOOD` after `css_ha_group_no_restart`) | one section; it runs after `util_server_ha_group` returned, so after the applier's session unregistered (decision 42) |
| `ServerSeesMasterGone` | `connector::disconnect`, HA on: `m_stop = true` ("Disconnected with the cub_master and will shut itself down") | the connector's thread |
| `ServerShutdown`, `stopping` | `server_support.c` `css_init` after the connector ended → `css_ha_group_stop_all`: `css_Ha_groups_stopping`, every group told to stop, a bounded wait | one section |
| `ServerExit`, `ServerCrash`, `ServerStart` | the process | — |

Differences from the design's model, each checked by the mapping: (1) a notice is queued before it is sent, so a
server that dies can take queued notices with it (`lost`; `HaGroupImpl.witness-lost-notice`): cub_master then
learns of the group's end from the connection, as `HaGroup`'s `MasterSeesServerGone` has it. (2) An HA server does
not outlive its cub_master and registers once, so the design's "a group of an earlier connection" does not exist
in the code and a group's end is never told on another connection than its own (the design's
`mutant-orphan-reports` has no code path). (3) From `css_Ha_groups_stopping` on the server tells nothing:
`HaGroupImpl.mutant-notice-while-stopping` (a notice of a group that ended during the stop) breaks the
refinement. (4) `hb_deregister_process` sends the stop in the section that sets the state.

## Refinement map — ApplyOwner

| Model | Code today | In the design | One step because |
|---|---|---|---|
| `rec` | the content of `$CUBRID/var/APPLYLOGDB/<db>` (pid, db name, the owner's copy-log path) | unchanged; the pid is the server's | a small file written with one `fprintf`/`fflush` |
| `Holds(p)` | `la_Info.db_lockf_vdes != NULL_VOLDES` | the same field of that applier's run structure (decision 34) | one thread's own state |
| `mtx` | the fcntl lock (`fileio_lock_file_write`), which excludes processes only | a server mutex around the record, held from the read of the record to its write | a pthread mutex |
| `LockEnter`, `LockCheck`, `LockWrite` | `fileio_lock_la_dbname`: `fscanf` of the record, the lock, `fprintf` of the record | the same reads and writes inside the mutex | the read and the write are two file operations |
| `UnlockEnter`, `UnlockClear`, `UnlockRelease` | `fileio_unlock_la_dbname` (`clear_owner`): `fopen "w+"`, `fileio_release_lock`, `fileio_close` | inside the mutex | same |
| `GroupEnd` | the process dies: the lock goes, the record stays | the group ends outside the mutex sections: the record stays | the group's teardown |
| `ServerCrash` | — | every applier is gone, the record is what the file holds | — |

## Refinement map — ApplySlots

| Model | Code | One step because |
|---|---|---|
| `slot`, `num` | `server_support.c` `ha_Log_applier_state[]`, `ha_Log_applier_state_num` | read and written under `CSECT_HA_SERVER_STATE` |
| `Put` | `css_notify_ha_log_applier_state`, the table loop | one critical section |
| `Promote` | the same function: `css_check_ha_log_applier_done`, `css_transit_ha_server_state (ACTIVE)` | the same critical section as the table change |
| `ToBeActive` | `css_change_ha_server_state (HA_SERVER_STATE_ACTIVE)` on cub_master's change-mode request | one critical section |
| `AppNotify` | `log_applier.c` `la_change_state` → `boot_notify_ha_log_applier_state` (an in-process call in the design) | the call is one critical section; `la_Info.apply_state` is the applier's own |
| `AppEnd`, `AppUnreg` | the applier's session ends: `xboot_unregister_client` → `css_notify_ha_log_applier_state (UNREGISTERED)` | design rule: the group leaves the server's group table (HaGroup's `GroupFails`/`GroupStopped`, the ended notice) only after its session unregistered |
| `AppStart` | HaGroup's start of the next group: a new session, a new client id | — |

## Refinement map — CopyLogFd

| Model | Code today | In the design | One step because |
|---|---|---|---|
| `cached` | `file_io.c` `fileio_Sys_vol_info_header` (the list of system volumes) | the server's own log only | written under `fileio_Sys_vol_info_header.mutex` |
| `ReceiverOpen`, `ReceiverClose` | `log_writer.c`: `fileio_mount`/`fileio_format`/`fileio_dismount` with `LOG_DBLOG_ACTIVE_VOLID`, `LOG_DBLOG_ARCHIVE_VOLID`, `LOG_DBLOG_BG_ARCHIVE_VOLID` | `fileio_open`/`fileio_close` on descriptors of the receiver's run structure; the format writes go through those descriptors | the receiver's own state |
| `ServerLookup` | `fileio_get_volume_descriptor`, `fileio_get_volume_label`, `fileio_synchronize_all` | unchanged | one walk of the list under its mutex |

## Refinement map — RecvStop (at `d5d97d3225` plus the fix of #702, `log_writer.c` `logwr_peer_lost`)

| Model | Code | One step because |
|---|---|---|
| `stop` | `server_support.c` `CSS_HA_GROUP.stop` of the receiver's group; read by `css_ha_group_stop_requested` (`logwr_need_shutdown`) | written and read under `group->mutex` |
| `sock` | the receiver's socket to its peer (`log_writer.c` `logwr_Peer_fd`, the group's `peer_fd`): open, shut down by the stop request, or closed by the peer | the kernel's; `peer_fd` is read under `group->mutex` |
| `hdr` | `ha_server_state` in the header page of the copy log's active file, written by `logwr_flush_header_page` and read by the applier (`log_applier.c` `la_fetch_log_hdr` into `la_Info.act_log.log_hdr`) | one page write, one page read |
| `hold` | `log_writer.c` `logwr_Gl.loghdr_pgptr`: the header page of the peer the receiver has in hand, set when a reply with pages is taken in (`logwr_set_hdr_and_flush_info`) and NULL in a new run (`logwr_copy_log_file`); `logwr_flush_header_page` writes nothing without it, so a receiver that got no pages since its connect cannot write "dead" | the receiver's own |
| `StopRequest` | `css_ha_group_request_stop`: `group->stop = true`, then `shutdown (group->peer_fd, SHUT_RDWR)` | one section of `group->mutex`; `RecvStop.mutant-shutdown-first` is the two in the other order as two sections |
| `PeerDies`, `PeerRevives`, `MasterCommits` | the peer node (its server ends or is killed, cub_master starts it again; a commit on it) | the environment |
| `RecvStarts` | `logwr_copy_log_file` → `logwr_get_log_pages` → `logwr_peer_connect` returned `NO_ERROR` (a group that cannot connect ends with `ER_NET_CANT_CONNECT_SERVER` and writes nothing: it stays ended in the model) | the receiver's own state; a new group has `stop = false` (`css_ha_group_start`) |
| `RecvGot` | `logwr_get_log_pages`: `logwr_peer_read` returned the reply and the pages | a recv; the stop request can come between it and the write, which is why the write is a step of its own |
| `RecvWrites` | `logwr_write_log_pages` → `logwr_flush_all_append_pages`, `logwr_flush_header_page` (the header last, with the state the peer sent) | the receiver's own file; the applier reads the header page whole |
| `RecvSeesStop`, `RecvAsks` | `logwr_copy_log_file`: `while (!ctx.shutdown && !logwr_need_shutdown)` between two exchanges. Told to stop, the receiver ends with `ER_HA_LW_STOPPED_BY_SIGNAL` and goes into no recv; otherwise `logwr_get_log_pages` sends the next page request and waits for the answer | one read of the flag under `group->mutex`; a stop request that comes after it meets the receiver in its recv (`RecvFails`) |
| `RecvFails` | `logwr_peer_read` returns false (`recv` 0 or an error) | a recv |
| `RecvClassifies` | `logwr_peer_lost`: under a stop request `NO_ERROR` and nothing written; otherwise `ER_NET_SERVER_CRASHED`, and `logwr_get_log_pages` sets `HA_SERVER_STATE_DEAD` and calls `logwr_flush_header_page`. The peer's own `END_CALLBACK` with an error takes the second branch | one read of the flag under `group->mutex`; the flag was set before the shutdown that made the recv fail (`StopRequest`) |
| `RecvErrors` | every other end of `logwr_copy_log_file` (`ER_HA_LW_FAILED_GET_LOG_PAGE`, an error of its own files, a rebuilt peer: `logwr_reinit_copylog`) | no header state is written with a dead source. The constant `Errors` turns the action off in the witness and mutant cfgs, whose counterexamples are the paths of the path tests: a test cannot make the receiver's own files fail, and with the action on TLC ends a stopped receiver by it (the shortest way). The main, scale, Apalache and trace cfgs have it on |
| `ApplierApplies` | `la_apply_log_file`: `la_log_record_process` up to the header's `eof_lsa` | the applier's own |
| `ApplierSeesDead` | `la_change_state` (`HA_LOG_APPLIER_STATE_DONE` on `HA_SERVER_STATE_DEAD` at the end of the record), then `la_apply_log_file` "check log hdr's master state" → `la_unlock_dbname (clear_owner)` → `LA_SLEEP (60, 0)` | the applier's own; one read of the header page |
| `ApplierWakes` | the return of that sleep (60 seconds, or the applier's own stop: `css_ha_group_sleep`) | — |

Callers of `logwr_peer_lost`: the two failed reads of `logwr_get_log_pages` (the reply, the pages). The third
`ER_NET_SERVER_CRASHED` of that function (an `END_CALLBACK` whose error is not the receiver's own) is the peer's
word that it ends, and stays a dead source. A length the receiver's buffer cannot hold shares the second site: under
a stop request it ends the receiver without a header write, as any other error of the exchange.

## Wait points of a group (decision 33: every one answers the stop)

The stop is the group's shutdown flag, an interrupt of the applier session's transaction and a shutdown of the
receiver's socket. A sleep becomes a timed wait on the group's stop condition, so the flag is seen at once.
Listed from `log_applier.c`, `log_writer.c` and `util_cs.c` at `f40f72bd8e`; the recorded runs of the
implementation stop a group at each row.

| Wait | Code today | Answers a stop today | In the design |
|---|---|---|---|
| applier: the owner record is another peer's | `la_lock_dbname`: `while (1)` with `LA_SLEEP (3, 0)` | no: the loop does not read the flag (the process was killed) | the loop reads the flag; timed wait |
| applier: after the owner record is cleared | `la_unlock_dbname`: `LA_SLEEP (60, 0)` | no (as long as the whole confirm budget) | timed wait |
| applier: replica time bound reached | `la_apply_log_file` tail (`select (0, NULL, NULL, NULL, NULL)`, "waits indefinitely") | only by a signal | wait on the stop condition |
| applier: replica delay | `while ((time (NULL) - eot_time) < replica_delay) LA_SLEEP` | no | the loop reads the flag |
| applier: retry of a failed item | `la_apply_repl_log`: `LA_SLEEP (10, 0); continue` | after the sleep | timed wait, flag read before the retry |
| applier: the copy log is not there, not formatted, marked for delete | `la_find_log_pagesize` and its helpers: `LA_SLEEP` 0.2 s to 3 s in loops on `la_applier_need_shutdown` | yes, after the sleep | timed wait |
| applier: no new log, page not there yet | `la_apply_log_file` main loop: `usleep` 0.1 s to 0.3 s, `LA_SLEEP (1, 0)` | yes, after the sleep | unchanged (shorter than the confirm interval) |
| applier: log rebuilt on the peer | `la_apply_log_file` tail: `LA_SLEEP (10, 0)` before the group ends | after the sleep | timed wait |
| applier: lock wait (lock timeout is infinite), log flush at commit, page latch | the server, now in the same process | — | the transaction interrupt wakes the lock wait; the flush and a latch end by themselves |
| receiver: the next log pages of the peer | `logwr_get_log_pages` → the request's receive; in sync mode the peer answers only when it has log | by a signal | shutdown of the socket ends the receive |
| receiver: the peer took the connection and its login has not answered | `connection_cl.cpp` `css_connect_to_cubrid_server`: `connection_timeout` ends with `SERVER_CONNECTED`; the register request after it has no limit | by a signal | `logwr_peer_connect`: `connection_timeout` ends with the peer's `DIRECT_ACCEPT` frame (map ticket #695), the connect reply after it has no limit; shutdown of the socket ends the receive, as for the log pages (`css_ha_group_set_peer_fd` is called before the first write). The models do not have the limit: no rerun |
| receiver: cannot reach the peer | `util_cs.c` `copylogdb`: `sleep` 1 s to 30 s, then retry | no | timed wait |
| receiver: TDE key not loaded yet | `logwr_writev_append_pages`: `sleep (1)`, a bounded number of retries | bounded | unchanged |
| receiver: write and sync of the copy log | `fileio_write`, `fileio_synchronize` | ends by itself | unchanged |

### Stops recorded at the wait points (implementation `26f2e65d2c`, run `Waits`, instrumented build `01a6764cca54`)

Time is from cub_master's `UserStop` event to the server's `GroupEnd` event of the same group, read from the trace.

| Wait | How the run reaches it, and the event that shows it | Stop to end | After the restart |
|---|---|---|---|
| applier: the owner record is another peer's | a foreign record is written into `var/APPLYLOGDB/hadb`, the applier is started and the master commits one row: 3 `LockCheck r=refused` events before the stop | 1 ms; the server's pid is the same | the row the stop left unapplied is on the slave (1 row) |
| applier: the copy log is not there | the receiver is stopped and the copy log directory replaced by an empty one, the applier started | 1 ms | — |
| applier: lock wait | a reader of the slave holds the table while the master's `ALTER TABLE` is applied: `lockdb` shows 1 waiting applier transaction | 71 ms | the column the interrupted `ALTER` adds is there (`c2 = 7` of the row inserted afterwards) |
| receiver: cannot reach the peer | the peer's cub_master and server are killed; the receiver's entry stays registered | under 1 ms | — |
| receiver: the next log pages of the peer | the receiver of a running pair is stopped (it waits in the receive of its request) | 336 ms | — |
| applier: no new log (the idle state) | every other applier stop of the runs | under 50 ms | — |
| a group that does not answer (decision 33) | run `Escalate`, a fault flag keeps the group's thread in a loop that reads no flag, `ha_max_process_dereg_confirm=10`: `MasterEscalate`, the server's pid 46 → 468 | the server is killed | the server registers again and its receiver is started; the applier's entry is gone |

Two defects of the implementation were found by these stops and fixed in `26f2e65d2c`. (1) The stop's interrupt
dropped the transaction being applied from the apply list, and a later commit of the applied position passed it:
the `ALTER TABLE` of the lock-wait row was missing on the slave after the restart. A stopped applier now ends
without saving its position. (2) `la_lock_dbname` returned the stop's error from the owner-record wait and its
caller went on: the optdebug server aborted at `la_apply_repl_log`'s `assert_release (error == NO_ERROR)` (the stop
took 15.4 s, 1 core), and a release server would have applied without the record. The caller returns the error.

Not recorded, read in the code only: the replica time bound and the replica delay (no replica node in the
harness), the 10 s before the retry of a failed item, the 10 s after the log was rebuilt on the peer, the 60 s
after the owner record is cleared. All four are `LA_SLEEP`, which in the server is `css_ha_group_sleep`, the
timed wait on the group's stop condition that the rows above end.

## Trace validation

The scratch worktree `cas-fold-v2-u3trace` is `26f2e65d2c` plus `tools/fold-v2/harness/u3/tla/instrument.py`
(105 added lines in 6 files and `src/base/tlatrace.h`; three fault flags: an applier error, a group that does not
answer a stop, the lookup probe), optdebug install libcubrid `01a6764cca54`. Each step of the refinement maps
writes one `TLATRACE` line to a file of its process with `seq` = `CLOCK_MONOTONIC` ns taken inside the step's
protection, so the events of cub_master and cub_server of one node are one ordered run. Runs are recorded on the
two-node podman harness (`tools/fold-v2/harness/u3/trace/record_all.sh`), one run per node and module; the applier
state table is memory of a server process, so `ApplySlots` takes one run per server process (`...P2`).

| Run | What it does |
|---|---|
| `Basic` | start of both nodes, replication, hand stop and start of each group, heartbeat stop |
| `Failover` | 60000 rows of replication delay, then the master is killed: the slave is promoted after its applier is done (61000 rows) |
| `Restarts` | the applier ends on an injected error and is started again; the server is killed (`kill -9`) and its groups are started again in the new server |
| `MemLimit` | `ha_apply_max_mem_size=3`: the applier ends on the memory limit (error -1035, twice) and is started again |
| `Waits` | the stops of the table above |
| `Escalate` | the last step of a deregistration (the server is killed) |

Result: 50 accepted runs (`*Trace.witness-trace-*`: every run of both nodes against `HaGroupImpl`,
`ApplySlots`, `ApplyOwner` and `CopyLogFd`; the longest is `WaitsN2`) and 6 corrupted runs refused
(`*Trace.reject-*`, made by `trace/mkreject.py` from `BasicN2`: a notice dropped before it is sent, an end
before the start, a stop before the deregistration, a promotion before the applier is done, the owner record
written before it is checked, a lookup that finds the receiver's copy log). The script of `Waits` writes and
removes the foreign owner record itself; both edits are events of the run (`EnvRecord`, `EnvClear`) that
`ApplyOwnerTrace` takes only while no applier of the server holds the record.

`RecvStop` (2026-12-10): the unit worktree `cas-fold-v2-702-unit` (`4b422ac8dc`, ws-697's `unit_tests/fold` on
`d5d97d3225`) plus the fix plus `tools/fold-v2/harness/r702/tla/instrument.py` (53 added lines in 3 files and
`src/base/tlatrace.h`), optdebug unit install libcubrid `6dd499653a8d`; the instrumentation was taken out again
after the runs (libcubrid `b7a3b1ff01f9`, the same as before it). Runs are recorded by the GoogleTest binary
`test_fold_ha` (two nodes made of namespaces) with `CUBRID_TLATRACE` set, one run per server process:
`Stops` = `FoldHa.ReceiverStopsAndStarts:FoldHa.ReceiverStartedByHand` (three stops of the slave's connected
receiver: two end in `RecvClassifies dead=0`, one in `RecvSeesStop` after a `RecvWrites` that followed the stop
request; the heartbeat stop at the end is the peer's death, `dead=1`, `ApplierSeesDead`, `ApplierWakes`),
`Failover` = `FoldHa.MasterNodeDiesAndComesBackAsSlave` (the master is killed: `dead=1`, `ApplierSeesDead`; it
comes back and the receiver connects again; `...N1P2` is the old master's new server). 5 runs accepted
(`RecvStopTrace.witness-trace-*`), 2 corrupted runs of `StopsN2` refused (`reject-stop-dropped`: the first stop
request dropped, so the `dead=0` after it is a failed recv taken as no death with no stop request up;
`reject-write-after-end`: the connect after the first end dropped). Hidden steps: `PeerDies`, `PeerRevives`,
`MasterCommits`, `RecvAsks`, `RecvGot`, `RecvFails`, `ApplierApplies` (the peer node and the recv are not the server's to log; rows are not counted). A header flush
that writes "dead" is the `RecvClassifies dead=1` event, not a `RecvWrites`. `RecvErrors` and the mutant's
`StopFlagLate` are in no run (no error of the receiver's own files was injected).

Actions of `HaGroupImpl` in no accepted run: `MasterCrash`/`MasterStart` (the harness's cub_master ends only
with its node), `GroupQuits` (a group that ends for good: a one-time copy from a page a user names, a receiver
whose peer cannot give the page) and the refused start of `ServerRecv` (two entries of one kind and peer). The
model checks them (`HaGroupImpl.witness-quit`, `-refused`); the hand-run tools' start and stop are in the
gate's smoke (`hand-copylogdb`, `hand-applylogdb` lines), not in a trace.

## Path tests — RecvStop

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

Fork `unit_tests/tla_paths/` (branch `wip/702-unit` over ws-697's `unit_tests`, handed to
[#697](https://github.com/xmilex-git/workspace/issues/697)): `test_recv_stop_paths.cpp` with one item per cfg of
`RecvStop` and `RecvStopTrace` that has a path (3 mutants, 6 witnesses, 5 recorded runs, 2 rejects; each also as
`_mc`), path files in `unit_tests/tla_paths/CBRD-27430-U3/`. The server is booted in-process on a database of the
test's own; the receiver is the HA thread group `css_ha_group_start` starts, parked at the step sites of
`log_writer.c` (`recvstop.wait`, `.got`, `.loop`, `.failed`, `.ended`); cub_master's stop is `css_ha_group_stop`
on an actor thread; the peer's server is the test, on a port of this host, answering with what this server's own
log writer packs (`bridge_logwr_pack_log_pages`). Compared after every step: the group's stop flag, where the
receiver is, and `ha_server_state` in the header page of the copy log read from the file.

What the driver marks instead of running: `MasterCommits` and the applier (`ApplierApplies`, `ApplierWakes`;
`ApplierSeesDead` checks only that the header page says "dead"): the applier's code is not changed by #702 and is
not run here, so D2 is covered in code by `test_fold_ha_receiver*` and in the paths only up to the header. What the
model leaves out and the driver passes over: a receiver that finds a copy log asks for the header page alone
first (`logwr_get_log_pages`, "To check database equality at first"), an exchange that changes nothing; the
`recvstop.got` site is reached only by a reply with pages. `RecvErrors` is in no path (`Errors = FALSE`).

Mutant proof (`tools/tla/mutant-paths`, patches in `unit_tests/tla_paths/CBRD-27430-U3/mutants/`): `no_check`
takes the stop check out of `logwr_peer_lost`; `shutdown_first` shuts the socket in a section of its own and sets
the flag in a later one, parked between the two with the group table's mutex released
(`UNIT_TEST_STEP_UNLOCKED`: `css_ha_group_stop` holds it, and the driver's bridge needs it). The result is in
`## Result`.

## Path tests — HaGroupImpl, ApplyOwner, ApplySlots, CopyLogFd

Fork `unit_tests/tla_paths/` ([#708](https://github.com/xmilex-git/workspace/issues/708)), path files in
`unit_tests/tla_paths/CBRD-27430-U3/`. Two binaries drive the paths, one per process of the code:

- `test_ha_group_paths` (SERVER_MODE, items `tla_<cfg>`): the server booted in-process on a database of the test's
  own (`hapathsdb`). CopyLogFd: a receiver's copy log is formatted or mounted and dismounted on an actor thread that
  keeps its own volumes (`fileio_set_thread_keeps_own_volumes`), and the server's lookup is
  `fileio_get_volume_descriptor` and the walk of the system volume list (`bridge_fileio_system_volume_descriptors`).
  ApplyOwner: each peer's applier is an actor calling `fileio_lock_la_dbname` / `fileio_unlock_la_dbname`, parked at
  `laowner.lock.entered`, `.checked`, `laowner.unlock.entered`, `.cleared`; the record is read from the file. ApplySlots:
  a peer's applier is an HA thread group (applylogdb args whose copy log is not there, so its work ends at once); the
  test plays the session on the group's thread at `hagroup.run` / `hagroup.ended` (its connection's client id, the
  notices of `la_change_state` and of `xboot_unregister_client`), and cub_master's change-mode request is
  `css_change_ha_server_state`. HaGroupImpl, the server's side: a request reaches the server as the connector's call
  (`css_ha_group_start`, `css_ha_group_stop`), a queued notice leaves as the connector's thread takes it
  (`bridge_take_ha_group_notice`); a group runs a log receiver whose peer is not there and waits in its retry loop;
  `GroupFails` is the answer no to the choice `hagroup.retry`, `GroupQuits` the same with `css_ha_group_no_restart`
  called there (what a receiver does on a page its peer cannot give); the server's stop is `css_ha_group_stop_all`
  parked at `hagroup.stopall.requested`; the end of a server process is emulated (its groups end silently, its queue
  is gone: `bridge_css_ha_groups_new_process`, `bridge_clear_ha_group_notices`).
- `test_ha_master_paths` (CS_MODE, items `tla_master_<cfg>`): cub_master's own code (master.c with `main` renamed by
  a compile definition of the test's directory, master_request.c, master_util.c, master_heartbeat.c,
  master_server_monitor.cpp) with the test as the server on a socketpair and a child process of the test as the
  server's pid. `hb_start_util_process`, `hb_deregister_by_args`, `hb_resource_receive_group_notice`,
  `hb_cleanup_conn_and_start_process` and the resource jobs (`bridge_hb_run_resource_job`: the restart, the
  deregistration, its confirm) run as cub_master runs them; the choices `hbgroup.restart_delayed` and
  `hbgroup.dereg_given_up` decide the two times the model leaves open (`HB_PROC_RECOVERY_DELAY_TIME`, the confirm
  retries). A lasso that ends in stuttering is left when cub_master's fair jobs (a queued restart, the last step of a
  deregistration) move the code.

Each HaGroupImpl path runs in both binaries; each binary marks the other process's steps. Compared: server
`alive` (a group in `css_Ha_groups`), `stopReq` (its stop flag), `stopping`, `q` (the queue, by group and kind);
cub_master `ent` (`HB_PROC_ENTRY.state`), `toSrv` (the requests read off the connection). The mutants of each side are
that binary's items (`tla_path_items`' fifth argument), and so is the reject whose `QSend` was dropped (cub_master's).

What the model has that the code cannot take, and what was done:
- `UserStart`, `Restart` and `MasterEscalate` with `link = "srvGone"` (the server's process is gone, cub_master has not
  seen it): the start's send fails and the start is refused with no entry (`master_heartbeat.c:7280`,
  `hb_start_util_process`), the restart job's send fails and the job is queued again with the entry dead (`:3207`),
  and the confirm job's `kill (proc->pid, 0)` says ESRCH, so it only removes the entry (`:3845`). The three guards
  are `mUp /\ link = "up"` (they were `MasterSeesServer`), workspace `4322358a`; found by
  `HaGroupImpl.mutant-no-restart`, whose paths left the code first at a SIGKILL of a server that had not registered
  with this cub_master, then at a start the model made on a dead connection.
- `GroupStopped` with `link = "none"` and no stop request: the code tells a group to stop only by a request or by
  `css_ha_group_stop_all`, which sets `stopping` first. No path takes it.

Driver choices that keep a path followable: ApplySlots' notice of "unregistered" a session sends when it registers
(and that notice told again, `NotifySame`) is a mark, as `ApplySlotsTrace` takes it as no step (the code would
take a table entry for it); a group's end site `hagroup.ended` is right after the group's work returned, before its
thread entry is retired, so a session's last notice can be told there; RecvStop's receiver parks only at its own
sites (`recvstop.*`), its group's thread passing `hagroup.*`.

The three reorder rejects are items (2026-12-13, #711: `tools/tla/tla2path --reject` writes `BasicN2`'s steps in the
reject's order): `HaGroupImplTrace.reject-end-before-start` and `-stop-before-dereg` in both binaries,
`ApplyOwnerTrace.reject-write-before-check` in the server's. The code leaves each path at the step out of place:
`LockWrite` while the applier is still at `laowner.lock.entered`; the server's side of end-before-start at the early
`GroupEnd` (no group ends there), cub_master's side at the `ServerRecv` that follows it (the request on the connection
is not the model's); stop-before-dereg on both sides at the `ServerRecv` of the stop.

Items without a test: `ApplySlots.mutant-old-loop`, `-old-loop-lost`: the code's loop is the old one (H1,
CBRD-28704, develop's behavior): items come with that fix (orchestrator 12-12, Q2 A).
`HaGroup`'s cfgs (the design): no items; the code's model is `HaGroupImpl`, whose refinement of `HaGroup` TLC checks
(`Refines`), and its witnesses and mutants include HaGroup's outcomes and cub_master's mutants (orchestrator 12-12,
Q1 A).

## Fault table

CopyLogFd: a receiver that ends in any way closes its own descriptors (`ReceiverClose`); a server crash closes
everything. ApplyOwner and ApplySlots: an error return, an interrupt, the memory limit and a stop all end the group
(`GroupEnd`; `AppEnd` then `AppUnreg`); a crash of the server is `ServerCrash` (ApplyOwner) and an empty table
(ApplySlots: the table is memory). The rows below are HaGroup's.

| Fault | HaGroup |
|---|---|
| error return | a group that cannot start or ends in error: `GroupFails` (right after the start too); a refused start: `ServerRecv`'s ended answer |
| interrupt / query cancel | the stop request is an interrupt of the applier session; a group that does not answer it is the `Escalate` question |
| crash / kill -9 | `ServerCrash` at any step, `MasterCrash` at any step, messages in flight lost with the connection |
| lock timeout, deadlock victim | inside a group: ends the group, `GroupFails` |
| OOM | the memory limit of the applier (decision 32): `GroupFails`; no memory for a new group: the ended answer |
| spurious wakeup, conditional latch, concurrent DML, vacuum, checkpoint, nested statement | not applicable: the control plane holds no latch and waits on no condition |
| HA log apply | the groups are the HA log apply; what they do inside is the planned applier-gate module |

RecvStop: error return = `RecvFails` then `RecvClassifies` (a failed recv), `RecvErrors` (every other error of the
receiver), a failed connect (the group stays ended); interrupt = `StopRequest` at every point of the receiver
(before the recv, in it, between the recv and the write, after the peer died); crash of the peer's server =
`PeerDies` at any step, its return `PeerRevives`; crash of this server: the receiver, the applier and the flag are
gone together and the header keeps what was written (the next receiver's first write is `RecvWrites`). Lock
timeout, latch, OOM, spurious wakeup, concurrent DML, vacuum, checkpoint, nested statement: not applicable, the
receiver holds no lock or latch and the model has no condition wait (the applier's sleep ends by time or by its own
stop, both `ApplierWakes`). HA log apply: `ApplierApplies`. Stops and commits are bounded counters, the peer's
death and return are not bounded (two values); no fairness, both claims are safety.

Environment: user commands, failures and crashes are bounded counters with no fairness.

## Mutants

| cfg | Removes | Rejected by |
|---|---|---|
| `HaGroup.mutant-no-busy` | the server's refusal of a start while a group of that kind and peer exists | C1 `OneGroup` |
| `HaGroup.mutant-no-dead-on-close` | turning the server's receiver and applier entries dead when the server's connection closes | C2 `TruthfulEntry` |
| `HaGroup.mutant-no-stop-on-masgone` | stopping every group when the server loses cub_master | C3 `NoOrphanGroup` |
| `HaGroup.mutant-orphan-reports` | telling a group's end only on the connection it was started on | C3 `NoOrphanGroup` |
| `HaGroup.mutant-no-restart` | the restart rule (`Restart`) | C4 `Restarted`, C6 `Settles` |
| `HaGroup.mutant-no-escalation` | the last step of a deregistration (`Escalate = "none"`, no `FairStop`) | C5 `StopDone` |
| `HaGroup.mutant-quit-as-ended` | removing the entry of a group that ended for good (cub_master takes the notice as an ordinary end and starts the group again) | C7 `QuitRemoves` |
| `HaGroupImpl.mutant-no-busy` | the server's refusal of a start while a group of that kind and peer exists, with two entries naming one kind and peer (`Key <- KeyTwin`) | C1 `OneGroup` |
| `HaGroupImpl.mutant-stop-from-job` | sending the stop request in the section that deregisters the entry (the job sends it later) | R1 `Refines` |
| `HaGroupImpl.mutant-notice-while-stopping` | the silence of a server that stops its groups | R1 `Refines` |
| `HaGroupImpl.mutant-no-dead-on-close` | `hb_group_server_gone` turning the server's group entries dead (HaGroup's mutant on the implementation) | C2 through the mapping (`AbsTruthfulEntry`) |
| `HaGroupImpl.mutant-no-restart` | `hb_resource_job_proc_start` for a dead group's entry | C4 `Restarted`, C6 `Settles` (`LiveSpec`) |
| `HaGroupImpl.mutant-no-escalation` | the SIGKILL of `hb_resource_job_confirm_dereg` | C5 `StopDone` (`LiveSpec`) |
| `HaGroupImpl.mutant-quit-as-ended` | `hb_resource_receive_group_notice` removing the entry of a group that ended for good | C7 through the mapping (`AbsQuitRemoves`) |
| `ApplyOwner.mutant-no-mutex` | the server mutex around the record (what is left is the fcntl lock, which two threads of one process both get) | A1 `OneHolder` |
| `ApplyOwner.mutant-no-owner-check` | the refusal when the record names another peer | A2 `NoSteal` |
| `CopyLogFd.mutant-volume-cache` | the receiver's own descriptors (it mounts its copy log into the volume cache as today) | F1 `OwnLogOnly` |
| `RecvStop.mutant-no-check` | the stop check of `logwr_peer_lost` (the code before #702: a recv ended by the stop request's shutdown is a dead peer) | D1 `DeadOnlyWhenPeerDied` |
| `RecvStop.mutant-no-check-sleep` | the same | D2 `ApplierSleepsOnlyOnDeath` |
| `RecvStop.mutant-shutdown-first` | the order "flag, then shutdown" in one section of `css_ha_group_request_stop` (the socket is shut first, the flag set in a later section) | D1 `DeadOnlyWhenPeerDied` |
| `ApplySlots.mutant-old-loop` | looking for the client's own entry before taking an unregistered one (the loop as it is in the code today, H1) | S1 `PromoteAfterApply` |
| `ApplySlots.mutant-old-loop-lost` | the same | S2 `NoLostState` |
| `ApplySlots.mutant-end-before-unreg` | the order "session unregistered, then the group is gone" | S3 `NoStaleSlot` |

## Witnesses

`HaGroup.witness-restarted-after-fail`, `-restarted-after-crash`, `-stopped` (a stop that ended by itself),
`-refused` (a start refused because the group left by a lost cub_master still exists), `-escalated` (after the
last step the server is registered again and the entry is gone), `-collateral` (the last step for one group ended
another group of that server, which was started again: the price of `kill_server`).

`HaGroup.witness-quit` (cub_master read that a group ended for good). `HaGroupImpl.witness-quit`, `-refused`
(two entries of one kind and peer), `-escalated`, `-lost-notice` (a notice was queued when the server died),
`-restarted-after-loss` (the entry was started again all the same), `-restarted-after-shutdown` (the groups of a
server that stopped by itself ended silently and were started again in the next server), and HaGroup's outcomes on
the implementation for its path tests: `-restarted-after-fail`, `-restarted-after-crash`, `-stopped`, `-collateral`,
`-finished-settles` (the run of `HaGroupImpl.liveness` to an entry started again and registered).

`ApplyOwner.witness-handover` (the other peer's applier holds after the owner cleared its record), `-retaken`
(an applier holds again after its group ended with the record left), `-refused`. `ApplySlots.witness-waited` (the
server stays to-be-active while an applier is off), `-promoted-after-restart`. `CopyLogFd.witness-both-open`.

`RecvStop.witness-stopped-in-wait` (a receiver stopped in its recv ended with the header still "active" and the
peer alive), `-row-after-restart` (after a stop and a start every row is applied and the applier never slept),
`-dead-written` and `-applier-sleeps` (the peer died: the header says so and the applier sleeps),
`-stop-of-lost-peer` (a stop that meets a dead peer writes nothing: what a stopped copylogdb did),
`-active-after-dead` (the peer came back and the receiver's next write says "active" while the applier is still in
its sleep).

## Holes

**H1 (static only, no runtime reproduction yet; today's code, not made by this design).**
`server_support.c` `css_notify_ha_log_applier_state` tests each table entry in order for "this client's" and then
for "unregistered", so an unregistered entry in front of the client's own entry is taken. With two peers
(three HA nodes, `ha_Server_num_of_hosts` = 2), `ApplySlots.mutant-old-loop` (10 steps):
1. the appliers of p1 and p2 start; p1 says working (entry 1), p2 says done (entry 2);
2. p1's applier ends and unregisters: entry 1 is unregistered;
3. p2 says working: the loop stops at entry 1 (unregistered) and writes p2 there; entry 2 still says p2 done;
4. p2 says done: entry 1 is p2 done too; every entry is done;
5. cub_master asks the server to become active: `css_check_ha_log_applier_done` is true, the server is active
   with no applier for p1 running.
`ApplySlots.mutant-old-loop-lost`: after step 3, p1's new applier finds no entry of its own, no unregistered
entry and a full table, so its notice is dropped and never repeated (`la_change_state` tells a state once).
The design's loop looks for the client's own entry first (`ApplySlots.cfg` passes). H1 is today's code on a path
this design does not change, so it is out of U3's scope: [its own issue](https://github.com/xmilex-git/workspace/issues/691)
reproduces it on a develop build first. S1–S3 of this model assume the fixed loop; with today's loop they fail as
the two mutant cfgs show, whether or not U3 is applied.

H2 (fixed by #702, 2026-12-10): `RecvStop.mutant-no-check` is the code before the fix. TLC's counterexample
(`StopRequest`, `RecvFails`, `RecvClassifies` with "dead", `ApplierSeesDead`) is what the build did: unit build of
`4b422ac8dc` (ws-697's tests on `d5d97d3225`), `test_fold_ha_receiver*` 4 items `--repeat until-fail:3` all
TIMEOUT; the slave's `hadb@hanode1_copylogdb.err` has `ERROR CODE = -199` at `log_writer.c:1889` at the stop, its
applier log "change the state of HA server (hadb@hanode1) from 'active' to 'dead'" and "change log apply state from
'working' to 'done'", and gdb shows the applier thread in `la_unlock_dbname` → `css_ha_group_sleep (60000)`.
Intermittent: when the new receiver's first write comes before the applier reads the header, the applier never sees
"dead". With the fix the items pass (`## Result`).

## Dead expressions

| Expression | Why TLC never evaluates it |
|---|---|
| HaGroup.tla:165, HaGroup.tla:166, HaGroup.tla:167, HaGroup.tla:168, HaGroup.tla:169, HaGroup.tla:170, HaGroup.tla:171 | `MasterEscalate`: `HaGroup.liveness-stop-assumed` is the option without it |
| HaGroup.tla:175, HaGroup.tla:176, HaGroup.tla:177, HaGroup.tla:178, HaGroup.tla:179, HaGroup.tla:180, HaGroup.tla:181, HaGroup.tla:185, HaGroup.tla:186 | `MasterCrash`, `MasterStart`: the liveness cfgs have no cub_master crash (a group left by it refuses starts for an unbounded time, so the restart loop has no bound) |
| HaGroup.tla:204, HaGroup.tla:205, HaGroup.tla:206 | the refusal of a start: reached only after a cub_master crash (`HaGroup.witness-refused`) |
| HaGroup.tla:246, HaGroup.tla:247, HaGroup.tla:248, HaGroup.tla:249 | `ServerSeesMasterGone`: same |
| HaGroupImpl.tla:162, HaGroupImpl.tla:163 | `StopJob`: the deregistration job of `HaGroupImpl.mutant-stop-from-job` only |
| HaGroupImpl.tla:249, HaGroupImpl.tla:250, HaGroupImpl.tla:251 | the refusal of a start: reached only when two entries name one kind and peer (`Key <- KeyTwin`, `HaGroupImpl.witness-refused`: a hand-run tool beside cub_master's own, with other args). With one entry per kind and peer the server has no group left when a start arrives, because it does not outlive its cub_master (`master_connector.cpp` `connector::disconnect`: `m_stop = true` when HA is on) |
| HaGroupImpl.tla:216, HaGroupImpl.tla:217, HaGroupImpl.tla:218, HaGroupImpl.tla:219, HaGroupImpl.tla:220, HaGroupImpl.tla:221, HaGroupImpl.tla:222, HaGroupImpl.tla:226, HaGroupImpl.tla:227, HaGroupImpl.tla:309, HaGroupImpl.tla:310, HaGroupImpl.tla:311 | `MasterCrash`, `MasterStart`, `ServerSeesMasterGone` in `HaGroupImpl.liveness`: no cub_master crash there, as in `HaGroup.liveness` (a lost cub_master leaves no bound on the restarts) |
| RecvStop.tla:64, RecvStop.tla:65, RecvStop.tla:66, RecvStop.tla:75, RecvStop.tla:76 | the two sections of `RecvStop.mutant-shutdown-first` only (`StopRequest`'s first branch, `StopFlagLate`) |
| ApplyOwner.tla:46, ApplyOwner.tla:73 | the branch of `ApplyOwner.mutant-no-mutex` only |
| ApplySlots.tla:61, ApplySlots.tla:62, ApplySlots.tla:64, ApplySlots.tla:65, ApplySlots.tla:66, ApplySlots.tla:76, ApplySlots.tla:77, ApplySlots.tla:99, ApplySlots.tla:113, ApplySlots.tla:115 | `LateUnreg` and the `Put`/`Promote` it expands, and the mutant branch of `AppEnd`: `ApplySlots.mutant-end-before-unreg` only |

## Bounds

`HaGroup.cfg`: 2 groups, 3 generations, 1 failure, 1 server crash, 1 cub_master crash, 2 user commands. `IndInv` (`HaGroupInd`, Apalache): 2 groups, the same budgets; at most stop, start, stop in flight to the server and started, ended to cub_master per group, which `SrvShape` and `MasShape` state and the check proves.
`HaGroup.scale-1`: 4 generations, 2 failures, 3 user commands. Liveness: 1 group, 6 generations, no cub_master
crash.
`HaGroupImpl.cfg`: the budgets of `HaGroup.cfg` and 1 stop of the server by itself; `HaGroupImpl.scale-1`: 4
generations, 3 user commands. Its safety is checked inside these bounds and through the mapping, whose target's
`IndInv` Apalache checks; `HaGroupImpl` has no inductive invariant of its own (its queue is a sequence of records
over all groups, which the mapping projects with a recursive operator Apalache does not take).
`ApplyOwner.cfg`: 2 peers, 2 ends (a group's or the server's); scale: 3 peers, 3 ends. `ApplySlots.cfg`: 2 peers,
2 incarnations each; scale: 3 peers.

`RecvStop.cfg`: 1 receiver, 1 applier, 1 peer, 2 stops, 2 rows; scale: 3 stops, 3 rows. `IndInv` (Apalache):
stops and rows over 1..3, one receiver and one applier (a server runs one of each per peer, and nothing of the
model is shared between peers). The model has no time: D2 says the applier does not enter the 60 seconds, not that
a row arrives within 40; `test_fold_ha_receiver*` measure that.

## ApplyWorkers — the sessions of one applier ([#748](https://github.com/xmilex-git/workspace/issues/748))

develop's `applylogdb` applies in parallel since CBRD-27508 (`131a88c301`): a coordinator, `ha_apply_worker_count`
workers and an apply info thread, each on a client connection of its own (`db_restart_sub`). In the fold each of
those threads is a thread of the server with a session of its own (ADR 0083 decision 85). `ApplyWorkers` models
the sessions of one applier and the group's stop; it extends no other module of this directory (the group's
table and cub_master are `HaGroupImpl`'s, the owner record `ApplyOwner`'s).

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| W1 | `StoredApplied` | safety | The position stored in `_db_ha_apply_info` never passes a task whose changes are not all committed. | `log_applier_coordinator.cpp` `la_coordinator_collect_and_retire` (a result with an error is never retired), `log_applier.c` `la_coordinator_commit_apply_info` (stores `committed_lsa`, which only a retire moves); decision 53 (no store after a stop) |
| W2 | `EndAfterSessions` | safety | The group ends only after every session of its applier ended. | ADR 0083 decision 42; `log_applier.c` `la_shutdown` → `la_stop_apply_workers` (joins every worker and the apply info thread, each of which ends its session first) |
| W3 | `StopEnds` | liveness | A stopped applier ends, whatever its sessions wait for. | ADR 0083 decision 33; `server_support.c` `css_ha_group_request_stop` (every transaction in `tran_indexes`), `css_ha_group_add_tran_index` (a session that registers after the stop is interrupted at once) |
| W4 | `TaskAtomic` | safety | A task commits all its items or none. | `log_applier.c` `la_apply_repl_log`: an item the stop interrupted (`ER_INTERRUPTED` with the stop) fails the task instead of being skipped as a failed item; the applied-tx marker (`LA_APPLIED_TX_MARKER_NAME`) commits with the task, so a restart would never apply a skipped item |

### Refinement map — ApplyWorkers (fork `cas-fold-v2`, #748)

| Model | Code | One step because |
|---|---|---|
| `Begin(s)` | `log_applier_worker.cpp` `la_worker_start_session` → `log_applier.c` `la_run_session_begin` → `driver_session.cpp` `internal_session_begin`; a failure is `la_worker_startup_failed` (the session ends, `sess` "closed") | the session is the thread's own until `Register` |
| `Register(s)` | `server_support.c` `css_ha_group_add_tran_index` | one section of `group->mutex`; the interrupt of a late session is the next step of the same thread, before it takes a task |
| `StopRequest` | `css_ha_group_request_stop` | the flag and the copy of `tran_indexes` in one section of `group->mutex`; the interrupts follow outside it, which `Register`'s check makes harmless |
| `Take`, `Apply`, `LockWait`, `Wake` | `log_applier_worker.cpp` `la_worker_run`, `la_task_queue_pop_many`; `log_applier.c` `la_worker_run_task`, `la_apply_repl_log` | a task is one transaction of the worker's session (a batch of tasks is several `Apply` steps whose failure rolls the batch back, as `Apply` "failed" does) |
| `Retire` | `la_coordinator_collect_and_retire` | in commit order on the coordinator's thread |
| `Store(s)` | `la_apply_info_thread_main` → `la_apply_info_store`; `la_coordinator_commit_apply_info` (not after a stop) | one transaction of the storing session |
| `CoordSeesStop`, `Close`, `CoordClose` | `la_need_shutdown_ref`, `la_stop_apply_workers`, `la_run_session_end`; the coordinator's session ends in `internal_session_run` after `la_apply_log_file` returned | — |
| `GroupEnd` | `server_support.c` `css_ha_group_thread` (out of the table, then the notice) | `HaGroupImpl`'s `GroupFails` / `GroupStopped` |

Mutants: `add_no_check` (`css_ha_group_add_tran_index` without the check of the flag: a worker registered after
the stop waits for a lock for good, W3), `coordinator_only` (the stop interrupts only the coordinator's
transaction, as `css_ha_group_set_tran_index` did before #748: W3), `skip_interrupted` (develop's branch for an item
error, which skips the item and commits the task: W4), `end_before_join` (W2). Witnesses: a worker in a lock wait
interrupted by the stop and the group still ending (`witness-stopped-in-wait`), a worker that registers after the
stop (`witness-late-register`), a stored position (`witness-stored`).

## Result

Verified model of the implementation at fork `cas-fold-v2` `26f2e65d2c` (2026-12-08): the design spec, the
implementation spec that refines it, and recorded runs of the instrumented build accepted by the specs.

- `tools/tla/tla-check docs/tla/CBRD-27430-U3` prints `RESULT: OK`, run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-U3-20261208-151128-1077799`, 109 cfgs (53 of models, 56 of traces).
- TLC, distinct states and depth: `HaGroup.cfg` 7399 / 27, `HaGroup.scale-1` 139226 / 38, `HaGroup.liveness`
  1107 / 27, `HaGroupImpl.cfg` 74299 / 37 (with the refinement `Refines` to `HaGroup`), `HaGroupImpl.scale-1`
  425685 / 42, `ApplyOwner.cfg` 764 / 26, `ApplySlots.cfg` 4640 / 18, `ApplySlots.scale-1` 446640 / 26,
  `CopyLogFd.cfg` 4 / 3. Every mutant cfg is rejected by the property its row names; every witness is reached.
- Apalache, `IndInv` inductive: `HaGroupInd.apalache-indinv` (200 s), `ApplyOwner.apalache-indinv`,
  `ApplySlots.apalache-indinv`, `CopyLogFd.apalache-indinv`. Role sets are fixed (2 groups, 2 peers). Liveness
  (C4–C6) holds inside TLC's bounds only, without a cub_master crash. `HaGroupImpl` has no inductive invariant
  of its own (`## Bounds`).
- Trace validation: 50 recorded runs of the instrumented build of `26f2e65d2c` (libcubrid `01a6764cca54`)
  accepted, 6 corrupted runs refused (`## Trace validation`).
- Gate of the code (`tools/fold-v2/harness/u3/gate.sh`): optdebug libcubrid `cf946c233d27`, release
  `a18087a32e12`.
- TLAPS 요청 없음.
- Spec sha256: `HaGroup.tla` 5dacd23ddb222acd9dbb0e204e19bcff369e85624ee9aa26a53a69663c6c5b39, `HaGroupInd.tla` 
  5df73c6a81b0f7c236841dc395744c4bc4faa350b87c3a8ea769c790aca96a6d, `HaGroupImpl.tla` 
  41726092355a4329a6762342abe10fe35700d1702e904f946be17f97747ff5c9, `ApplyOwner.tla` 
  bb2e87b5a5a49cb76ea0ec323cf091fbba17302926b833872ab46d6b03573bd1, `ApplySlots.tla` 
  1d2bf96b0f91a516bb203de308225d745800a5d495fd0fcc8148df38b8c47ef1, `CopyLogFd.tla` 
  149ea4806798b771b2151c378813ea330d0423f46b06c9ccc4ceed20dcd2ab1c, `HaGroupImplTrace.tla` 
  c9c4f626d4dd464828339b1bb93e84db6285c0bc8a0c0846026bf193bcefd3c8, `ApplyOwnerTrace.tla` 
  aac0a059d04d02ea7bf937383a681f54038d88d7604e5dad61133b2410e04bdb, `ApplySlotsTrace.tla` 
  768b26fb97ffc96770bc85e72f74087a600ef969a419005b4bea31b776989b80, `CopyLogFdTrace.tla` 
  9e7f005a05fbc1dea7ed47f6e51aa59e18f09e0548465e89e912352ee76743f6.
- `RecvStop` (2026-12-10, [#702](https://github.com/xmilex-git/workspace/issues/702), code at `d5d97d3225` plus
  the fix, fork commit `98696ce404`): `tools/tla/tla-check --only 'RecvStop*' docs/tla/CBRD-27430-U3` 19 cfgs, 0
  failed (`RESULT: PARTIAL`, the record of a module added after the whole-directory run above; no other module
  extends it), run dir `.git_ignored_dir/scratch/tla/CBRD-27430-U3-20261210-171442-1003898`. TLC, distinct states
  and depth: `RecvStop.cfg` 4020 / 30, `RecvStop.scale-1` 11360 / 35; 3 mutant cfgs rejected by D1 or D2, 6
  witnesses reached; `RecvStop.apalache-indinv` passes (stops and rows over 1..3, `Errors` both values); 5 recorded
  runs accepted and 2 corrupted runs refused (instrumented unit build libcubrid `6dd499653a8d`). TLAPS 요청 없음.
  Unit build of the fix: libcubrid `b7a3b1ff01f9`. Path tests (fork branch `wip/702-unit`, `acaea7e5c6` and
  `081665e36f`, handed to #697): `ctest -L CBRD-27430-U3` 34 of 34 items, `tools/tla/mutant-paths` `RESULT: OK`
  (3 mutant paths, each followed to its end on its own mutant build and left on the fixed one).
  Gate of the code (`tools/fold-v2/harness/r702/gate.sh`, fork `cas-fold-v2` `98696ce404`, optdebug libcubrid
  `aa87076ce54a`, release `c332e05156b6`): the HA gate `u3/gate.sh` 0 (3 lanes, no line outside the expected
  diffs); the chain's one run had two failures in its optdebug lane (b2 case 2, b5 case 7: broker session checks
  of servers without HA), and the same installs passed `r702/rerun-b2b4.sh` (b2, b4, b5 in 3 lanes). Spec sha256: `RecvStop.tla` f1a70d79f5ce9448be1fa7cf01ef79f18d3cc78f8baee0eaf4798cf9ed9ace28,
  `RecvStopTrace.tla` 12c0dd3dc64e4f4df2556c67c883e072443c643f50f4df3fd6926123a2aa8c70.
- Path tests ([#708](https://github.com/xmilex-git/workspace/issues/708), 2026-12-12, `## Path tests — HaGroupImpl,
  ApplyOwner, ApplySlots, CopyLogFd`): `tools/tla/tla-check docs/tla/CBRD-27430-U3` `RESULT: OK`, 138 cfgs, run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-U3-20261212-200211-3526152`, after HaGroupImpl gained HaGroup's outcomes,
  liveness and cub_master's mutants (workspace `d72aa10b`) and its UserStart, Restart and MasterEscalate were fitted
  to the code (`4322358a`). TLC, distinct states and depth: `HaGroupImpl.cfg` 74299 / 37, `HaGroupImpl.scale-1`
  421017 / 42, `HaGroupImpl.liveness` 7136 / 33. `tools/tla/mutant-paths` with the fixed tool (workspace `b4c94eb1`):
  every mutant item fails on its own build and passes without it — CopyLogFd 1, ApplyOwner 2, ApplySlots 1,
  HaGroupImpl's server side 2, its cub_master side 5, RecvStop 3. `HaGroupImpl.tla` sha256 7b42b9dd52aa8c66c19e892ec26229fd4fbb1acaa7fc79b89b6d04db09f416a7. TLAPS 요청 없음.
- `ApplyWorkers` ([#748](https://github.com/xmilex-git/workspace/issues/748), 2026-12-18, develop `6951d57c28`
  merged into fork `cas-fold-v2`): `tools/tla/tla-check docs/tla/CBRD-27430-U3 --final` `RESULT: OK`, 148 cfgs,
  run dir `.git_ignored_dir/scratch/tla/CBRD-27430-U3-20261218-063252-2728590`. TLC, distinct states and depth:
  `ApplyWorkers.cfg` 5805 / 21 (W1–W4 with `StopEnds` under `LiveSpec`), `ApplyWorkers.scale-1` 295094 / 27 (three
  workers, three tasks); the 4 mutant cfgs rejected (`add_no_check` and `coordinator_only` by `StopEnds`,
  `skip_interrupted` by `TaskAtomic`, `end_before_join` by `EndAfterSessions`), 3 witnesses reached,
  `ApplyWorkers.apalache-indinv` passes. The path tests of the module are the `unit_tests/fold` HA items with four
  workers (`test_fold_ha_*_w4`: a stop, a hand start and the death of the slave server with every worker in a
  session) and the memory limit items (`test_fold_ha_applierrestartsaftermemorylimit_w1`, `_w4`). `ApplyWorkers.tla`
  sha256 8f64e801ebd0faf4e7ad044d5a9881c22f6c8c73ecd5ce0b91a53b18a57f3eb4. TLAPS 요청 없음.
- Not covered: what a receiver and an applier do with the log itself (`logwr_*`, `la_*` are moved as they are);
  the peer server's side of the receiver's session (`xlogwr_get_log_pages` and the log flush thread, unchanged;
  its session form belongs to [the remote adoption ticket](https://github.com/xmilex-git/workspace/issues/682));
  H1, which is [its own issue](https://github.com/xmilex-git/workspace/issues/691).
- `HaLocalGroup` (`cbrd_27749-1`, 2026-12-19): non-HA local thread groups (`ha_mode=off`) in single-threaded
  `cub_master` (`hb_Local_groups`). `tools/tla/tla-check --final --only 'HaLocalGroup*' docs/tla/CBRD-27430-U3`:
  **`RESULT: PARTIAL (0 failed)`**, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-U3-20261219-195423-1999277`.
  `HaLocalGroup.cfg`: 335/148 states, depth 17 (1 s); `HaLocalGroup.scale-2.cfg`: 9669/2720 states, depth 22 (1 s);
  3 mutants rejected (`keep_on_ended` by `TruthfulRegistered`, `no_cleanup_on_gone` by `CleanAfterServerGone`,
  `overwrite_dereg` by `NoDeregResurrected`); 3 witnesses reached (`witness-full-cycle`, `witness-server-gone`,
  `witness-stop-before-started`). `HaLocalGroup.tla` sha256
  `26bebd782d52c50bc71391b4d1d48319199037ec3b3ee52d564d23ffdb9a9075`. TLAPS 요청 없음.
