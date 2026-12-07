# CBRD-27430 U3 — HA thread groups inside the server

Map ticket [U3 — HA 데몬(copylogdb·applylogdb)과 applyinfo 를 서버 안으로](https://github.com/xmilex-git/workspace/issues/669).
The copylogdb and applylogdb processes become thread groups of the node's cub_server (ADR 0083 decisions 11, 12,
31–41). This directory is the design's ledger (grill-with-tla): the design is not implemented, and its
implementation waits for [the remote adoption path](https://github.com/xmilex-git/workspace/issues/682).

trace-exempt: design spec verified before its implementation (grill-with-tla); the implementation spec and its recorded runs (replication delay, promotion, applier restart: the ticket's resolution condition) are added when U3 is implemented

Modules: `HaGroup` (the control plane: cub_master's process entries, the server's thread groups, the connection
between them). Planned, not written: the applier gate (promotion waits for every applier; one applier applies at
a time) and the receiver's copy-log descriptor.

Code read at fork `cas-fold-v2` worktree head `f40f72bd8e` (the HA sources are the ones of `2702fd0e00`).

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `OneGroup` | safety | A server never runs two thread groups of one kind for one peer. | `log_applier.c` `la_check_duplicated` (two appliers on one copy-log path are refused); `util_service.c` `us_hb_copylogdb_start` (`ha_is_registered` skips a start that is already registered); ADR 0083 decision 40 |
| C2 | `TruthfulEntry` | safety | An entry cub_master shows as registered has its thread group in the server it is connected to, or the notice of that group's end is on its way. | ADR 0083 decision 12 ("status의 항목은 남고"); `master_heartbeat.c` `hb_cleanup_conn_and_start_process` ("Process failure detected": a process that ended leaves the registered state) |
| C3 | `NoOrphanGroup` | safety | A thread group that was not told to stop belongs to an entry of the cub_master its server is registered with. | `master_heartbeat.c` `hb_resource_job_confirm_dereg` (a deregistered process is gone before its entry is removed); `heartbeat.c` (a process that loses cub_master shuts itself down, `hb_Proc_shutdown`) |
| C4 | `Restarted` | liveness | An entry whose group ended by itself (an error, the memory limit, the death of the server) does not stay dead: the group is started again. | ADR 0083 decision 12 ("에러로 끝난 수신기·적용기는 … 지금 프로세스를 다시 띄우던 규칙으로 다시 시작"); `master_heartbeat.c` `hb_resource_job_proc_start` |
| C5 | `StopDone` | liveness | A deregistered entry goes away, whatever its threads do. | user 2026-12-08 (the SIGKILL of `hb_resource_job_confirm_dereg` gave "반드시 끝나고 cub_master가 다시 시작할 수 있는 상태"); the last step is an open question (ADR 0083 decision 33) |
| C6 | `Settles` | liveness | After the last user command, failure and crash, every entry is either gone or registered. | C4 and C5 together, ADR 0083 decision 41 |

Fairness C4–C6 need (`Fairness`): cub_master's resource jobs run (`Restart`, `MasterRecv`,
`MasterSeesServerGone`, `MasterStart`), the server reads its requests and registers (`ServerRecv`,
`ServerRegister`, `ServerSeesMasterGone`, `ServerStart`). No fairness on a group's own end: that is the open
question, and the two liveness cfgs are its two answers (`FairEscalate`: cub_master's confirm job runs and kills
the server; `FairStop`: a group told to stop ends).

## Open decisions (constants)

| Constant | Options | State |
|---|---|---|
| `Escalate` | `kill_server` (cub_master sends SIGKILL to the server after the confirm retries), `none` | asked 2026-12-08; `HaGroup.liveness` passes with `kill_server` and no assumption on the threads, `HaGroup.mutant-no-escalation` fails `StopDone` with `none`, `HaGroup.liveness-stop-assumed` passes with `none` only under `FairStop` |
| `GenReset` | a restarted cub_master numbers generations from 1 again, or not | settled by TLC: both pass (`HaGroup.cfg`, `HaGroup.genkeep.cfg`), and generation numbers are not needed at all (`HaGroup.nogen-master`, `HaGroup.nogen-server` pass at the scale bound). The design carries no generation number; `entGen` and the `n` of a message stay in the model as ghosts the properties read |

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
| `link`, `toSrv`, `toMas` | the connection the server registered on (`master_connector.cpp`; `SERVER_CHANGE_HA_MODE`, `SERVER_GET_EOF` go over it) | new request and notice kinds on it | a TCP stream: in order, lost together when either end closes |
| `ServerRegister` | `master_connector.cpp` (`SERVER_REGISTER_HA_PROCESS`) | unchanged; `sConn` is a count of it kept by the server | — |
| `ServerRecv` start | — (new) | the server starts the group's threads unless a group of that kind and peer exists, and answers started or ended | one section of the server's group table mutex |
| `ServerRecv` stop | `log_applier.c` `la_shutdown_by_signal`, `log_writer.c` `logwr_shutdown_by_signal` (SIGTERM handlers) | shutdown flag, interrupt of the applier session's transaction, shutdown of the receiver's socket | one section of the same mutex |
| `GroupFails`, `GroupStopped` | the process exits (`util_cs.c` `copylogdb`, `applylogdb`: return) | the group's last thread removes it from the table and the server sends ended, only on the connection the group was started on | one section of the same mutex |
| `ServerSeesMasterGone` | `heartbeat.c` `hb_Proc_shutdown` ("Disconnected with the cub_master and will shut itself down") | the server tells every group to stop | one section |
| `ServerCrash`, `ServerStart` | the process | every group is gone with it | — |

## Fault table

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

Not mutants (they pass, so the guard is not needed): `HaGroup.nogen-master`, `HaGroup.nogen-server` — the
comparison of a generation number at cub_master and at the server.

## Witnesses

`HaGroup.witness-restarted-after-fail`, `-restarted-after-crash`, `-stopped` (a stop that ended by itself),
`-refused` (a start refused because the group left by a lost cub_master still exists), `-escalated` (after the
last step the server is registered again and the entry is gone), `-collateral` (the last step for one group ended
another group of that server, which was started again: the price of `kill_server`).

## Dead expressions

| Expression | Why TLC never evaluates it |
|---|---|
| HaGroup.tla:146, HaGroup.tla:147, HaGroup.tla:148, HaGroup.tla:149, HaGroup.tla:150, HaGroup.tla:151, HaGroup.tla:152 | `MasterEscalate`: `HaGroup.liveness-stop-assumed` is the option without it |
| HaGroup.tla:156, HaGroup.tla:157, HaGroup.tla:158, HaGroup.tla:159, HaGroup.tla:160, HaGroup.tla:161, HaGroup.tla:162, HaGroup.tla:166, HaGroup.tla:167 | `MasterCrash`, `MasterStart`: the liveness cfgs have no cub_master crash (a group left by it refuses starts for an unbounded time, so the restart loop has no bound) |
| HaGroup.tla:185, HaGroup.tla:186, HaGroup.tla:187 | the refusal of a start: reached only after a cub_master crash (`HaGroup.witness-refused`) |
| HaGroup.tla:214, HaGroup.tla:215, HaGroup.tla:216, HaGroup.tla:217 | `ServerSeesMasterGone`: same |

## Bounds

`HaGroup.cfg`: 2 groups, 3 generations, 1 failure, 1 server crash, 1 cub_master crash, 2 user commands.
`HaGroup.scale-1`: 4 generations, 2 failures, 3 user commands. Liveness: 1 group, 6 generations, no cub_master
crash.

## Result

미완 (2026-12-08). TLC: every `HaGroup` cfg as expected in run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-U3-20261208-002822-1047188` (19 cfgs; `HaGroup.cfg` 5245 distinct states depth 27, `HaGroup.scale-1` 82730 depth 38, `HaGroup.liveness` 665 depth 27); the directory is `RESULT: FAILED` on
one completeness line: no Apalache inductive cfg yet (IndInv not written). Also open: the applier-gate module, the
`Escalate` question open. TLAPS 요청 없음.
