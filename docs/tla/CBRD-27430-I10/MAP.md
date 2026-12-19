# CBRD-27430 I10 — a statement that kills the server again and again is refused

Map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618), ticket
[I10 — 같은 문장이 서버를 거듭 죽일 때 그 문장을 막는다](https://github.com/xmilex-git/workspace/issues/678).
Code: fork branch `cas-fold-v2` at `799d70c342` (worktree `~/dev/cubrid-worktree/cas-fold-v2-678`).

Trace validation: a run of the instrumented build of `7291fb590e` (below, `## Trace validation`).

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

Code: fork `cas-fold-v2` at `799d70c342` plus the I10 commit on `wip/678-crash-block`. The path tests
(`unit_tests/tla_paths/test_crash_block_paths.cpp`, `CBRD-27430-I10/*.path`) drive each row in its thread.

| Model | Code | One step because |
|---|---|---|
| `Start(t, s)` | `cas_function.c` `fn_prepare_internal`, at both prepares (the client's text or its query-replace replacement, and the fallback to the client's text): `cas_server_crash_blocked (effective_sql, effective_size - 1, false)` (`cas_server_support.cpp` `cas_crash_block_find`, then `er_set` of `ER_CRASH_BLOCKED_STATEMENT`) → `prepare_refused` (the request's error as `ux_prepare`'s failures set it), else `CRASH_SQL_BEGIN` publishes the statement (`cas_server_crash_sql_begin`) and `ux_prepare` compiles it; `fn_execute_batch`: `cas_server_crash_blocked (batch, batch_size, true)` → the error, nothing of the batch runs, else the request is published. A refused replacement takes the replace-failure path: -1435 is not transient (`qr_exec_error_tier`), so the rule is disabled and the client's own text is checked and prepared | the table (`cas_Block_table`) is written only by the boot before the first session: one read of constant data; the statement is published only after the check, so a refused statement is never in the thread's crash slot |
| `Enter(t)`, `Exit(t)` | `network_interface_cl.c` `enter_server` / `exit_server`: `fold_request_depth` 0 → 1 and 1 → 0 (thread_local); `fold_in_client_half` reads it | one store of the thread's own variable, read only by its own handler |
| `Finish(t)` | `cas_function.c` `CRASH_SQL_END ()` → `cas_server_crash_sql_end` (the published length cleared) | the handler of the same thread cannot run between the thread's own stores |
| `Fault(t)` | `server.c` `crash_handler` (release, and every signal but SIGABRT on optdebug) or `abort_handler` (SIGABRT on optdebug) entered on the faulting thread; with the disposition already `SIG_DFL`, the kernel ends the process | delivery of the signal |
| `Write(t)` | `error_manager.c` `er_crash_block_record`: a fault of the thread's own (`si_code > 0`, or SIGABRT with `SI_TKILL` from its own pid) calls the hook `cas_server_support.cpp` `cas_server_crash_block_record`: in the client half (`fold_in_client_half`) with a published statement it reads the statement through `cas_server_crash_copy`, hashes its bytes (FNV-1a, 64 bits; before the first NUL, or the whole `execute_batch` request) and makes one `write ()` of the whole line to the descriptor the boot opened, or, when the boot found no record, to one it opens itself (`open` with `O_CREAT`, async-signal-safe) (`O_APPEND` either way), then `fsync`; step site `block.write` | one `write ()` of a line shorter than a page: a process that dies after it returned has the whole line in the file; a death before it has none of it |
| `Reset(t)` | `error_manager.c` `er_crash_set_default`, after `er_crash_block_record`: `os_set_signal_handler (sig, SIG_DFL)`; step site `block.reset`. `crash_handler` calls `er_crash_set_default`; `abort_handler` calls `er_crash_block_record` at its start and sets `SIG_DFL` later (after its 30 s park of a second abort, or after the dump) | one `sigaction` |
| `Return(t)` | `crash_handler` returns after `er_print_crash_callstack` (I9's dump included); the faulting instruction runs again under `SIG_DFL` (`abort_handler`: `abort ()` under `SIG_DFL`) | the process ends |
| `UserSignal(t)` | `er_crash_block_record` with `si_code <= 0` other than the thread's own `abort ()`: no line (`crash_handler` returns at once on `si_code <= 0` but for SIGABRT) | (only the mutant writes) |
| `Kill` | `kill -9`, the OOM killer, `_exit` of a fatal-error path (`logpb_fatal_error`), power loss | no handler runs |
| `Boot` | `cas_server_support.cpp` `cas_server_speaker_boot_init` (from `adoption.cpp` `start`, before its accept thread admits a session) → `cas_server_crash_block_boot`: the path `<log_Path>/<log_Prefix>_crash_block`, the build `<rel_version_string>-<rel_build_type>` (a space as `_`), then `cas_crash_block_load`: lines of this build counted per hash, the hashes with `CAS_CRASH_BLOCK_LIMIT` (2) lines into the sorted table, each written to the error log (`ER_NOTIFICATION_SEVERITY`), an existing record opened for the handler (a missing one is not created: its first line makes it); then `er_set_crash_block_hook` | the server's boot thread before any session thread |
| `Delete(s)` | the operator edits the record file while the server is down | outside the server |
| `Upgrade` | the operator starts another build (the line's build field differs) | outside the server |
| (record lifetime) | `log_page_buffer.c` `logpb_delete` (`cubrid deletedb`, and `createdb` over an old database) removes `<log_Path>/<log_Prefix>_crash_block` (`file_io.c` `fileio_make_crash_block_name`) with the database's other files: a database created again under the name starts with an empty record | outside the model (no server runs) |

## Fault model

| Fault | Where | Model |
|---|---|---|
| error return | the handler's `open` of a missing record, or `write` / `fsync` of the line fail (disk full, I/O error): no line, the server dies as without I10 | not modeled: same as a lost line (Q8's accepted limit: blocked one death later or not at all) |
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
| a statement that may give a password | I9 does not publish it (`cas_function.c` `crash_sql_may_hold_password`: `password`, `dblink` in the text), so its thread has no statement for the handler | no line: a published-statement precondition of `Write` (Q9's class: not covered) |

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

## Trace validation

The scratch worktree `cas-fold-v2-678-trace` (`7291fb590e` with `tools/fold-v2/harness/r678/trace/instrument.py`
applied: added lines only) logs a `TLATRACE` event inside each step: `Boot` at the end of `cas_crash_block_load`
(the build, the refused hashes), `Start` where a statement is published (`cas_server_crash_sql_begin`, r=0) or
refused (`cas_server_crash_blocked`, r=1), `Enter` / `Exit` at `fold_request_depth` 0 → 1 and 1 → 0 of a thread with
a published statement, `Finish` at `cas_server_crash_sql_end` of a published statement, `Fault` / `Write` (w = a
line written) around the hook in `er_crash_block_record`, `Reset` after `SIG_DFL` in `er_crash_set_default`,
`Return` before `crash_handler` returns; seq starts at the boot's time in microseconds, so successive server
processes order. `tools/fold-v2/harness/r678/trace/run.sh` (optdebug, real faults by gdb) writes `Kill` and `Delete`
itself: boot; S1 runs; S1's compile faults in the client half twice (cub_master starts the server again each time);
S1 refused, S2 runs; S2's execution faults in the server half; kill -9; S1's lines removed; boot; S1 runs; stop.
`traces/convert.py` numbers threads, statements and builds by first appearance (4 threads, 2 statements, 1 build).

| cfg | run | verdict |
|---|---|---|
| `CrashBlockTrace.witness-trace-run` | `traces/run.log` (103 events: Boot 5, Start 11, Enter 33, Exit 32, Finish 7, Fault 3, Write 3 (w=1 twice, w=0 once), Reset 3, Return 3, Kill 2, Delete 1) | accepted (depth 104) |
| `CrashBlockTrace.reject-server-half-line` | the server-half fault's Write flipped to w=1 | refused at the flipped event (depth 72) |
| `CrashBlockTrace.reject-refused-ran` | the refusal's Start flipped to r=0 | refused at the flipped event (depth 38) |
| `CrashBlockTrace.reject-reset-first` | the first crash's Reset moved before its Write (seq swapped) | refused (depth 28) |

Not in a recorded run: `Upgrade` (a second build on the same database; the operator's action outside the server,
covered by the path test of `witness-unblocked` and `mutant-all-builds`, which load the record under two build
names) and `UserSignal` (mutant-only). The run makes one fault per server lifetime: a fault under the default
action ends the process with no handler and logs nothing.

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_crash_block_paths.cpp` with `CBRD-27430-I10/CrashBlock.<cfg>.path` (generated by
`tools/tla/tla2path` from the run of `## Result

2026-12-15 `tools/tla/tla-check docs/tla/CBRD-27430-I10` → `RESULT: OK`, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-I10-20261215-140957-1615254` (after the implementation: the mutant
branches of `attrib_all` and `UserSignal` count their lines in `lines` as the code writes them, which the path tests
showed; the design's record run was `CBRD-27430-I10-20261215-123112-893943`).

| cfg | verdict | distinct / total states | depth |
|---|---|---|---|
| `CrashBlock` | pass | 71300 / 262462 | 33 |
| `CrashBlock.random` | pass | 6221277 / 22730669 | 36 |
| `CrashBlock.scale-3` | pass | 1918011 / 10356929 | 44 |
| `mutant-count-server`, `mutant-attrib-all`, `mutant-user-signal` | violation `LineFromOwnFault` | 114 / 321, 77 / 203, 26 / 32 | 6, 6, 4 |
| `mutant-all-builds` | violation `BlockedMeans` | 747 / 1977 | 10 |
| `mutant-no-check` | violation `NoBlockedRuns` | 907 / 2487 | 10 |
| `mutant-reset-first` | violation `OwnLineFirst` | 179 / 499 | 7 |
| 6 witnesses (`refused`, `innocent-line`, `unblocked`, `server-half`, `two-lines`, `concurrent-loss`) | each its expected violation | — | 5–14 |
| `CrashBlockTrace.witness-trace-run` | accepted | 104 | 104 |
| `CrashBlockTrace.reject-*` (3) | refused | 38, 28, 72 | — |
| `CrashBlockInd.apalache-indinv` | pass (Apalache, `IndInv` inductive over every `Th >= 1`, `MaxDeaths`, `RandomFaults`) | — | 1 |

TLAPS 요청 없음. Trace validation on the instrumented optdebug build of engine `7291fb590e` (scratch worktree
`cas-fold-v2-678-trace`, `## Trace validation`). Path tests: 24 items pass, `tools/tla/mutant-paths` `RESULT: OK`
(paths generated from run `CBRD-27430-I10-20261215-135124-1483621`, the same `CrashBlock.tla`).
Spec sha256 (`summary.txt`):

```
c2d1ec988db47c8d0de4d5013bcda41508ad1b0e1549bac99c86f4a2618ae31b  CrashBlock.tla
d3e3cc90cca89ab745cc6e4a0eaa14a416a139a04a227df9a64f6c0a39d279ec  CrashBlockInd.tla
3b8e98aec310305a8d47cf3d33b4426bdc635e1e4bc79e6c5caa42093ff50ff2  CrashBlockTrace.tla
01fd3a9aa2ae49544e1cd382c4adeb62c91b1ff8e8786d6cbc476efb77e13b36  CrashBlockTraceData.tla
dd0ccf51b17306b0b43dd3c249c3638a12723c98d8201cf8eff00a15bd1c60db  CrashBlock.cfg
da73b418ea799544da5453c0960a48bc725c67463a1215ddd1d866a0c626f622  CrashBlockInd.apalache-indinv.cfg
```
