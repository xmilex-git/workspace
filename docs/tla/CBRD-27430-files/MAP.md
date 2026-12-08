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

This directory is the design's ledger (grill-with-tla). Modules: `ToolFiles`, the sharing of the session's
connection by the session's thread and unloaddb's writer thread, against a tool that dies, a tool that stops
answering, an interrupt and a failed write on the tool's host; `ToolPaths`, the decision table of which
operation the tool does when the server asks for it. The admission half (such a session runs these requests and
the server opens no path for it) is `RemoteAdmit` A7 and A8 in `docs/tla/CBRD-27430-remote`.

Code read at fork `cas-fold-v2` `26f2e65d2c` (read-only: `git show fork/cas-fold-v2:<path>`).

trace-exempt: a design with no implementation yet; the implementation spec and its recorded runs follow in the implementation step of #693

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `FrameWhole` | safety | The tool reads whole frames: no frame of one thread starts inside a frame of another, and none follows a frame that was given up half sent. | #693 "실어 나르는 형식과 흐름 제어 … 스레드 여러 개"; `csql_wire.c` `wire_roundtrip` parses one frame at a time and ends on a framing error |
| C2 | `AnswerToAsker` | safety | The answer of a file operation is read by the thread that asked for it. | #693 Question ("세션 스레드와 도구가 한 접속을 나눠 쓰는 일"); ADR 0083 decision 19 (the server waits for the tool's answer frame) |
| C3 | `NoStaleParse`, `AlignedAtEnd` | safety | The session reads no late answer as its next request: a request that ends without having given up a wait leaves nothing on the connection, and one that gave up ends its session. | `cas_csql.cpp` `csql_capture_ask` ("the frames no longer line up: the reply ends the request as failed"), which today keeps the connection (`FN_KEEP_CONN`) |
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

A design spec: the rows name where each step will live. Existing code is named at `26f2e65d2c`.

