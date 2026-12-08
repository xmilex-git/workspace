# CBRD-27430 files — the files of a remote loaddb / unloaddb are the tool host's

Map ticket [원격 지정(db@host)의 loaddb·unloaddb 파일 처리](https://github.com/xmilex-git/workspace/issues/693),
part of [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). On develop `cubrid loaddb db@otherhost` and
`cubrid unloaddb -C db@otherhost` read and write the files of the host the command runs on. In the fold the
utility runs inside the server, and for a local tool the server opens the files itself (ADR 0083 decision 23).
A session that came through `cub_master` must not open a path its tool names (`docs/tla/CBRD-27430-remote` A7),
so its file operations travel on the session's connection: inside the utility request the server sends a file
operation frame (open, read at an offset, write, close, remove, access check), the tool does it on its own host
and answers, as a prompt is asked and answered today (decision 19).

This directory is the design's ledger (grill-with-tla) and, since the implementation (fork `cas-fold-v2`), the
model of its code: `ToolFilesTrace` checks runs the instrumented build recorded. Modules: `ToolFiles`, the sharing of the session's
connection by the session's thread and unloaddb's writer thread, against a tool that dies, a tool that stops
answering, an interrupt and a failed write on the tool's host; `ToolPaths`, the decision table of which
operation the tool does when the server asks for it. The admission half (such a session runs these requests and
the server opens no path for it) is `RemoteAdmit` A7 and A8 in `docs/tla/CBRD-27430-remote`.

Design: code read at fork `cas-fold-v2` `26f2e65d2c`. Implementation: the refinement map below names the code of
the implementing commit (the last section).

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `FrameWhole` | safety | The tool reads whole frames: no frame of one thread starts inside a frame of another, and none follows a frame that was given up half sent. | #693 "실어 나르는 형식과 흐름 제어 … 스레드 여러 개"; `csql_wire.c` `wire_roundtrip` parses one frame at a time and ends on a framing error |
| C2 | `AnswerToAsker` | safety | The answer of a file operation is read by the thread that asked for it. | #693 Question ("세션 스레드와 도구가 한 접속을 나눠 쓰는 일"); ADR 0083 decision 19 (the server waits for the tool's answer frame) |
| C3 | `NoStaleParse`, `AlignedAtEnd` | safety | The session reads no late answer as its next request: a request that ends without having given up a wait leaves nothing on the connection, and one that gave up ends its session. | `cas_csql.cpp` `fn_csql_request`: a request whose wire gave up returns `FN_CLOSE_CONN` (after its last reply, or after the socket's `shutdown` when a frame went out in part) |
| C4 | `StopsAtFailedWrite` | safety | After a write failed on the tool's host no further write is sent for that file. | develop: `unload_object_file.c` `write_object_file` (`ER_IO_WRITE` -> `error_occurred`); #693 resolution ("stdout, stderr, 종료 코드, 생기는 파일이 develop과 같다") |
| C5 | `QuietAfterEnd` | safety | Nothing is sent on the connection after the request's final frame. | `docs/tla/CBRD-27430-U2` C1, C2 (the session's thread joins the threads it started before it leaves); `cas_csql.cpp` `csql_reply_chunks` is the request's last write |
| C6 | `AllDelivered` | safety | Without an error every block the session's thread queued is in the tool's file when the request is over. | `docs/tla/CBRD-27430-U2` C3 `AllWritten`; #693 resolution (the files' contents equal develop's) |
| C7 | `Ends` | liveness | The request ends, with the tool doing each operation it was sent or going away. | ADR 0083 decision 8 ("도구가 죽으면 서버는 그 작업을 중단하고 롤백한다"); `docs/tla/CBRD-27430-U2` C5 |
| C8 | `InterruptEnds` | liveness | An interrupted request (the tool's Ctrl-C, killtran, the server's stop, the hang-up watch) ends whatever the tool does. | ADR 0083 decision 8 (Ctrl-C stops the server's work); develop: killtran ends the transaction of a client that is stopped |
| C9 | `OnlyOwnFiles` | safety | The tool does a file operation only on a file its own command line names: an input it named, a file its list of schema files names, `unloaddb.cfg` of its directory, a name with its output prefix in its output directory. | round 1 Q5 (orchestrator 2026-12-08, by `principles.md` "CAS fold keeps develop's behavior": security stays as develop has it); develop's client opens its files itself (`load_db.c` `loaddb_internal`, `unload_object.c` `open_object_file`) |
| C10 | `InputsNotWritten` | safety | A file the command line names for reading is never written or removed. | the same answer; develop opens them `"r"` / `"rb"` (`load_db.c`'s `fopen` of the schema, index and trigger files, `unload_object.c` `get_requested_classes`) |
| C11 | `OwnFilesServed` | safety | Every operation develop's utility does on those files is done: the check refuses nothing but a path of no class and a write to an input. | #693 resolution (the same files as develop) |
| C12 | `HashNotOnTool` | safety | The pages of unloaddb's hash file never travel: for the path `--hash-file` names the tool creates and removes the name, no more, and the hash file is the server's own temporary file. | round 1 Q6 (user 2026-12-08: "서버 임시 영역 … --hash-file로 준 경로는 도구가 만들 수 있는지만 확인해 develop의 오류를 지킨다"); `file_hash.c` `fh_create` (a work file read and written a page at a time) |

Not claimed here: what the files contain byte for byte, their modes and the messages (the gate compares them with
develop's), the speed of the transfer, and the order of rows in an object file (any order, as before the move).

## Refinement map

Code at the implementing commit (the last section); `cas_csql.cpp` is `src/broker/cas_csql.cpp`, `util_cs.c`
`src/executables/util_cs.c`.

| Model step / variable | Code site | One step because |
|---|---|---|
| `Issue`, `kind` | `util_cs.c` `util_tool_op` and its callers: `util_tool_fopen` (the streams of `util_server_fopen`: `unload_schema.c`'s output files, `unload_object.c`'s log and class list, `load_db.c`'s schema, index and trigger files, `load_common.cpp` `tool_ifstream` for the object file and the ignored classes), `util_server_open` / `util_server_write` / `util_server_close` (the object file: `unload_object.c` `open_object_file`, `close_object_file`, `unload_object_file.c` `write_object_file`), `util_server_remove`, `util_server_access`, `util_server_create_check`; an output frame is `cas_csql.cpp` `csql_send_partial` | the calling thread alone decides it |
| `Begin`, `mtx` | `cas_csql.cpp` `csql_tool_wire::mutex`, taken by `csql_tool_file_op` (the frame and its answer), `csql_send_partial` and `csql_capture_ask` | a mutex (recursive: `csql_capture_ask` sends its frame through `csql_send_partial`) |
| `Head` | `csql_wire_send`: the look at `gave_up` before the first byte | under the mutex |
| `Body`, `mid` | `csql_wire_send`: `send` of the frame's parts until all went out; a frame larger than the socket buffer goes out in parts | under the mutex; split from `Head` so that a second sender can land in between (`mutant-no-mutex`) |
| `Wait` | `csql_tool_file_op`: `csql_wire_recv` of the answer's head, status and data | under the mutex |
| `Eof` | `csql_wire_recv`: `recv` returns 0 or an error (the tool is gone; a kill shut the session's read side down, `adoption.cpp` `registry_shutdown_session`) | under the mutex |
| `Abandon`, `AbandonSend` | `csql_wire_wait`: `poll` for a second, then `logtb_is_interrupted_tran` of the request's transaction; called by `csql_wire_recv` and by `csql_wire_send` when the socket takes no more | under the mutex; the flag is read between two polls |
| `poisoned` | `csql_tool_wire::gave_up`, written by `csql_wire_send` and `csql_wire_recv` | under the mutex |
| `downTorn` | `csql_tool_wire::torn`, written by `csql_wire_send` when a send failed or was given up | under the mutex |
| `ToolDo` | `csql_wire.c` `wire_roundtrip`'s chunk loop: `CAS_CSQL_CHUNK_FILE` -> `wire_file_op`, answered with `wire_write_exact` | the tool reads frames on one thread |
| `ToolDie` | the tool's process ends, its host or the network goes away | kernel |
| `Hangup` | `cas_csql.cpp` `csql_hangup_watch` (`POLLRDHUP` -> `logtb_set_tran_index_interrupt`) | its own thread |
| `Interrupt` | `adoption.cpp` `handle_cancel` (the tool's Ctrl-C on a second connection), killtran (`log_tran_table.c` `logtb_slam_transaction`, which also shuts the read side down: `Eof`), the server's stop | one flag write |
| `SOpen`, `SPreOp`, `SRunLog`, `SClose`, `SPostOp` and their `R` steps | the session thread's file operations in the utility's order: `unloaddb.c` `unloaddb_server_request` -> `unload_object.c` `extract_objects` (`get_requested_classes`, `open_object_file`, the log's `fopen`, `process_class`, `close_object_file`, the log's `fclose`), `load_db.c` `loaddb_load` | the session's thread |
| `SRunEnq`, `SEnq`, `q` | `unload_object_file.c` `text_print_request_flush` -> `write_block_queue::enqueue`, tried again until `error_occurred` (`docs/tla/CBRD-27430-U2` `SSelfEnq`, `SRest`) | one queue lock section per try |
| `SRunOut` | `csql_capture_write` past `CSQL_CAPTURE_FLUSH`, `csql_capture_send_now` (`unload_object.c`'s verbose gauge, `load_db.c` `print_log_msg`) -> `csql_send_partial` | the session's thread |
| `SRunIntr`, `err` | `error_occurred` set where the unload reads the interrupt | one store |
| `SRunTerm`, `SJoin`, `wterm` | `unload_object.c` `process_class`: `writer_thread_proc_terminate = true`, `pthread_join` (`CBRD-27430-U2` `SWriterTerm`, `SJoinWriter`) | one store; the join returns after the thread ended |
| `SEnd`, `ended` and the final frame's `Begin` / `Head` / `Body` | `cas_csql.cpp` `fn_csql_request`: `csql_reply_chunks` and the dispatcher's write of the reply (`cas_dispatch.c`), after the utility's threads were joined; for a wire that gave up the reply ends with `CAS_CSQL_CHUNK_LOST`, and for one whose frame went out in part there is no reply (`shutdown` of the socket) | the session's thread |
| `SEndR`, `closed` | `fn_csql_request`: `FN_CLOSE_CONN` for a wire that gave up (`goto mem_error` after the `shutdown` for a torn one: the dispatcher closes a connection whose reply is an error), else `FN_KEEP_CONN` | the session's thread |
| `NextRead` | `driver_session.cpp` `run`: the read of the next request | the session's thread |
| `WDeq`, `WWrR`, `WExit` | `unload_object.c` `unload_writer_thread`: dequeue, `unload_object_file.c` `write_object_file` -> `util_server_write`, the terminate flag (`CBRD-27430-U2` `WLoop`, `WFlush`, `WExit`); the writer has the session thread's wire from `unload_server_thread` (`csql_tool_wire_set`) | one queue lock section; the write is the frame |
| `SPump`, `WHandR`, `hand` | the option `Carrier = "session_only"` only: no code | not taken |
| `fbad`, `fileBlocks` | the tool host's file | ghost |

`ToolPaths`: `util` is the tool (`load_db.c` `loaddb_thin`, `unloaddb.c` `unloaddb_thin`), `op` what the chunk asks
(`csql_wire.c` `wire_file_op`), `cls` what the tool's checker says of the path: `loaddb_thin_file` (the files its
arguments name and the ones its list of schema files names: `CSQL_WIRE_FILE_INPUT`), `unloaddb_thin_file` (the
class list: `INPUT`; a name with the output prefix in the output directory: `OUTPUT`; the path of `--hash-file`:
`WORK`), `CSQL_WIRE_FILE_OTHER` for anything else; `Decide` is `wire_file_op`'s refusal with `EACCES`. `config`
(`unloaddb.cfg`) has no code: `read_unload_cfg` is compiled out (`USE_CFG_FILE_TUNNING_TEST`), so the tool refuses
that path as any other.

loaddb has no second thread on the connection: its files are read by the session's thread before the writer's
start (`SPreOp`), which is this module with a writer that has nothing to write (`NB = 0`).

## Fault model

| Fault | Modeled | How / why not |
|---|---|---|
| error return (a file operation fails on the tool's host: no space, no permission, no such file) | yes | `ToolDo` answers an error for a write (`f`), `SOpenR` / `SLogR` / `SCloseR` / `WWrR` take it |
| interrupt / query cancel | yes | `Interrupt` at any point; `Abandon`, `AbandonSend`, `SRunIntr` |
| the tool is killed, its host or the network goes away | yes | `ToolDie` at any point, `Eof`, the failed send in `Head` / `Body`, `Hangup` |
| a tool that is alive and does not read or answer | yes | no fairness on `ToolDo` in `FairSpec` (C8) |
| spurious wakeup | not applicable | the waits are `poll` loops re-checked by their condition |
| lock timeout, deadlock victim, conditional latch failure | not applicable | the model has no lock or latch; an error of the unload itself is `err` |
| OOM | yes | as an error of the thread that takes it: `err` |
| server crash / `kill -9` | no | the server keeps no file of a remote tool; the tool reads EOF |
| server stop | yes | `Interrupt` (`adoption.cpp` `stop` shuts the session's socket down, the read fails: `Eof`) |
| concurrent DML, vacuum, checkpoint, HA log apply, nested statement | not applicable | the model is the connection's use; what the unload reads is U2's, unchanged |

Environment assumption of C7 only: a tool that is not gone does the operation it was sent (`WF_vars(ToolDo)`,
`FairToolSpec`); it is a question of round 1 (Q4). C8 assumes nothing of the tool. The server's own threads go
on (`WF_vars(SNext)`, `WF_vars(WNext)`, `WF_vars(Hangup)`); the wire mutex is held for one frame and its answer,
and each thread sends a bounded number of frames, so no fair mutex is needed.

## Mutants

| Mutant cfg | Removes | Rejected by |
|---|---|---|
| `ToolFiles.mutant-no-mutex` | the wire mutex | C1 `FrameWhole` |
| `ToolFiles.mutant-end-after-torn` | "no final frame after a frame that was given up half sent" | C1 `FrameWhole` |
| `ToolFiles.mutant-ack-outside-mutex` | the mutex held from the frame to its answer | C2 `AnswerToAsker` |
| `ToolFiles.mutant-no-poison` | "after a wait was given up the connection carries no further operation" | C2 `AnswerToAsker` |
| `ToolFiles.mutant-keep-conn` | the session's close after a request that gave up | C3 `NoStaleParse` |
| `ToolFiles.mutant-ignore-wr-err` | the writer's stop at a failed write | C4 `StopsAtFailedWrite` |
| `ToolFiles.mutant-option-ack-at-close` | (option of round 1 Q1) the answer of every write: a failure is told by the close | C4 `StopsAtFailedWrite` |
| `ToolFiles.mutant-no-join` | the join of the writer before the final frame | C5 `QuietAfterEnd` |
| `ToolFiles.mutant-exit-undrained` | the writer's drain of the queue before it ends | C6 `AllDelivered` |
| `ToolFiles.mutant-option-session-only` | (option of round 1 Q2) the writer's own frames: only the session's thread touches the connection | C7 `Ends` |
| `ToolFiles.mutant-no-abandon` | the look at the interrupt in a wait and in a send | C8 `InterruptEnds` |
| `ToolPaths.mutant-trust-server` | the tool's check of the path | C9 `OnlyOwnFiles` |
| `ToolPaths.mutant-write-inputs` | "a file named for reading is read only" | C10 `InputsNotWritten` |
| `ToolPaths.mutant-hash-on-tool` | "the hash file is the server's": its pages are read back from the tool's host | C12 `HashNotOnTool` |
| `ToolPaths.mutant-refuse-listed` | the files the list of schema files names being the tool's own | C11 `OwnFilesServed` |

## Witnesses

`ToolFiles.witness-done-clean` (every block in the tool's file), `-write-failed` (a write fails and the request
ends with the connection in order), `-given-up` (a wait is given up, the final frame is sent and the session
closes), `-late-answer` (an answer arrives after its wait was given up and the session is closed),
`-tool-died`, `-torn-send` (a frame is given up half sent), `-contended` (the session's thread wants the mutex
while the writer waits for an answer).
`ToolPaths.witness-refused` (a path of no class is refused), `-output-written`, `-listed-read`,
`-hash-checked` (the tool creates the name `--hash-file` gives).

## Dead expressions

| Lines | Why |
|---|---|
| ToolFiles.tla:191, ToolFiles.tla:192, ToolFiles.tla:193 | `Issue` as `SPump` calls it: the option `Carrier = "session_only"` only (the other callers fire) |
| ToolFiles.tla:197, ToolFiles.tla:198, ToolFiles.tla:199, ToolFiles.tla:244, ToolFiles.tla:245, ToolFiles.tla:246, ToolFiles.tla:247 | `Body`'s branch of a write nobody answers, and `Fin` as it calls it: the option `Ack = "close"` only (`mutant-option-ack-at-close`) |
| ToolFiles.tla:203 | `Begin` without the mutex: `mutant-no-mutex` only |
| ToolFiles.tla:236, ToolFiles.tla:296 | a second operation and a second answer on the connection: `mutant-ack-outside-mutex` only (`IndInv` `OneOut`: one operation is out at a time) |
| ToolFiles.tla:422, ToolFiles.tla:423, ToolFiles.tla:427, ToolFiles.tla:428, ToolFiles.tla:429, ToolFiles.tla:483, ToolFiles.tla:494, ToolFiles.tla:495, ToolFiles.tla:496, ToolFiles.tla:497 | `SPump`, `SPumpR`, the hand-over branch of `WDeq`, `WHandR`: the option `Carrier = "session_only"` only (`mutant-option-session-only`) |
| ToolFiles.tla:464, ToolFiles.tla:465 | `NextRead`: `mutant-keep-conn` only (`IndInv` `EndIsLast`: a request that gave up closed its session) |

## Bounds

`ToolFiles.cfg`: 2 blocks, a queue of 1, one output frame, one log operation, the two threads; scale: 3 blocks,
a queue of 2. `IndInv` by Apalache for 0 to 3 blocks, a queue of 1 or 2, 0 or 1 output frames and log
operations. The option `session_only` is checked at 3 blocks and a queue of 1, the smallest size where the
session's thread finds the queue full while the writer waits for it. Liveness by TLC inside these bounds.
`ToolPaths`: every input combination (2 utilities, 3 operations, their path classes); it has no size to scale.

## Round 1 (2026-12-08)

Decided by the locked rules (ADR 0083, `principles.md` "CAS fold keeps develop's behavior"): a remote session's
files are opened by the tool and a local one's by the server (decision 23 stays for the local socket); every
session that came through `cub_master` is remote, whatever its address; a tool that dies has its request
interrupted and rolled back by the hang-up watch, and its host keeps what was written; no second connection and
no new protocol.

Answered (orchestrator 2026-12-08, by `principles.md` "CAS fold keeps develop's behavior"; R1–R4 accepted):

- Q1 yes: every file operation is answered before the next frame (`Ack = "each"`). develop stops at the failed
  write; `mutant-option-ack-at-close` breaks C4.
- Q2 yes: the writer thread sends its own frames under the wire mutex (`Carrier = "mutex"`). ADR 0083 decision
  28's "only the session's thread writes the request's output stream" stays for the output chunks; the socket
  is shared by the mutex. `mutant-option-session-only` breaks C7 (the session's thread retries a full queue
  while the writer waits for it to send).
- Q3 yes: a wait or a send is given up at the interrupt and such a request closes its session. develop's
  killtran ends the transaction of a client that is stopped (`mutant-no-abandon`, `mutant-keep-conn`,
  `mutant-no-poison`).
- Q4 yes: C7's environment assumption, a tool that is not gone does the operation it was sent.
- Q5 yes: the tool opens only the files its own command line names (`ToolPaths`, C9–C11).
- Q6 yes (user 2026-12-08): for a remote session unloaddb's hash file is the server's own temporary file, and
  the tool only checks that it can create the path `--hash-file` names, so that develop's error for such a path
  stays (`ToolPaths` C12, class `hash`). A spec change for the final gate's list: on develop the file is on the
  tool's host while the unload runs and stays there after a `kill -9` of the tool; in the fold it never holds
  the hash pages.

The frontier is empty after these answers; the orchestrator confirmed the shared understanding (2026-12-08).

## Implementation (2026-12-08)

The implementation (fork `cas-fold-v2`, the commit of `## Result`) is this model's code. What it changed in the
model, each found by measuring develop or by a recorded run the earlier model refused:

- **The final frame after a give-up tells the tool that it lost its server.** As in the design, a connection
  whose wait was given up still carries the request's final frame, and the session is closed after it. What the
  frame says was settled by measuring develop (`7ccb5bc867`) and by the user (2026-12-09): a stopped remote
  `unloaddb` that is `killtran`ned ends with `unloaddb: Your transaction has been aborted by the system due to
  server failure or mode change.`, exit 1, and a remote `loaddb` prints its total line, then `Server no longer
  responding.`, exit 3. So the frame carries what the utility printed and a mark (`CAS_CSQL_CHUNK_LOST`); the
  tool shows the output and ends as a client that lost its server. A load whose tool is lost does not take the
  interrupt for the tool's own (no `interrupt ...` lines), and what a utility writes to its error stream after
  the tool is lost is dropped (`csql_capture_write`). The frame's content is below the model: `Head`, `Body` and
  `SEndR` are the design's. (An implementation of 2026-12-08 that sent no final frame at all lost the load's
  total line and was replaced.)
- **The session thread's file operations around the writer.** The code opens the unload log and reads the class
  list before it starts the writer, and writes and closes the log after it closed the object file: `SPreOp`,
  `SPostOp`. A utility goes on after some failed operations (a log it cannot open), so their result steps set
  `err` or not. An output frame is sent wherever the utility prints (`SRunOut` in `start`, `run`, `end`).
- **Any operation can fail on the tool's host**, not only a write (`ToolDo`): the recorded run `loaderr` (an
  object file the tool cannot read) and `full` (the session thread's own write to a full device) were refused by
  the model that failed writes only. A close after a failed write answers what `close ()` answers (the run
  `wfull`); it tells the failure only in the option `Ack = "close"`.
- `NB = 0` is in `CInit`: a load has a writer with nothing to write.

Trace validation (`ToolFilesTrace`): the instrumented build logs every step on the wire (`Begin`, `Head`, `Body`,
`AbandonSend`, `Wait`, `Eof`, `Abandon`) under the wire's mutex and the request's end (`SEndR`); the utility's own
steps, the tool, the interrupt and the final frame's steps are hidden. Runs (`traces/`, recorded by
`tools/fold-v2/harness/r693/tla/record.sh` on `tools/fold-v2/harness/r693/tla/instrument.py`'s build, every tool
in a network namespace against `db@host`):

| Run | What it is | Events of the fault |
|---|---|---|
| `ok`, `verbose` | unloaddb, two extractors, one class of 4 blocks | 11 operations of the session's thread, 4 writes of the writer |
| `full` | the object file is `/dev/full` | the session thread's own write answers an error (`S Wait res=err`) |
| `wfull` | the tool's file size limit ends the object file at 1.5 MB | the writer's second write answers an error (`W Wait res=err`), no further write |
| `sendstop` | the tool is stopped before the writer's megabyte block, the request is interrupted | `W AbandonSend`, then `Head out=fail` for 3 operations of the session's thread, `SEndR closed=1` |
| `waitstop` | the same with a block that fits the connection's buffers | `W Abandon`, `Head out=fail` x3, `SEndR closed=1` |
| `killed` | the tool is killed (`kill -9`) inside the writer's delay | `W Body out=fail`, `SEndR closed=1` |
| `killtran` | `killtran` of the running unload (the session's read side is shut down) | `W Eof`, `SEndR closed=1` |
| `load` | loaddb of an object file | 7 operations and 2 output frames of the session's thread |
| `loaderr` | loaddb of a file the tool cannot read | the open answers an error |

Rejected: `ok-answer-dropped` (the writer's first answer removed) and `ok-begin-inside` (the writer's first frame
begun while the session's thread waits for an answer).

Not reached by a run: an output frame of the session's thread while the writer works (the verbose gauge sent
none in these runs; `load` has the output frames), so the contention `witness-contended` shows is the model's;
`NextRead` (the mutant `keep_conn` only).

The tool's side of `ToolPaths` (`tools/fold-v2/harness/r693/tla/expected-probe.txt`, the run `probe`: the
instrumented server sends operations the command line did not ask for before the unload's first one): open for
reading and for writing, remove, access and create-check of a path of no argument, open for writing and remove
of the class list, a name below the output prefix's directory (`<prefix>_/../../evil`) and a read of the hash
file's path all answer `EACCES` (-13); the class list opens for reading, a name with the output prefix opens
for writing, and the hash file's name is created and removed (0).

## Result

- 2026-12-08, design: `RESULT: OK`, 33 cfgs (run dir `…/CBRD-27430-files-20261208-161226-1336262`, deleted),
  `ToolFiles.tla` sha256 `db7de2f6…`; shared understanding confirmed (orchestrator: Q1–Q5 by the rules, Q6 the
  user's answer).
- 2026-12-09, implementation: `tools/tla/tla-check docs/tla/CBRD-27430-files` prints `RESULT: OK`, run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-files-20261209-011849-3345138`, 45 cfgs, 0 failed.
  `ToolFiles.cfg` 61009 states (23935 distinct), depth 55; `scale-3` 121497 (47012), depth 64; `liveness-ends`
  (C7, `FairToolSpec`) and `liveness-interrupt` (C8, `FairSpec`) pass at the main bounds; `ToolPaths.cfg` 48
  states. 15 mutants rejected by the property their row names, 11 witnesses reached; `IndInv` inductive by
  Apalache for both modules (`ToolFiles` over the constant ranges of `CInit`, `NB` from 0).
- Trace validation: 10 recorded runs accepted (`witness-trace-*`: `ok` 61 events, `verbose` 61, `full` 41,
  `wfull` 53, `sendstop` 42, `waitstop` 43, `killed` 42, `killtran` 43, `load` 35, `loaderr` 8), 2 corrupted
  runs refused (`reject-ok-answer-dropped`, `reject-ok-begin-inside`). Engine: fork `cas-fold-v2` commit
  `3a9052f037` plus `tools/fold-v2/harness/r693/tla/r693-instrumented.diff` (adds lines only), optdebug,
  `libcubrid.so.11.5` sha256 `b6103235554f0ec7…`. The pushed commit `261b5f5827` differs from it in one thing: the
  two flags of `csql_tool_wire` get their `false` as default values instead of at the point where a remote
  session sets the wire up (a session of the local socket read them unset); the runs were not recorded again.
- sha256: `ToolFiles.tla` `d0b8c1f28338c63d280784fb2ff6fde94325b173e14237d01fd5c2a23dc1b386`, `ToolFilesTrace.tla`
  `5dd60974c38e1b92525fe56a46268b4430a3903161afac08037a24241c250202`, `ToolFilesTraceData.tla`
  `5d627ed4fa3f81191df3e75bdf57d43d41517cc5a3203f5b42ef79542b60925e`, `ToolPaths.tla`
  `7a32a5be16c470099da638d2ff9346c9c5718034793abc43d7ca66899099f6ab`.
- The admission half: `docs/tla/CBRD-27430-remote` `RemoteAdmit` A7 reworded, A8 added (its MAP.md `## Result`).
- TLAPS 요청 없음.
- Not covered: more than one writer thread on the connection at once (unloaddb has one per class, one after the
  other), the bytes and modes of the files and the messages, the content of the last reply of a request that
  gave up (the gate `tools/fold-v2/harness/r693/gate.sh` compares them with develop's), a server crash (the
  server keeps no file of a remote tool).
