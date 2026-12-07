# CBRD-27430 U3 — HA thread groups inside the server

Map ticket [U3 — HA 데몬(copylogdb·applylogdb)과 applyinfo 를 서버 안으로](https://github.com/xmilex-git/workspace/issues/669).
The copylogdb and applylogdb processes become thread groups of the node's cub_server (ADR 0083 decisions 11, 12,
31–41). This directory is the design's ledger (grill-with-tla): the design is not implemented, and its
implementation waits for [the remote adoption path](https://github.com/xmilex-git/workspace/issues/682).

trace-exempt: design spec verified before its implementation (grill-with-tla); the implementation spec and its recorded runs (replication delay, promotion, applier restart: the ticket's resolution condition) are added when U3 is implemented

Modules: `HaGroup` (the control plane: cub_master's process entries, the server's thread groups, the connection
between them), `ApplyOwner` (which applier may apply to the database), `ApplySlots` (the server's table of
applier states and the promotion it gates), `CopyLogFd` (the receiver's copy-log descriptor).

Code read at fork `cas-fold-v2` worktree head `f40f72bd8e` (the HA sources are the ones of `2702fd0e00`).

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `OneGroup` | safety | A server never runs two thread groups of one kind for one peer. | `log_applier.c` `la_check_duplicated` (two appliers on one copy-log path are refused); `util_service.c` `us_hb_copylogdb_start` (`ha_is_registered` skips a start that is already registered); ADR 0083 decision 40 |
| C2 | `TruthfulEntry` | safety | An entry cub_master shows as registered has its thread group in the server it is connected to, or the notice of that group's end is on its way. | ADR 0083 decision 12 ("status의 항목은 남고"); `master_heartbeat.c` `hb_cleanup_conn_and_start_process` ("Process failure detected": a process that ended leaves the registered state) |
| C3 | `NoOrphanGroup` | safety | A thread group that was not told to stop belongs to an entry of the cub_master its server is registered with. | `master_heartbeat.c` `hb_resource_job_confirm_dereg` (a deregistered process is gone before its entry is removed); `heartbeat.c` (a process that loses cub_master shuts itself down, `hb_Proc_shutdown`) |
| C4 | `Restarted` | liveness | An entry whose group ended by itself (an error, the memory limit, the death of the server) does not stay dead: the group is started again. | ADR 0083 decision 12 ("에러로 끝난 수신기·적용기는 … 지금 프로세스를 다시 띄우던 규칙으로 다시 시작"); `master_heartbeat.c` `hb_resource_job_proc_start` |
| C5 | `StopDone` | liveness | A deregistered entry goes away, whatever its threads do. | user 2026-12-08, ADR 0083 decision 33: the SIGKILL of `hb_resource_job_confirm_dereg` gave "반드시 끝나고 cub_master가 다시 시작할 수 있는 상태"; after the confirm retries cub_master kills the server |
| C6 | `Settles` | liveness | After the last user command, failure and crash, every entry is either gone or registered. | C4 and C5 together, ADR 0083 decision 41 |

| A1 | `OneHolder` | safety | Two log appliers never hold the database at once. | `log_applier.c` `la_lock_dbname` before a committed transaction is applied; `file_io.c` `fileio_lock_la_dbname` (`fileio_lock_file_write` on `$CUBRID/var/APPLYLOGDB/<db>`) |
| A2 | `NoSteal` | safety | An applier never takes the database while the owner record names another peer's copy-log path, whether that peer's applier runs or not. | `fileio_lock_la_dbname`: a record with another `log_path` is `ER_IO_MOUNT_LOCKED` before the lock is tried; the record is cleared only by its owner (`fileio_unlock_la_dbname`, `clear_owner`) |
| S1 | `PromoteAfterApply` | safety | The server becomes active only when every peer has a registered applier session whose last word is done. | `server_support.c` `css_check_ha_log_applier_done` ("check all log appliers have done"), called from `css_change_ha_server_state` and `css_notify_ha_log_applier_state` |
| S2 | `NoLostState` | safety | What a running applier last told the server is in the table. | `log_applier.c` `la_change_state`: `la_Info.apply_state` is set only after `boot_notify_ha_log_applier_state` returned no error, and a state is told once |
| S3 | `NoStaleSlot` | safety | A table entry that is not unregistered is the last word of a live applier session, one entry per applier. | `boot_sr.c` (`xboot_unregister_client` and the connection-close path): an applier that leaves is told as `HA_LOG_APPLIER_STATE_UNREGISTERED` |
| F1 | `OwnLogOnly` | safety | The server's lookup of its own active log by volume number is never answered with a copy log. | `file_io.c` `fileio_cache`, `fileio_get_volume_descriptor` (a system volume is found by its number in a list); `log_writer.c` `logwr_initialize`, `logwr_writev_append_pages` (the copy log is mounted and formatted as `LOG_DBLOG_ACTIVE_VOLID`); ADR 0083 decision 40 |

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
| receiver: cannot reach the peer | `util_cs.c` `copylogdb`: `sleep` 1 s to 30 s, then retry | no | timed wait |
| receiver: TDE key not loaded yet | `logwr_writev_append_pages`: `sleep (1)`, a bounded number of retries | bounded | unchanged |
| receiver: write and sync of the copy log | `fileio_write`, `fileio_synchronize` | ends by itself | unchanged |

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
| `ApplyOwner.mutant-no-mutex` | the server mutex around the record (what is left is the fcntl lock, which two threads of one process both get) | A1 `OneHolder` |
| `ApplyOwner.mutant-no-owner-check` | the refusal when the record names another peer | A2 `NoSteal` |
| `CopyLogFd.mutant-volume-cache` | the receiver's own descriptors (it mounts its copy log into the volume cache as today) | F1 `OwnLogOnly` |
| `ApplySlots.mutant-old-loop` | looking for the client's own entry before taking an unregistered one (the loop as it is in the code today, H1) | S1 `PromoteAfterApply` |
| `ApplySlots.mutant-old-loop-lost` | the same | S2 `NoLostState` |
| `ApplySlots.mutant-end-before-unreg` | the order "session unregistered, then the group is gone" | S3 `NoStaleSlot` |

## Witnesses

`HaGroup.witness-restarted-after-fail`, `-restarted-after-crash`, `-stopped` (a stop that ended by itself),
`-refused` (a start refused because the group left by a lost cub_master still exists), `-escalated` (after the
last step the server is registered again and the entry is gone), `-collateral` (the last step for one group ended
another group of that server, which was started again: the price of `kill_server`).

`ApplyOwner.witness-handover` (the other peer's applier holds after the owner cleared its record), `-retaken`
(an applier holds again after its group ended with the record left), `-refused`. `ApplySlots.witness-waited` (the
server stays to-be-active while an applier is off), `-promoted-after-restart`. `CopyLogFd.witness-both-open`.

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

## Dead expressions

| Expression | Why TLC never evaluates it |
|---|---|
| HaGroup.tla:152, HaGroup.tla:153, HaGroup.tla:154, HaGroup.tla:155, HaGroup.tla:156, HaGroup.tla:157, HaGroup.tla:158 | `MasterEscalate`: `HaGroup.liveness-stop-assumed` is the option without it |
| HaGroup.tla:162, HaGroup.tla:163, HaGroup.tla:164, HaGroup.tla:165, HaGroup.tla:166, HaGroup.tla:167, HaGroup.tla:168, HaGroup.tla:172, HaGroup.tla:173 | `MasterCrash`, `MasterStart`: the liveness cfgs have no cub_master crash (a group left by it refuses starts for an unbounded time, so the restart loop has no bound) |
| HaGroup.tla:191, HaGroup.tla:192, HaGroup.tla:193 | the refusal of a start: reached only after a cub_master crash (`HaGroup.witness-refused`) |
| HaGroup.tla:221, HaGroup.tla:222, HaGroup.tla:223, HaGroup.tla:224 | `ServerSeesMasterGone`: same |
| ApplyOwner.tla:46, ApplyOwner.tla:73 | the branch of `ApplyOwner.mutant-no-mutex` only |
| ApplySlots.tla:61, ApplySlots.tla:62, ApplySlots.tla:64, ApplySlots.tla:65, ApplySlots.tla:66, ApplySlots.tla:76, ApplySlots.tla:77, ApplySlots.tla:99, ApplySlots.tla:113, ApplySlots.tla:115 | `LateUnreg` and the `Put`/`Promote` it expands, and the mutant branch of `AppEnd`: `ApplySlots.mutant-end-before-unreg` only |

## Bounds

`HaGroup.cfg`: 2 groups, 3 generations, 1 failure, 1 server crash, 1 cub_master crash, 2 user commands. `IndInv` (`HaGroupInd`, Apalache): 2 groups, the same budgets; at most stop, start, stop in flight to the server and started, ended to cub_master per group, which `SrvShape` and `MasShape` state and the check proves.
`HaGroup.scale-1`: 4 generations, 2 failures, 3 user commands. Liveness: 1 group, 6 generations, no cub_master
crash.
`ApplyOwner.cfg`: 2 peers, 2 ends (a group's or the server's); scale: 3 peers, 3 ends. `ApplySlots.cfg`: 2 peers,
2 incarnations each; scale: 3 peers.

## Result

Design spec verified (2026-12-08); there is no implementation yet, so this is the abstract spec the
implementation spec must refine (cubrid-tla step 9), not a verification of code.

- `tools/tla/tla-check docs/tla/CBRD-27430-U3` prints `RESULT: OK`, run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-U3-20261208-005553-1135414`, 40 cfgs.
- TLC, distinct states and depth: `HaGroup.cfg` 4959 / 27, `HaGroup.scale-1` 66632 / 38, `HaGroup.usegen`
  66632 / 38, `HaGroup.liveness` 665 / 27, `ApplyOwner.cfg` 764 / 26, `ApplySlots.cfg` 4640 / 18,
  `ApplySlots.scale-1` 446640 / 26, `CopyLogFd.cfg` 4 / 3. Every mutant cfg is rejected by the property its row
  names; every witness is reached.
- Apalache, `IndInv` inductive: `HaGroupInd.apalache-indinv` (71 s), `ApplyOwner.apalache-indinv`,
  `ApplySlots.apalache-indinv`, `CopyLogFd.apalache-indinv`. Role sets are fixed (2 groups, 2 peers). Liveness
  (C4–C6) holds inside TLC's bounds only, without a cub_master crash.
- TLAPS 요청 없음. Trace validation: exempt (`trace-exempt` above).
- Spec sha256: `HaGroup.tla` 03aacb8fefd943ebcb19e0490f5c26a29683930469e41d1cf799e0fe1f6a7518, `HaGroupInd.tla`
  09af7e72337ccf08d3465db9b5c7d4f36fbeebf2e360db2a006672498fa6abab, `ApplyOwner.tla`
  bb2e87b5a5a49cb76ea0ec323cf091fbba17302926b833872ab46d6b03573bd1, `ApplySlots.tla`
  1d2bf96b0f91a516bb203de308225d745800a5d495fd0fcc8148df38b8c47ef1, `CopyLogFd.tla`
  149ea4806798b771b2151c378813ea330d0423f46b06c9ccc4ceed20dcd2ab1c.
- Not covered: what a receiver and an applier do with the log itself (`logwr_*`, `la_*` are moved as they are);
  the peer server's side of the receiver's session (`xlogwr_get_log_pages` and the log flush thread, unchanged;
  its session form belongs to [the remote adoption ticket](https://github.com/xmilex-git/workspace/issues/682));
  H1, which is [its own issue](https://github.com/xmilex-git/workspace/issues/691).