| Model step / variable | Code site | One step because |
|---|---|---|
| `Issue`, `kind` | new: the remote branch of `util_cs.c` `util_server_open` / `util_server_fopen` / `util_server_remove` / `util_server_access` and of the object file's `write` (`unload_object_file.c` `write_object_file`, `unload_object.c` `open_object_file`, `close_object_file`), the reader of `load_common.cpp` `split` and of `load_db.c`'s schema, index and trigger files | the calling thread alone decides it |
| `Begin`, `mtx` | new: a wire mutex of the request, taken by `cas_csql.cpp` `csql_send_partial`, `csql_capture_send_now`, `csql_capture_ask` and the file operation | a mutex |
| `Head`, `Body`, `mid` | `net_write_stream` of one frame (`csql_send_partial`'s single write of the framed bytes); two steps because a frame larger than the socket buffer goes out in parts | under the mutex; split so that a second sender can land in between (`mutant-no-mutex`) |
| `Wait` | the answer's read, as `csql_capture_ask`'s `read_exact` | under the mutex |
| `Eof` | `read_exact`: `recv` returns 0 or an error | under the mutex |
| `Abandon`, `AbandonSend` | `read_exact`: `poll` for a second, then `logtb_is_interrupted`; the same loop around the send | under the mutex; the flag is read between two polls |
| `poisoned`, `downTorn` | `csql_capture_cookie.overflow` ("the client is gone; the final reply fails the same way"), read under the wire mutex | written and read under the mutex |
| `ToolDo` | `csql_wire.c` `wire_roundtrip`'s chunk loop: a file operation chunk is done on the tool's own descriptor and answered with `wire_write_exact`, as `CAS_CSQL_CHUNK_PROMPT` is | the tool reads frames on one thread |
| `ToolDie` | the tool's process ends, its host or the network goes away | kernel |
| `Hangup` | `cas_csql.cpp` `csql_hangup_watch` (`POLLRDHUP` -> `logtb_set_tran_index_interrupt`) | its own thread |
| `Interrupt` | `adoption.cpp` `handle_cancel` (the tool's Ctrl-C on a second connection, R1 of `CBRD-27430-remote`), killtran, the server's stop | one flag write |
| `SOpen` .. `SClose` | `unloaddb.c` `unloaddb_server_request` -> `unload_object.c` `extract_objects`: `open_object_file`, `process_class`, the unload log's `fprintf`, `close_object_file` | the session's thread |
| `SRunEnq`, `SEnq`, `q` | `unload_object_file.c` `text_print_request_flush` -> `write_block_queue::enqueue`, tried again until `error_occurred` (`docs/tla/CBRD-27430-U2` `SSelfEnq`, `SRest`) | one queue lock section per try |
| `SRunOut` | `csql_capture_write` past `CSQL_CAPTURE_FLUSH`, `csql_capture_send_now` | the session's thread |
| `SRunIntr`, `err` | `error_occurred` set where the unload reads the interrupt | one store |
| `SRunTerm`, `SJoin`, `wterm` | `unload_object.c` `process_class`: `writer_thread_proc_terminate = true`, `pthread_join` (`CBRD-27430-U2` `SWriterTerm`, `SJoinWriter`) | one store; the join returns after the thread ended |
| `SEnd`, `ended` | `cas_csql.cpp` `fn_csql_request`: `csql_reply_chunks` and the dispatcher's write of the reply | the session's thread |
| `SEndR`, `closed` | `fn_csql_request` returning `FN_CLOSE_CONN` for a request that gave up (today `FN_KEEP_CONN`) | the session's thread |
| `NextRead` | `driver_session.cpp` `run`: the read of the next request | the session's thread |
| `WDeq`, `WWrR`, `WExit` | `unload_object.c` `unload_writer_thread`: dequeue, `unload_object_file.c` `write_object_file`, the terminate flag (`CBRD-27430-U2` `WLoop`, `WFlush`, `WExit`) | one queue lock section; the write is the frame |
| `SPump`, `WHandR`, `hand` | the option `Carrier = "session_only"` only: no code | not taken |
| `fbad`, `fileBlocks` | the tool host's file | ghost |

`ToolPaths`: `util`, `op`, `cls` are what the new file operation chunk of `csql_wire.c` `wire_roundtrip` reads
from the frame and from the tool's own arguments (`load_db.c` `loaddb_thin`'s `load_args`, `unloaddb.c`
`unloaddb_thin`'s names); `Decide` is the check before the operation is done. A design row: no code yet.

loaddb has no second thread on the connection: its files are read by the session's thread (`load_db.c`
`loaddb_load`, `load_common.cpp` `split`), which is this module with the writer never started.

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
| ToolFiles.tla:188, ToolFiles.tla:189, ToolFiles.tla:190 | `Issue` as `SPump` calls it: the option `Carrier = "session_only"` only (the other callers fire) |
| ToolFiles.tla:194, ToolFiles.tla:195, ToolFiles.tla:196, ToolFiles.tla:241, ToolFiles.tla:242, ToolFiles.tla:243, ToolFiles.tla:244 | `Body`'s branch of a write nobody answers, and `Fin` as it calls it: the option `Ack = "close"` only (`mutant-option-ack-at-close`) |
| ToolFiles.tla:200 | `Begin` without the mutex: `mutant-no-mutex` only |
| ToolFiles.tla:233, ToolFiles.tla:292 | a second operation and a second answer on the connection: `mutant-ack-outside-mutex` only (`IndInv` `OneOut`: one operation is out at a time) |
| ToolFiles.tla:388, ToolFiles.tla:389, ToolFiles.tla:393, ToolFiles.tla:394, ToolFiles.tla:395, ToolFiles.tla:449, ToolFiles.tla:460, ToolFiles.tla:461, ToolFiles.tla:462, ToolFiles.tla:463 | `SPump`, `SPumpR`, the hand-over branch of `WDeq`, `WHandR`: the option `Carrier = "session_only"` only (`mutant-option-session-only`) |
| ToolFiles.tla:430, ToolFiles.tla:431 | `NextRead`: `mutant-keep-conn` only (`IndInv` `EndIsLast`: a request that gave up closed its session) |

## Bounds

`ToolFiles.cfg`: 2 blocks, a queue of 1, one output frame, one log operation, the two threads; scale: 3 blocks,
a queue of 2. `IndInv` by Apalache for 1 to 3 blocks, a queue of 1 or 2, 0 or 1 output frames and log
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

## Result

Design spec verified and the shared understanding confirmed (2026-12-08, orchestrator: Q1–Q5 by the rules, Q6
the user's answer). The implementation, a later session of #693, refines it.

- 2026-12-08: `tools/tla/tla-check docs/tla/CBRD-27430-files` prints `RESULT: OK`, run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-files-20261208-161226-1336262`, 33 cfgs, 0 failed.
  `ToolFiles.cfg` 39033 states (15893 distinct), depth 56; `scale-3` 80454 (32254), depth 65; `liveness-ends`
  (C7, `FairToolSpec`) and `liveness-interrupt` (C8, `FairSpec`) pass at the main bounds; `ToolPaths.cfg` 48
  states. 15 mutants rejected by the property their row names (two of them the options of Q1 and Q2 that were
  not taken), 11 witnesses reached; `IndInv` inductive by Apalache for both modules (`ToolFiles` over the
  constant ranges of `CInit`).
- sha256: `ToolFiles.tla` `db7de2f606f66d5402cb421ab7e7c1ebc2378c3a6de8b18fb2403d310fd6059c`, `ToolPaths.tla`
  `7a32a5be16c470099da638d2ff9346c9c5718034793abc43d7ca66899099f6ab`.
- The admission half: `docs/tla/CBRD-27430-remote` `RemoteAdmit` A7 reworded, A8 added (its MAP.md `## Result`).
- Trace validation: trace-exempt (a design with no implementation yet).
- TLAPS 요청 없음.
- Not covered: more than one writer thread on the connection (unloaddb has one per class), the bytes and modes
  of the files and the messages (the gate compares them with develop's), and develop's own behavior at Ctrl-C, a
  full disk and a killed tool, which is read from the code here and measured in the implementation step.
