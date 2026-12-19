# CBRD-27430 I9 — which sessions write the SQL log, and the SQL a dying server leaves

Map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618), ticket
[I9 — SQL 로그: 사용자·접속 주소·세션 단위 제어, 서버가 죽기 직전의 SQL 기록](https://github.com/xmilex-git/workspace/issues/677).
Code: fork branch `cas-fold-v2`, the I9 commit on `ea1f6a6393` (worktree `~/dev/cubrid-worktree/cas-fold-v2-677`).

The 2-tier design (chapter 15) adds two things to the SQL log of the folded server. A broker's SQL_LOG is turned on
for a user, a client address or one session; and a server that dies leaves the SQL its sessions were executing.
Two models, one per shared state:

| Module | Shared state | Claims |
|---|---|---|
| `LogUnit` | the broker's SQL_LOG setting and a session's own SQL_LOG mode: the broker's shared memory, the copies in SESSION_CONFIG and SESSION_LOG, a session's binding and thread | C1–C6 |
| `CrashSql` | the statement a session shows the crash handler: its node of the slot list, the statement's memory | K1–K4 |

Decisions of the user (2026-12-09, through the orchestrator): the settings are the broker section's `SQL_LOG_USER`
and `SQL_LOG_CLIENT_IP` (both must match, SLOW_LOG is not concerned); one session is named
`broker_changer <broker> <N> SQL_LOG <mode>`, N the number of the session's SQL log file; the record goes into the crash callstack file
(`$CUBRID/log/coredump/*.coredump`) before the callstack; it holds, per session in execution, the session id, user,
client address, broker, transaction index, the statement and its bind values (numbers, strings, date-times and NULL as
values, other types by name and size, 16 KB per session), also for a session whose SQL_LOG is off; a statement with a
password is not written; the handler is not changed (`kill -SEGV` from a user is ignored as on develop).

Decisions of this stage (lead, in ADR 0088):

- **A session's own mode lives with its connection.** It is in the binding, which a session has from its handoff to
  its end; a session that yields its slot (KEEP_CONNECTION=AUTO) and is resumed starts with the broker's conf again,
  as ADR 0060 says of every CAS-level state of a resumed connection. While it is yielded, `broker_changer` finds no
  such session.
- **"Later" is the broker's seq.** A copy of the conf carries the seq of the first copy that saw the SQL_LOG setting
  of now (`sql_log_seq`); a change for one session carries a seq of the same counter; the session works with the
  larger. A change of another parameter makes a copy with the same `sql_log_seq`, as a CAS kept its
  `cur_sql_log_mode` when `broker_changer` changed LONG_QUERY_TIME. A started broker takes a new `sql_log_seq`: a
  restart made every CAS read the conf again.
- **The slots are a list that only grows.** The registry of sessions is a map under a mutex, which a signal
  handler cannot walk; a node is never freed, so the handler needs no lock and no session waits for it.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | A session has a SQL_LOG mode of its own only from a change that named the number of its SQL log file. | user 2026-12-10 (develop's syntax `broker_changer <broker> <N> SQL_LOG <mode>` only, N the ID column of `cubrid broker status`, [broker status ticket](https://github.com/xmilex-git/workspace/issues/679); superseding the 2026-12-09 Q2 `<db>:<session id>`); design 15장 "세션 단위" |
| C2 | A session writes what the latest change for it says — the broker's SQL_LOG setting or its own mode, whichever the broker gave the larger seq — or has that change waiting for its next request boundary. | user 2026-12-09 (Q2 recommendation: "브로커 전체 변경: 뒤에 온 변경이 이긴다(CAS 때와 같음)"); develop `broker_admin_pub.c` `admin_conf_change` (a later broker-wide SQL_LOG overwrote every CAS's `cur_sql_log_mode`) |
| C3 | A change of another parameter of the broker leaves a session's own mode. | develop `admin_conf_change`: only the SQL_LOG branch writes `cur_sql_log_mode` |
| C4 | The broker's SQL_LOG turns the log on only for the sessions whose user and client address its setting names. | user 2026-12-09 (Q1: AND, empty = every session); design 15장 "사용자 단위, 접속 주소 단위" |
| C5 | `broker_changer` is told a session was found only when the session with that log number had the change. | the ticket's "한 세션에만 켜진다"; develop's "Invalid cas number" for a number no CAS has |
| C6 | A restarted broker's conf stands above every own mode the old process gave. | develop: a broker restart starts its CAS processes with the conf file's `SQL_LOG` (`broker_shm.c` `cur_sql_log_mode = br_info_p->sql_log_mode`) |
| K1 | The crash handler reads no memory that is gone: it reads slot nodes, which are never freed, and copies what they point to with a system call that fails instead of faulting. | ticket #677 "죽기 직전 기록은 시그널 핸들러 안의 읽기다"; user 2026-12-09 (Q4, option C) |
| K2 | The statement the handler's own thread was executing is written whole, under its session's identity. | ticket #677 acceptance "`kill`로 죽인 서버가 그 순간 실행 중이던 SQL 을 남긴다"; design 15장 "서버를 죽인 그 SQL" |
| K3 | Nothing is written for the handler's own thread when it had no statement published (between requests, or in the middle of publishing one). | follows from K2's "that statement": a pointer of one statement with the length of another is not a statement |
| K4 | A statement with a password is never written. | user 2026-12-09 (Q4: "비밀번호 문장 가림") |

Not a claim, by the user's decision (Q4): a session that goes on to its next request while the handler writes may
be written with a cut or mixed statement (`NotTorn` is a witness, not an invariant). The handler's own thread is not
such a session.

## Refinement map

### LogUnit

| Model | Code | One step because |
|---|---|---|
| `AChangeSql` | `broker_admin_pub.c` `admin_conf_change`: the SQL_LOG, SQL_LOG_USER, SQL_LOG_CLIENT_IP branches write the shared memory and `sql_log_change_count++`, then `admin_session_control (BRD_CONTROL_CONFIG)` | the model reads the setting and its count in one snapshot step; see the fault table for a snapshot between the two writes |
| `AChangeOther` | `admin_conf_change`: any other branch, then the same request | one write of the shared memory |
| `ATarget(d, id)` | `broker_changer.c` `main` (`<N>` for a DIRECT_HANDOFF broker), `broker_admin_pub.c` `admin_session_log_change`: `admin_session_control (BRD_CONTROL_SESSION_LOG, body)` | a request on the control socket |
| `BRestart` | `broker_direct.cpp` `brd_init`: `config_seq` from the clock, `sql_log_seq = ++config_seq`, `sql_log_seen = shm->sql_log_change_count` | before any thread of the broker runs |
| `Snap` | `broker_direct.cpp` `config_snapshot`: `++config_seq`, the count compared with `sql_log_seen`, `sql_log_seq` | under `config_mutex` |
| `SStart(s)` | `brd_dispatch_job`'s `config_snapshot`, the HANDOFF, `adoption.cpp` `handle_handoff` and `driver_session.cpp` `cas_server_session_slot_begin` (`cas_server_session_config_apply (config, true)`) | the order of a HANDOFF's copy and the server's latest is `docs/tla/CBRD-27430-B2` `ConfigPush` (`SHandoff`); nothing of I9 is between them |
| `SLogin(s)` | `adoption.cpp` `registry_publish_stats`: the first `binding.stats` (its `log_index`), `stats_published` | under the binding's `control_mutex`, which the handler holds when it reads the number. The model lets it happen only while no handler of that server holds `registry_mutex`: a publication in the middle of a handler's loop is seen by the visit of that session or not, which is the publication before the handler took the mutex or after it released it, and no other step of that server reads the row in between |
| `SFinish(s)` | `adoption.cpp` `registry_session_finished` | under `registry_mutex` |
| `CStartPush`, `CStartTarget(r)` | `broker_direct.cpp` `control_thread_run`: the op and, for SESSION_LOG, its body are read | one request at a time: the control thread |
| `CSnap` | `control_broadcast`: `config_snapshot` (push) or `++config_seq` (one session) | under `config_mutex` |
| `CSend(d)`, `CReply(d)`, `CTimeout(d)` | `control_broadcast`: `channel_request (SESSION_CONFIG or SESSION_LOG)` per channel and its reply or timeout | one channel at a time |
| `CDone` | `control_thread_run`: the sum of `affected` is sent; `admin_session_control` makes 0 an error for SESSION_LOG | the answer |
| `HBegin(m)` | `adoption.cpp` `handle_session_config`, `handle_session_log`: `registry_mutex` taken; for SESSION_LOG the database name is compared first | the registry is read under its mutex |
| `HWrite(s)` | the same: `binding.config` or `binding.log_own` replaced by a larger seq | under the binding's `control_mutex`, which also covers the comparison of the row's log number (the model splits the two: finer than the code) |
| `HFlag(s)` | `binding.config_changed.store (true)` | an atomic store after the mutex is released |
| `HEnd(d)` | `send_message (SESSION_CONFIG_REPLY)`, `registry_mutex` released | the reply carries `affected` |
| `TClear(s)` | `adoption.cpp` `registry_take_config`: `config_changed.exchange (false)` | one atomic exchange; only once the session is `logged`: `driver_session.cpp` publishes the login's row before its request loop, whose `cas_dispatch.c` `cas_process_request` takes the change |
| `TRead(s)` | `registry_take_config`: `config` and `log_own` copied; `cas_server_support.cpp` `cas_server_session_config_take` → `cas_server_session_config_apply` → `cas_server_sql_log_mode` | the copy is under `control_mutex`; the decision reads thread-local state only |
| `Decide` | `cas_server_support.cpp` `cas_server_sql_log_mode`: `cas_Log_own.seq > config->sql_log_seq`, then `cas_server_sql_log_list_has` for the user and the address | thread-local |
| `Match(c, s)` | `cas_server_sql_log_list_has (config->sql_log_user, cas_Log_user)` and `(config->sql_log_client_ip, cas_Log_client_ip)` | the user is the one the session's db_info names (`cas_server_session_user`), the address the handoff's |

Variables: `shmc` = `T_SHM_APPL_SERVER.sql_log_mode`, `sql_log_user`, `sql_log_client_ip` with
`sql_log_change_count`; `seq` = `manager::config_seq`; `sqlq` = `manager::sql_log_seq`; `seen` =
`manager::sql_log_seen`; `bq/bsq/bv` = `session_binding::config` (`seq`, `sql_log_seq`, the three settings);
`boq/bok` = `session_binding::log_own`; `changed` = `config_changed`; `hq/hsq/hv` = `cas_session_cfg`; `hoq/hok` =
`cas_Log_own`; `eff` = `as_info->cur_sql_log_mode`. `tsql`, `gq`, `gts`, `gv`, `goq`, `gok`, `tdb`, `tid`, `tmaxq`,
`tmaxR` are ghosts.

### CrashSql

| Model | Code | One step because |
|---|---|---|
| `AcquireCas(s, n)` | `cas_server_support.cpp` `cas_server_crash_slot_begin`: `in_use.compare_exchange_strong (0, 1)` | one atomic |
| `AllocNew(s, n)` | the same: `posix_memalign`, `in_use.store (1)` | the node is the thread's own until it is pushed |
| `Push(s)` | the same: `cas_Crash_slots.compare_exchange_weak (slot->next, slot)` | one atomic; `next` is written before it and never after |
| `Identify(s)` | `cas_server_crash_slot_begin` (broker, client address), `cas_server_session_user`, `cas_server_crash_slot_session` | the owner writes its node while it has nothing published |
| `Begin(s)` | `cas_function.c` `crash_sql_begin` → `cas_server_crash_sql_begin`: `sql_size.store (0)` first; a statement with a password skips it (`crash_sql_may_hold_password` before a compile, `hide_pwd_info.used` before an execution) | an atomic store of the owner |
| `PubPtr(s)` | `cas_server_crash_sql_begin`: `sql.store`, `bind.store`, `bind_size.store` | atomic stores of the owner, before the length |
| `PubLen(s)` | `cas_server_crash_sql_begin`: `sql_size.store (size, release)` | the last store: a reader that sees the length sees the pointer of the same statement |
| `Clear(s)` | `cas_server_crash_sql_end`, called right after `ux_prepare`, the execute function, `ux_execute_array`, `ux_execute_batch` return | an atomic store |
| `Free(s)` | the statement's text (`srv_handle->sql_stmt`: `FREE_MEM` at `fn_execute_internal`'s query-replace demotion and at the handle's free) and the request buffer (the next request's read) | all after `cas_server_crash_sql_end` of the request |
| `Release(s)` | `cas_server_crash_slot_end` (from `cas_server_session_slot_end`): `in_use.store (0)` | an atomic store |
| `Crash(c)` | `server.c` `crash_handler` / `abort_handler` → `error_manager.c` `er_print_crash_callstack` → the hook `cas_server_crash_sql_dump`: `cas_Crash_slots.load` | the head is loaded once; the nodes after it never change their `next` |
| `HPick`, `HInUse`, `HLen`, `HPtr` | `cas_server_crash_sql_dump`: the loop, `in_use.load`, `sql_size.load`, `sql.load` (and `bind`, `bind_size`) | one atomic load each |
| `HCopy` | `cas_server_crash_copy` (`write` into a pipe, `read` back), then `write` to the file; `cas_common_function.c` `cas_common_bind_value_crash_dump` on the copy | the system call returns EFAULT on memory that is gone |

