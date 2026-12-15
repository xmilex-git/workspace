# CBRD-27430 I10 — a statement that kills the server again and again is refused

Map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618), ticket
[I10 — 같은 문장이 서버를 거듭 죽일 때 그 문장을 막는다](https://github.com/xmilex-git/workspace/issues/678).
Code: fork branch `cas-fold-v2` at `799d70c342` (worktree `~/dev/cubrid-worktree/cas-fold-v2-678`).

trace-exempt: design before implementation (#678 grilling, 2026-12-15); trace validation of the implementing build replaces this line when the code lands.

On develop a defect of the client half (parser, semantic check, optimizer, the client side of execution) ended a
CAS process and its broker started another; the server lived. In the fold that code runs in the server's session
threads, so the same defect ends the server, and an application that retries ends it again. The 2-tier design
(chapters 14, 16, 18 decision "반복 크래시 대책") puts a block in the first release and left its design open. One
model, `CrashBlock`: the crash handler's record line, the record that outlives the server, and the table a booting
server builds from it.

Decisions of the user (2026-12-15, through the orchestrator):

| # | Decision | Model |
|---|---|---|
| Q1 | Only a fault of a session thread in the client half (outside `enter_server`, `fold_request_depth == 0`) counts: on develop that was a CAS crash. A fault in the server half, a parallel worker or a daemon ended the server on develop too and does not count. | `Attributable`; option B is the mutant `count_server` |
| Q2 | "The same statement" is the bytes of the statement the session compiles (`effective_sql`, after the query-replace rule), bind values left out; an `execute_batch` is the bytes of the whole batch. | a statement is a number |
| Q3 | Only the faulting thread's own statement is recorded; the other statements in processing are not (they stay in I9's crash callstack record). A signal a user sent (`si_code <= 0`, other than the thread's own `abort ()`) records nothing. | `Write` reads `st[t]` of its own thread; the mutants `attrib_all`, `user_signal` |
| Q4 | Two lines of one statement block it: a constant, no new parameter, no time window. | `Th = 2` |
| Q5 | One record file per database in its log directory, a line per recorded fault (build id, statement hash, time, the statement's head), written by the handler with `write` and `fsync` only; read once at boot into a table fixed before any session; node-local, not replicated (in HA each node counts its own: up to two deaths per node). | `rec`, `Boot` |
| Q6 | The operator unblocks by deleting the line(s) and restarting the server; lines of another build do not count; the boot writes the blocked statements to the server's error log once; no utility, statement or online release. | `Delete`, `Upgrade`; the mutant `all_builds` |
| Q7 | A blocked statement gets a new error code at the entry (prepare, and `execute_batch`, which runs without prepare) and is not compiled. | `Start` |
| Q8 | (a) A recorded fault's line may be lost when an unrecorded fault's handler (server half, worker, daemon) ends the server in the microseconds before the line is written: the statement is then blocked one death later. No counter or wait goes into `crash_handler`. | claim C4; the counterexample is the witness `concurrent-loss`, option (b) is not modeled |
| Q9 | The block covers what I9 publishes (the driver's prepare, execute, execute_array, execute_batch). A local thin csql statement, `get_query_info`, and statements an HA applier or a utility runs inside the server are neither recorded nor blocked; SQL inside a stored procedure that faults while it compiles is recorded and blocked as the outer `CALL`. Accepted cost. | out of the model |

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A record line for statement s is only ever written by a fault of a thread that was processing s in the client half. | safety | Q1, Q3 (user 2026-12-15); design review 7.6-8 "함께 돌던 다른 문장을 어떻게 가르는가" |
| C2 | A running server refuses exactly the statements with `Th` lines of its own build in the record it read at boot. | safety | Q4, Q5, Q6 (user 2026-12-15); design 18장 결정 "같은 문장이 서버를 거듭 죽이면 그 문장을 막는다" |
| C3 | A refused statement is never processed (compiled or executed) by a session of that server. | safety | Q7 (user 2026-12-15) |
| C4 | When the handler of a recorded fault ends the server, its line is written first. | safety | Q8 (a) (user 2026-12-15) |

Not claims, by the user's decisions: a line of a recorded fault lost under a concurrent unrecorded fault (Q8,
witness `concurrent-loss`); an innocent statement recorded because memory another thread broke made its own
thread fault in the client half (Q3 attributes by the faulting thread; witness `innocent-line`; it needs `Th` such
faults before it is blocked).

## Refinement map

The code does not exist yet; the rows name the code sites the implementation must take. Each row's step boundary is
the one the implementation must keep, and the trace validation of the implementing build will check it.

| Model | Code (to be written at `799d70c342`) | One step because |
|---|---|---|
| `Start(t, s)` | `cas_function.c` `fn_prepare_internal` before `ux_prepare` (both calls), `fn_execute_batch` before the batch runs: the statement's hash looked up in the boot table; refused → the new error, no compilation | the table is immutable after boot: one read of thread-local and constant data |
| `Enter(t)`, `Exit(t)` | `network_interface_cl.c` `enter_server` / `exit_server`: `fold_request_depth` 0 → 1 and 1 → 0 (thread_local) | one store of the thread's own variable, read only by its own handler |
| `Finish(t)` | `cas_function.c` `CRASH_SQL_END ()` → `cas_server_crash_sql_end` (the published length cleared) | the handler of the same thread cannot run between the thread's own stores |
| `Fault(t)` | `server.c` `crash_handler` entered on the faulting thread (`register_fatal_signal_handler`, synchronous signals); with the disposition already `SIG_DFL`, the kernel ends the process | delivery of the signal; the handler's first reads are the thread's own `fold_request_depth`, its own crash slot (`cas_Crash_slot`) and `siginfo->si_code` / `si_pid` |
| `Write(t)` | `crash_handler`, before `os_set_signal_handler (signo, SIG_DFL)`: when the thread is in the client half with a published statement and the fault is real, the hash of the statement's bytes is computed and one `write ()` of the whole line goes to the record's file descriptor opened at boot (`O_APPEND`), then `fsync` | one `write ()` of a line shorter than a page: a process that dies after it returned has the whole line in the file; a death before it has none of it |
| `Reset(t)` | `crash_handler`: `os_set_signal_handler (signo, SIG_DFL)` | one `sigaction` |
| `Return(t)` | `crash_handler` returns after `er_print_crash_callstack` (I9's dump included); the faulting instruction runs again under `SIG_DFL` | the process ends |
| `UserSignal(t)` | `crash_handler`: `si_code <= 0` and not the thread's own `abort ()` → no line | (only the mutant writes) |
| `Kill` | `kill -9`, the OOM killer, `_exit` of a fatal-error path (`logpb_fatal_error`), power loss | no handler runs |
| `Boot` | `boot_sr.c` server start: the record read, its lines of this build counted per hash, the table built and the blocked statements written to the error log, before `css` admits sessions; the record's file descriptor opened for the handler | single-threaded boot before any session thread |
| `Delete(s)` | the operator edits the record file while the server is down | outside the server |
| `Upgrade` | the operator starts another build (the line's build id differs) | outside the server |

## Fault model

| Fault | Where | Model |
|---|---|---|
| error return | `write` / `fsync` of the line fail (disk full, I/O error): no line, the server dies as without I10 | not modeled: same as a lost line (Q8's accepted limit: blocked one death later or not at all) |
| interrupt / query cancel | not in the handler; a cancelled statement simply ends | `Finish` |
| lock timeout, deadlock victim | not applicable: no lock in the handler or at the entry (immutable table) | — |
| conditional latch failure | not applicable | — |
| OOM | the boot table's allocation fails → boot logs it and runs with no table (no statement blocked); no allocation in the handler | not modeled (fail-open, the server keeps develop's behavior) |
| crash / `kill -9` | between any two steps, including inside the handler before `Write` | `Kill` (no line); a line is never partial (one `write ()`); power loss after `write` and before `fsync` returns may lose the line: the same accepted limit |
| spurious wakeup | not applicable (no wait; Q8 rejected the wait of option (b)) | — |
| concurrent DML | not applicable | — |
| vacuum, checkpoint, page flush, HA log apply | not applicable: the record is a plain file, not a page of the database, not replicated (Q5) | — |
| nested statement (SP SQL from the client) | a stored procedure's SQL compiled on the session thread in the client half while the outer `CALL` is published | attributed to the `CALL` (Q9) |
| a second fault | another thread faults while a handler runs: before the disposition is reset it runs its own handler (`Fault` → `Write`), after it the process ends | `Fault` with `disp` either way; witnesses `two-lines`, `concurrent-loss` |
| a fault inside the handler's own write | the signal is blocked during its own handler (no `SA_NODEFER`): the kernel ends the process | `Kill` |
| memory another thread broke | any thread faults anywhere | `RandomFaults = TRUE` (`CrashBlock.random.cfg`, `scale-3`, witness `innocent-line`) |

Environment assumptions: none for liveness (all claims are safety). A restart (`Boot`) comes from cub_master in HA
(`master_heartbeat.c` "Restart the process") or the operator.

## Properties

| Property | Claim | Where |
|---|---|---|
| `LineFromOwnFault` | C1 | `CrashBlock`, `random`, `scale-3`; conjunct of `IndInv` |
| `BlockedMeans` | C2 | same |
| `NoBlockedRuns` | C3 | same |
| `OwnLineFirst` | C4 | same |

## Mutants

| cfg | Mutant | Expected violation | Claim |
|---|---|---|---|
| `mutant-count-server` | a server-half fault is recorded (Q1 option B) | `LineFromOwnFault` | C1 |
| `mutant-attrib-all` | every statement in processing is recorded (Q3's rejected option; design review 7.6-8's batch `INSERT`) | `LineFromOwnFault` | C1 |
| `mutant-user-signal` | a user's `kill` records the thread it lands on | `LineFromOwnFault` | C1 |
| `mutant-all-builds` | the boot counts every build's lines (Q6) | `BlockedMeans` | C2 |
| `mutant-no-check` | the entry does not look at the table | `NoBlockedRuns` | C3 |
| `mutant-reset-first` | the handler resets the disposition before it writes the line | `OwnLineFirst` | C4 |

## Witnesses

| cfg | Outcome that must be reachable |
|---|---|
| `witness-refused` | a statement with a client-half defect is refused after `Th` deaths |
| `witness-innocent-line` | an innocent statement gets a line from a random fault on its thread (accepted, Q3) |
| `witness-unblocked` | a refused statement runs again after its lines were deleted or another build started |
| `witness-server-half` | a server-half fault runs the handler with nothing to record |
| `witness-two-lines` | two concurrent recorded faults leave two lines for one death |
| `witness-concurrent-loss` | the Q8 counterexample: a recorded fault's line lost when an unrecorded fault's handler ends the server first |

## Dead expressions

| Line(s) of `CrashBlock.tla` | Why |
|---|---|
| `CrashBlock.tla:167`, `CrashBlock.tla:169`, `CrashBlock.tla:170` — `Write`'s `attrib_all` branch (`who`'s `rec'`, `wrote'`, `lines'`) | mutant-only branch (`mutant-attrib-all`) |
| `CrashBlock.tla:196`, `CrashBlock.tla:197` — `UserSignal`'s body | mutant-only action (`mutant-user-signal`; `uncovered-ok` in the pass cfgs) |

## Bounds

Main: 2 session threads, 3 statements (1 client-half defect, 1 server-half defect, 1 innocent), 2 builds, `Th = 2`,
3 deaths. `random`: the same with random faults. `scale-3`: 3 threads, 3 deaths, no random faults (3 threads with
random faults and 4 deaths did not finish in 7200 s, run 20261215-102332). `IndInv` by Apalache (`CrashBlockInd.apalache-indinv`)
over every `Th >= 1` and `MaxDeaths`, with the role sets fixed.

## Result

2026-12-15 `tools/tla/tla-check docs/tla/CBRD-27430-I10` → `RESULT: OK`, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-I10-20261215-123112-893943`.

| cfg | verdict | distinct / total states | depth |
|---|---|---|---|
| `CrashBlock` | pass | 71300 / 262462 | 33 |
| `CrashBlock.random` | pass | 6221277 / 22730669 | 36 |
| `CrashBlock.scale-3` | pass | 1918011 / 10356929 | 44 |
| `mutant-count-server`, `mutant-attrib-all`, `mutant-user-signal` | violation `LineFromOwnFault` | 113 / 319, 72 / 187, 26 / 32 | 6, 6, 4 |
| `mutant-all-builds` | violation `BlockedMeans` | 1004 / 2801 | 10 |
| `mutant-no-check` | violation `NoBlockedRuns` | 819 / 2222 | 10 |
| `mutant-reset-first` | violation `OwnLineFirst` | 240 / 688 | 7 |
| 6 witnesses (`refused`, `innocent-line`, `unblocked`, `server-half`, `two-lines`, `concurrent-loss`) | each its expected violation | — | 5–14 |
| `CrashBlockInd.apalache-indinv` | pass (Apalache, `IndInv` inductive over every `Th >= 1`, `MaxDeaths`, `RandomFaults`) | — | 1 |

TLAPS 요청 없음. trace-exempt (design before implementation; the implementation adds trace validation).
Spec sha256 (`summary.txt`):

```
db36ddea3489457d64b15d6d00eded7966efdc83f0900e812f1420c2dbcdcde8  CrashBlock.tla
d3e3cc90cca89ab745cc6e4a0eaa14a416a139a04a227df9a64f6c0a39d279ec  CrashBlockInd.tla
dd0ccf51b17306b0b43dd3c249c3638a12723c98d8201cf8eff00a15bd1c60db  CrashBlock.cfg
da73b418ea799544da5453c0960a48bc725c67463a1215ddd1d866a0c626f622  CrashBlockInd.apalache-indinv.cfg
```