The bind values are published and read like the statement (`bind`, `bind_size` between the two stores of
`sql_size`; read after it), so the model's one pointer-and-length stands for both.

## Properties

| Property | Kind | Claim |
|---|---|---|
| `LogUnit!OnlyNamed` | invariant | C1 |
| `LogUnit!Converged` | invariant | C2, C3 |
| `LogUnit!FilterHolds` | invariant | C4 |
| `LogUnit!AnswerMeans` | invariant | C5 |
| `LogUnit!RestartWins` | invariant | C6 |
| `LogUnit!Applied` (`LogUnit.live.cfg`) | liveness, weak fairness of the session's thread and the handler's steps | C2 "at its next request boundary" |
| `CrashSql!NoFault` | invariant | K1 |
| `CrashSql!OwnStatement` | invariant | K2 |
| `CrashSql!NothingElse` | invariant | K3 |
| `CrashSql!NoPassword` | invariant | K4 |

## Fault table

| Fault | LogUnit | CrashSql |
|---|---|---|
| error return | `CTimeout`: a server that does not answer; the message may be handled later (`net` keeps it). `handle_session_config`'s `bad_alloc` sends no reply: the same timeout | `posix_memalign` fails: the session has no slot and publishes nothing (`cas_Crash_slot == nullptr` in every call); `pipe` fails: the handler writes nothing |
| interrupt / query cancel | not applicable: no loop of the mapped code checks an interrupt | not applicable |
| lock timeout, deadlock victim | not applicable: no lock manager request | not applicable |
| conditional latch failure | not applicable | not applicable |
| OOM | see error return | see error return |
| crash / `kill -9` | `BRestart` (the broker); a server that dies takes its sessions with it: no state of this model outlives it | `Crash(c)` at any step of any session, the publishing steps included |
| spurious wakeup | not applicable: no condition wait | not applicable |
| concurrent change | two `broker_changer` at once: requests are taken one at a time by the control thread (`CStartPush`, `CStartTarget`), in either order. A snapshot between `admin_conf_change`'s write of the setting and its `sql_log_change_count++` carries the new setting with the old `sql_log_seq`; the push that follows the increment carries the new one to every session (a transient the model's one-step `AChangeSql` does not show: the copy's seq is smaller than the push's, so `Converged` holds at the push) | the other sessions run while the handler writes (`Runs(s)` for every session but the stopped one) |
| message order | messages are handled in any order; one whose sender gave up is handled later (`HBegin` of any `m \in net`) | not applicable |
| vacuum, checkpoint, HA apply, nested statement | not applicable: no page, no snapshot | not applicable |
| session yields and resumes | the resumed connection is a new session of the model (`SStart`): its own mode starts at none (decision of this stage) | the resumed thread takes a slot again |

Fairness: `LiveSpec` gives weak fairness to `SLogin`, `TClear`, `TRead`, `HWrite`, `HFlag` and `HEnd`; a session that
never sends a request never takes a change (as ConfigPush's C6 says: "at its next request boundary"). `SLogin` and
`HEnd` are fair since 2026-12-13: a session takes a change only once it is `logged` (its request loop starts after the
login's row), and the login's row waits for a handler of its server to end its message (#706).

## Mutants

| cfg | Claim | Variant | Rejected by |
|---|---|---|---|
| `LogUnit.mutant-no-number-check` | C1 | the server does not compare the log number: every session of the broker it has takes the mode | `OnlyNamed` |
| `LogUnit.mutant-no-seq-order` | C2 | an own mode replaces a later one | `Converged` |
| `LogUnit.mutant-override-always` | C2 | an own mode stands whatever the conf's `sql_log_seq` | `Converged` |
| `LogUnit.mutant-other-clears` | C3 | every snapshot takes a new `sql_log_seq` | `Converged` |
| `LogUnit.mutant-no-filter` | C4 | the user and address lists are not read | `FilterHolds` |
| `LogUnit.mutant-read-then-clear` | C2 | the thread copies, then clears the flag | `Converged` |
| `LogUnit.mutant-flag-before-write` | C2 | the flag is set before the binding is written | `Converged` |
| `LogUnit.mutant-restart-no-bump` | C6 | a started broker keeps `sql_log_seq` 0 | `RestartWins` |
| `LogUnit.mutant-count-before-match` | C5 | the server counts a session before it compares the log number (`NS = 3`: two sessions in one server) | `AnswerMeans` |
| `CrashSql.mutant-direct-read` | K1 | the handler reads through the pointer | `NoFault` |
| `CrashSql.mutant-free-nodes` | K1 | a node is freed when its session ends | `NoFault` |
| `CrashSql.mutant-len-before-ptr` | K3 | the length is stored before the pointer | `NothingElse` |
| `CrashSql.mutant-acquire-no-cas` | K2 | a node is taken with a load and a store | `OwnStatement` |
| `CrashSql.mutant-free-before-clear` | K2 | the statement's memory is freed while it is published | `OwnStatement` |
| `CrashSql.mutant-publish-pwd` | K4 | a statement with a password is published | `NoPassword` |

## Witnesses

| cfg | Reached |
|---|---|
| `LogUnit.witness-own-mode` | a session works with its own mode |
| `LogUnit.witness-reset-by-conf` | a later SQL_LOG change of the broker ends an own mode |
| `LogUnit.witness-kept-over-other` | an own mode stands after a change of another parameter |
| `LogUnit.witness-no-such-session` | `broker_changer` is told no session was found |
| `LogUnit.witness-late-older` | an own mode handled after a later one is dropped |
| `LogUnit.witness-filtered-out` | of two sessions with one conf, one writes and one does not |
| `CrashSql.witness-written` | the handler's own thread's statement is written |
| `CrashSql.witness-other-written` | a running session's statement is written whole |
| `CrashSql.witness-torn` | a running session is written with other bytes or as unreadable (the limit the user accepted) |
| `CrashSql.witness-reused` | a node is used by a second session |
| `CrashSql.witness-outsider` | a handler in a thread that is no session writes a session's statement |
| `CrashSql.witness-pwd-skipped` | the handler's own thread was executing a password statement: nothing is written for it |

## Dead expressions

TLC lists a sub-expression with count 0 under the action it stands in. Every one of a pass cfg is inside an action
that cfg cannot fire, each named by the cfg's `uncovered-ok` line:

| Lines | Inside | Why it does not fire |
|---|---|---|
| LogUnit.tla:129 LogUnit.tla:130 LogUnit.tla:131 LogUnit.tla:132 LogUnit.tla:133 LogUnit.tla:134 LogUnit.tla:135 LogUnit.tla:136 LogUnit.tla:137 LogUnit.tla:138 | the frame operators (`KeepAdmin` … `KeepGhost`), as expanded in `HFlagFirst`, and in `BRestart` or `AChangeOther` where those do not fire | see the rows below; the same operators are evaluated in every action that fires |
| LogUnit.tla:178 LogUnit.tla:179 LogUnit.tla:180 | `AChangeOther` | `MaxOther = 0` in `LogUnit.cfg`, `LogUnit.restart.cfg`, `LogUnit.live.cfg`; it fires in `LogUnit.other.cfg`, `LogUnit.scale-other.cfg` and `LogUnit.scale-other-servers.cfg` |
| LogUnit.tla:195 LogUnit.tla:196 LogUnit.tla:197 LogUnit.tla:198 LogUnit.tla:199 LogUnit.tla:200 | `BRestart` | `MaxRestart = 0` in every pass cfg but `LogUnit.restart.cfg`, where it fires |
| LogUnit.tla:370 LogUnit.tla:371 LogUnit.tla:372 LogUnit.tla:373 LogUnit.tla:374 | `HFlagFirst` | the step of the mutant `flag_before_write` (`LogUnit.mutant-flag-before-write.cfg` fires it) |
| LogUnit.tla:412 | `TRead`, the branch of the mutant `read_then_clear` | `LogUnit.mutant-read-then-clear.cfg` fires it |
| CrashSql.tla:85 CrashSql.tla:86 CrashSql.tla:87 CrashSql.tla:88 | the frame operators (`KeepNode`, `KeepHand`), as expanded in `AcquireLoad`, `AcquireStore` and `Forget` | see the rows below |
| CrashSql.tla:115 CrashSql.tla:116 CrashSql.tla:119 CrashSql.tla:120 CrashSql.tla:121 CrashSql.tla:122 | `AcquireLoad`, `AcquireStore` | the two steps of the mutant `acquire_no_cas` (`CrashSql.mutant-acquire-no-cas.cfg` fires them) |
| CrashSql.tla:210 CrashSql.tla:211 | `Forget` | the step after the mutant `free_before_clear`'s `Clear` |
| CrashSql.tla:247 | `HInUse`, the branch of a freed node | `nfree` is empty but under the mutant `free_nodes` (`CrashSql.mutant-free-nodes.cfg` reaches it) |

## Trace validation

Instrumented build: the I9 commit `4e900c5fb8` (recorded 2026-12-10, libcubrid `3a19607de826`), plus
`tools/fold-v2/harness/r677/trace/instrument.py` (lines added only; `tla_trace` appends one line per event to
`$CUBRID_TLATRACE_OUT` with CLOCK_MONOTONIC, pid and tid), optdebug. `trace/run.sh` records two runs;
`trace/events.py` orders the lines of all processes by the clock and renames identities (a session's token or
thread into 1, 2, … in the order the sessions started; a seq into 0 for the broker's start and 1, 2, … in the
order the seqs were taken; a log number into its session's number, a number no session has into the number of the
next session; a slot node into 1, 2, …).

| Run | What it does | Events | cfg |
|---|---|---|---|
| `traces/logunit-units.log` | one broker, two sessions of one database: a change for a log number nobody has (answered 0), a change for session 1 (applied at its next request), a second session, a change of LONG_QUERY_TIME (session 1 keeps its own mode: `TRead q=5 oq=3`), a change of the broker's SQL_LOG (its `sql_log_seq` 6 is above the own mode's 3) | 58 | `LogUnitTrace.witness-trace-units` |
| `traces/logunit-write-skipped.log` | the same run with the handler's write of session 1's own mode logged as skipped | 58 | `LogUnitTrace.reject-write-skipped` |
| `traces/crashsql-abort.log` | session 1 executes ALTER USER … PASSWORD (its compile and its execution are not published), then compiles and executes a statement that sleeps; session 2 compiles and executes one statement and is idle; the server is sent SIGABRT and the handler, in a thread that is no session, walks both nodes and copies session 1's statement | 33 | `CrashSqlTrace.witness-trace-abort` |
| `traces/crashsql-copy-failed.log` | the same run with the handler's copy logged as failed | 33 | `CrashSqlTrace.reject-copy-failed` |

`LogUnitTrace` has no hidden step. `CrashSqlTrace` hides `Free`: the free of a statement's text and the reuse of the
request buffer are not instrumented (many sites, none of them a step the handler's claims read in an accepted run).

Actions no run reaches, with the reason: `LogUnit` — `BRestart` (a restart of the broker between two changes;
`LogUnit.restart.cfg` and the smoke do not need a recorded run of it: the bump is one assignment in `brd_init`,
logged as `BInit`), `CTimeout` (a server that does not answer within the channel's wait), a change that names
another database (`ND = 1` in the run; the smoke's case 3 sends one and is refused); `CrashSql` — `AcquireCas` (a
node taken again by a later session; the run's two sessions each allocate), `Release`, a handler in a session's own
thread (`Crash(c)` with `c # 0`; the smoke's case 5 faults a thread in `db_sleep`), a copy that fails.

## Bounds

`LogUnit.cfg`: 2 sessions in 2 databases (a change names a log number and goes to both servers), 1 SQL_LOG change, 1 change for one session;
no two sessions have the same log number (the lock on `var/cas_log_slots/<broker>_<N>.lock`, `cas_server_support.cpp` `cas_server_session_log_begin`), and a number is not handed to a later session: a change reaches the session that holds the number when its server handles the message, so a later holder is to the model another session with its own number;
`LogUnit.other.cfg`: 1 session, 1 SQL_LOG change, 1 change of another parameter, 1 change for one session;
`LogUnit.restart.cfg`: 1 session, 1 broker restart; `LogUnit.scale-other.cfg`: `LogUnit.other.cfg` with 2 sessions;
`LogUnit.scale-other-servers.cfg`: `LogUnit.other.cfg` with 2 databases. The cross of both (2 sessions, 2 databases and a
change of another parameter) is not a record cfg: TLC did not finish it in 28800 s (189,495,929 distinct states, depth 51,
1,852,888 states on the queue, no violation up to there; run dir `CBRD-27430-I9-20261210-051720-948477`), so nothing is
claimed for it (Apalache's `CInit` has no change of another parameter either). `CrashSql.cfg`: 2 sessions, 2 nodes, 2 executions each; `CrashSql.scale-3.cfg`: 3 sessions, 3
nodes. The inductive invariants are checked by Apalache with the constants of `CInit` (`LogUnit`: 2 sessions, 2
databases, 1 SQL_LOG change, 1 change for one session, 1 restart; as four transition parts,
`LogUnit.apalache-part0..3.cfg`, which together name every one of Next's 28 transitions).

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

Engine fork, `unit_tests/tla_paths/` (cubrid-unit-test `TLA-PATHS.md`; [#706](https://github.com/xmilex-git/workspace/issues/706)).

### CrashSql

`test_crash_sql_paths.cpp` drives the slot list of `cas_server_support.cpp` in the test process, with no server (the list
is a global of libcubrid); the path files are `CBRD-27430-I9/CrashSql*.path`.

| Step | In the path test |
|---|---|
| `AcquireCas (s, n)` | engine: `cas_server_crash_slot_begin` (`bridge_crash_slot_begin`) on `s<k>`, parked at `crash.acquired` |
| `AllocNew (s, n)`, `Push (s)` | engine: the same call, parked at `crash.alloc` (the node is read by `bridge_crash_slot_new`) and `crash.pushed` |
| `Identify (s)` | engine: the rest of `cas_server_crash_slot_begin` (the node's fields reset, the node made the thread's), then `cas_server_crash_slot_session` to `crash.ident` |
| `Begin (s)` | engine: `crash_sql_may_hold_password` (`bridge_crash_sql_may_hold_password`) on the statement; a statement that may give a password is not shown, any other goes to `cas_server_crash_sql_begin`, parked at `crash.begin` |
| `PubPtr (s)`, `PubLen (s)` | engine: to `crash.ptr`, to `crash.len` |
| `Clear (s)` | engine: `cas_server_crash_sql_end` to `crash.clear` |
| `Free (s)` (the trace's `Hidden`) | the test: the statement's page is made inaccessible (`mprotect PROT_NONE`, the address stays reserved), or given other bytes when the path's next copy of it reads other bytes without a fault (a freed block used again) |
| `Release (s)` | engine: `cas_server_crash_slot_end` (`bridge_crash_slot_end`) through `crash.clear` to `crash.release` |
| `Crash (c)` | engine: `cas_server_crash_sql_dump` (`bridge_crash_sql_dump`) into a pipe of the test, in `h` (c = 0) or in the thread of session c, where it stopped (`scheduler::inject`, as a signal handler runs), to `crash.dump.head` |
| `HPick`, `HInUse`, `HLen`, `HPtr`, `HCopy` | engine: the handler to `crash.dump.pick` (or `.done`), `.inuse` / `.unused`, `.len` / `.nolen`, `.ptr`, `.copied`; the record it wrote is read from the pipe |

Compared after every step: `listed`, `taken`, `nfree`, and per node `inuse`, `ident` (the session id the test gives
session k is k), `nlen` and `nptr` (a statement's length tells its buffer; a pointer is the buffer's page), `valid`, the
handler's place (`hpc`, `hcur`) and what it wrote (`otext`: a buffer's text, other bytes, or "could not be read";
`owho`: the session id in the record), `fault`. A node the code freed (`nfree`, the planted `free_nodes`) is one whose
memory a new allocation of a node's size gets back; `fault` is the handler past the first site of a freed node.

Model fixes (principle "a model wider than the code is fixed"): `Identify` takes the length away
(`cas_server_crash_slot_begin` stores `sql_size` 0 on the node it took; after a correct acquire it is 0 already):
the planted `acquire_no_cas` follows its path only with it. `CrashSqlPaths` generates `mutant-len-before-ptr`: CrashSql
lets the copy of a node with no pointer read other bytes; the system call fails on a null pointer.

Items: 6 witnesses, the `abort` run, `reject-copy-failed` (`tla2path --reject --flip otext=10:0`, left at its `HCopy`),
5 mutants (`acquire-no-cas`, `direct-read`, `free-nodes`, `publish-pwd`, `CrashSqlPaths.mutant-len-before-ptr`), each
with its `_mc` twin. No item: `mutant-free-before-clear`. The order of `Free` and `Clear` is the test's, so the code
follows that path whatever it does; the order the code keeps is the callers': `cas_function.c` ends the publication
(`CRASH_SQL_END`) right after `ux_prepare`, the execute functions, `ux_execute_array` and `ux_execute_batch` return,
before the statement's text is freed or the request buffer is read again. Probed once on a planted build (2026-12-13,
optdebug unit build at engine `8ddd8114b7`): the plant drops the `CRASH_SQL_END` after `ux_prepare`
(`cas_function.c:449`; tooling scratch `ws-706/probe-free-before-clear.patch`), and a real direct session of
`test_domain_cache_paths` (probe edit `ws-706/probe-driver.patch`) prepares `select 1 /*probe-i9-statement*/`, then
reads its crash slot on its own thread during its next request: the slot still publishes 31 bytes at the statement's
old place, which the next request already wrote (`.elect 1 /*probe-i9-statement*/`, with and without
`MALLOC_PERTURB_=165`): a crash in that request would write bytes that are not the statement. On the same build
without the plant the slot publishes nothing (`sql_size=0`; `ws-706/probe-i9-planted.out`, `probe-i9-fixed.out`).

`mutant-paths` (2026-12-13, engine `wip/706`): `RESULT: OK`, 5 of 5 killed (`direct-read` and `free-nodes` by the
fault of the planted build). On the build without a patch: `acquire-no-cas` is left at `AcquireLoad` (the compare and
swap takes the node in one step), `direct-read` at `HCopy` (no fault), `free-nodes` at `Release` (no node is freed),
`publish-pwd` at `PubPtr` (the password statement is not shown), `len-before-ptr` at `Begin` (no length before the
pointer).

### LogUnit

`test_log_unit_paths.cpp` boots the server in its process on a database of its own (`lupdb`) and compiles the
broker's code in (`broker_direct.cpp`): the session threads `s<k>` start by a real handoff of the broker's dispatcher
(`dp`), each with a loopback connection of the test as its driver; `r<g>` are the server's channel threads in the order
the broker dialed them; `c` is the broker's control thread (`control_broadcast`, through `bridge_brd_control`). The
path files are `CBRD-27430-I9/LogUnitPaths.*.path` and `LogUnitTrace.*.path`.

| Step | In the path test |
|---|---|
| `AChangeSql`, `AChangeOther`, `ATarget` | the test: broker_changer's write of the broker's shared memory (the SQL_LOG conf c is ERROR or NOTICE with `SQL_LOG_CLIENT_IP` leaving out the last session or `SQL_LOG_USER` the first; a change for session k is TIMEOUT or ALL) |
| `BRestart` | engine: `brd_init` again (the broker's seq and `sql_log_seq` from its start) |
| `CStartPush`, `CStartTarget`, `CSnap`, `CSend` | engine: `control_broadcast` on `c` (`BRD_CONTROL_CONFIG` or `BRD_CONTROL_SESSION_LOG`), to `conf.ctl.start`, `conf.ctl.snap`, the request sent (`brd.req.sent`) |
| `CReply`, `CTimeout` | engine: to `conf.ctl.replied`; `CTimeout` by the choice `chan.reply.expired` of `channel_request` (the wait timed out) |
| `CDone` | engine: `control_broadcast` returns; its answer is `caff` for a change for one session |
| `HBegin` (the paths' `NextP`), `HWrite`, `HFlag`, `HEnd` | engine: the channel thread holding the message in `handle_session_config` / `handle_session_log`, to `conf.handle.begun`, `conf.write` (the binding it came to: `bridge_adoption_conf_session`), `conf.flag`, `conf.handle.end` (the reply's count: `bridge_adoption_conf_affected` against `rn`) |
| `HFlagFirst` | engine (the planted `flag_before_write` only): to `conf.flag` before `conf.write` |
| `SStartP`, `SLogin`, `SFinish` | engine: a handoff to `drv.sess.login` (the test holds the lease files of the lower numbers, so session k gets log number k = `SidOf(k)`), the login's row (`status.pub`) to `drv.sess.top`, the client's end to `adopt.finish.erased` |
| `TClear`, `TRead` | engine: the driver's request; `cas_process_request` takes the change at its boundary, to `conf.take.cleared` and `conf.take.applied` (the planted `read_then_clear` in the other order), then the reply |

Compared after every step: the broker's seq, `sqlq` and `seen` (a seq of the code is the model's by the order the broker
took them), and per session `st`, the binding (`bq`, `bsq`, `bv`, `boq`, `bok`, `changed`), the thread's copies (`hq`,
`hsq`, `hv`, `hoq`, `hok`), what it writes (`eff`, from `cas_server_session_config_take`'s result), the handler (`rl`,
`wph`) and `caff` for a change for one session. The registry's walk order, which the model leaves open, is the path's
(`bridge_registry_walk`). A session the handler has not come to has the model's `wph`: the code decides whether the
message names it when it comes to it, which the next `HWrite` (at `conf.write` for that session) or `HEnd` shows.

Model fixes (principle "a model wider than the code is fixed"):
- `TClear` and `TRead` need `st = "logged"`: `driver_session.cpp` publishes the login's row before its request loop,
  whose `cas_process_request` (`cas_dispatch.c`) takes a change. `LiveSpec` then needs `SLogin` and `HEnd` fair.
- The mutant `flag_before_write` flags only a message newer than the session's and writes it after the flag (the place
  `pre`), as the planted code does; LogUnit let it flag and never write.

`LogUnitPaths` generates the paths: one server (`ND = 1`; the adoption manager is one per process) and no session
start while the control thread waits for its server's reply (`SStartP`). Each LogUnit witness and mutant has a
`LogUnitPaths` copy with `ND = 1`; TLC finds the same violation in each mutant copy.

Items: the 6 witness copies, `witness-finished-live` (LogUnit.live's run to its end: a late-handled change for a
session taken at its request before it ends), `LogUnitTrace.witness-trace-units`, `LogUnitTrace.reject-write-skipped`
(`tla2path --reject --flip wph=none:none`: the code is left at its `HWrite`), and the 9 mutant copies, each with its
`_mc` twin. No item: the `LogUnit.*` cfgs with `ND = 2` (each has its `LogUnitPaths` copy), `LogUnit.cfg`,
`LogUnit.other`, `LogUnit.restart`, the `scale-*` and Apalache cfgs (no path: they pass).

`mutant-paths` (2026-12-13, engine `wip/706`, module `LogUnitPaths`): `RESULT: OK`, 9 of 9 killed, each by its path
followed to the end on the planted build. On the build without a patch: `count-before-match` is left at `HEnd` (the
reply counts no session), `flag-before-write` at `HFlagFirst` (the write comes first), `no-filter` at `SStartP` (the
filtered session writes nothing), `no-number-check` at `HWrite` (the handler skips the session of another number),
`no-seq-order` at `HWrite` (an older own mode is not written), `other-clears` and `restart-no-bump` at the broker's
`sql_log_seq`, `override-always` at `TRead` (the conf stays above the older own mode), `read-then-clear` at `TRead`
(the flag is cleared first).

## Result

2026-12-13 (#706, after the model fixes of "Path tests": `CrashSql`'s `Identify`, `LogUnit`'s logged take and its
`flag_before_write`, and the `CrashSqlPaths` / `LogUnitPaths` cfgs): `tools/tla/tla-check docs/tla/CBRD-27430-I9` →
`RESULT: OK`, 61 cfgs passed, 0 failed. Run dir `.git_ignored_dir/scratch/tla/CBRD-27430-I9-20261213-072647-1790083`.
`LogUnit` 10,551,724 / 2,963,738 states (depth 41), `LogUnit.live` 8,023 / 3,643, `LogUnit.scale-other`
10,845,521 / 3,737,327, `LogUnit.scale-other-servers` 6,240,801 / 1,760,877; `CrashSql` and `CrashSql.scale-3` as
below.

2026-12-10: `tools/tla/tla-check docs/tla/CBRD-27430-I9` → `RESULT: OK`, 44 cfgs passed, 0 failed.
Run dir `.git_ignored_dir/scratch/tla/CBRD-27430-I9-20261210-192115-2779620`.

| cfg | Result | States (generated / distinct) | Depth |
|---|---|---|---|
| `CrashSql` | pass | 239,490 / 97,321 | 38 |
| `CrashSql.scale-3` | pass | 9,579,757 / 3,367,371 | 40 |
| `LogUnit` | pass | 13,530,614 / 3,606,666 | 40 |
| `LogUnit.live` | pass | 8,772 / 3,877 | 26 |
| `LogUnit.other` | pass | 128,398 / 50,448 | 36 |
| `LogUnit.restart` | pass | 32,250 / 14,282 | 27 |
| `LogUnit.scale-other` | pass | 16,608,653 / 5,212,575 | 45 |
| `LogUnit.scale-other-servers` | pass | 7,067,131 / 1,948,015 | 48 |
| 6 `CrashSql.mutant-*` | each the expected violation (`OwnStatement` ×2, `NoFault` ×2, `NothingElse`, `NoPassword`) | 1,175 – 289,386 generated | 8 – 19 |
| 9 `LogUnit.mutant-*` | each the expected violation (`Converged` ×5, `AnswerMeans`, `FilterHolds`, `OnlyNamed`, `RestartWins`) | 2 – 6,899 generated | 2 – 22 |
| 6 `CrashSql.witness-*`, 6 `LogUnit.witness-*` | each the expected `Not<Outcome>` violation | 44 – 20,597 generated | 6 – 18 |
| `LogUnitTrace.witness-trace-units` | accepted (`TraceNotDone` violated) | 59 / 59 | 59 |
| `LogUnitTrace.reject-write-skipped` | refused (pass) | 16 / 16 | 16 |
| `CrashSqlTrace.witness-trace-abort` | accepted (`TraceNotDone` violated) | 57 / 49 | 39 |
| `CrashSqlTrace.reject-copy-failed` | refused (pass) | 53 / 45 | 37 |
| `CrashSql.apalache-indinv` | pass (Apalache, IndInv inductive) | | |
| `LogUnit.apalache-part0..3` | pass (Apalache, IndInv inductive over the four transition parts) | | |

An earlier whole-directory run (`CBRD-27430-I9-20261210-051720-948477`) ended `RESULT: FAILED (1)`: 42 cfgs passed and
the then `LogUnit.scale-other.cfg` (2 sessions, 2 databases, a change of another parameter) hit its 28800 s timeout with
no violation; that cfg was replaced by the two one-size-up cfgs above (see Bounds).

TLAPS: not requested, no proof module.

Spec sha256 (the run's `summary.txt`):

```
6c39c74e9f1b37cfa0b4f71cc39801b48cf786d4694b1e922d10ef4d72e178a0  CrashSql.tla
2cca31c3e58fac9b52591126f358f0ed496f27101f4a588d86b961db043fbf2e  CrashSqlTrace.tla
1355559cac28c9252c97f3f81c3f8deedd3cc94f62b528a50407d602595fa639  CrashSqlTraceData.tla
d2488f6dc59733cde4ce3b886a6b5c70bf90e36138d60f2a11fe1628cca5a656  LogUnit.tla
66ebf3ee326f391b6e161a34516fa343fb54981a632ca2c5172c42b51ac3ebcb  LogUnitTrace.tla
bff297ab8969a15e55bf411efc837fae1047ea34efce9e6973414d70fc53a3c6  LogUnitTraceData.tla
```

Engine: the landed commit is fork `cas-fold-v2` `52bf234881`. The traces were recorded on `4e900c5fb8` (the same
change before its rebase over `6b9ce2cdfa`, whose five files the change does not touch) with the instrumentation,
optdebug, libcubrid `3a19607de826`.
