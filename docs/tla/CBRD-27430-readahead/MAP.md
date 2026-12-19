# CBRD-27430 #726 — a folded driver session reads a request's header and body with one read

Map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618), ticket
[#726](https://github.com/xmilex-git/workspace/issues/726) (from `#722` candidate 4). A folded session read each
request with two `read_buffer ()` calls, the 8-byte header and then the body, each a `poll` and a `read`. The change
gives `read_buffer ()` a per-connection read-ahead (`SERVER_MODE` only): a read smaller than the read-ahead asks the
socket for as much as the read-ahead holds, and the connection's next reads take what came past the bytes asked for
before the socket is polled again. A request that arrived whole costs one `poll` and one `read`.

Code: fork branch `cas-fold-v2` `bc79852a37` (the #726 change in `src/broker/cas_network.c`); line numbers below are at
that commit.

## Relationship to B1b AutoSession and the stream models

- **B1b `AutoSession`** (`docs/tla/CBRD-27430-B1b`): its `WakeSeen` (the poll returns the wake descriptor of a yielded
  session) and `Request` (`registry_auto_begin_request`) are this model's `PollWake` and `Begin`; its `Top`
  (`registry_auto_ready`) is `Top`; its seat and reset yields are `Yield`. AutoSession treats a request as one step
  and has no bytes; this model splits the request into the reads that carry it, with the read-ahead between them, and
  checks that B1b's C6 (a request that arrives after the yield is not executed) still holds when the request was
  read before the yield and waits in the read-ahead: the buffered header never reaches the poll's wake check, so
  `registry_auto_begin_request` is its only guard (mutant `no_begin_check`).
- **B1b C4** (a session thread starts with no state of another session): the read-ahead is thread-local state;
  `net_session_reset` (`driver_session_thread_reset`, `adoption.cpp:1644`) empties and frees it, and the optdebug
  TLS-block check at the thread's reset (`tls_check_end`) fails on a read-ahead variable left set. Claim C2 here.
- **stream `StreamOwnership` C2** (no yield while an upload, a download handle or a transaction-tied result is
  open): an open stream keeps `connection_is_detachable ()` false, which this model's `InTran` stands for (no idle
  wait, no wake descriptor). Stream requests are ordinary requests on the wire: the read-ahead serves them in order
  whatever their boundaries.

## Claim and sources

The ticket names the decisions the model makes (body of #726 "동시성 판정"); the orchestrator's hand-off (2026-12-16)
says to decide them with the model and ask only what develop's behaviour and the existing mechanisms leave open.
None was left open:

| # | Claim | Source |
|---|---|---|
| C1 | Every read hands out exactly the bytes asked for, the next ones of the connection's stream, none skipped or lost, whether they come from the read-ahead or the socket; for a driver that follows the protocol (a tool's answer only after its prompt), `cas_csql`'s own reads from the socket find the read-ahead empty. | #726 body ("버퍼의 남은 바이트"); `cas_csql.cpp:345` `csql_wire_recv`, `:657` `read_exact` read the socket past `read_buffer` |
| C2 | The read-ahead holds only bytes of the connection the thread serves: a connection's end empties it, so the next connection on the thread (a resume included) starts with it empty. | #726 body ("재개 때 버퍼의 남은 바이트를 비울 것인가"); B1b C4 |
| C3 | The thread never waits in `poll` while the read-ahead holds bytes. | #726 body (a request already read must not wait for the next packet); `is_ssl_data_ready`'s precedent for SSL's own buffer (`cas_network.c:704`) |
| C4 | A request whose header was read after the session was yielded is not run, whether the header came from the socket or from the read-ahead; the connection ends as CHANGE CLIENT. A yield is not held back by bytes in the read-ahead: the yield closes the driver's socket (`driver_session.cpp:1515`), so bytes in the read-ahead and bytes in the socket's buffer are dropped alike and the driver sends the request again, as it does today for a request the kernel holds (B1b `witness-lost-request`). | #726 body ("버퍼에 바이트가 남아 있는 동안에는 양보와 떼어 냄을 금지할 것인가"); B1b C6 |
| C5 | A request small enough for one read (header and body within the read-ahead) that is whole in the socket when its header read first polls costs one `poll` and one `read`. | #726 body and the `#722` measurement (3 polls and 2 reads per request today) |

Decisions the claims fix (none needed the user):
- Yield with bytes in the read-ahead: allowed (C4). The only path that gives the socket back to a broker,
  `registry_return_connection` (`driver_session.cpp:1492`), is taken before `request_loop` (`:1267` vs `:1380`):
  nothing was read through `read_buffer` yet, the read-ahead is empty (the TLS check at the previous session's
  reset).
- Resume: the read-ahead is the connection's, emptied at its end (C2); a resume never carries one.
- SSL: the TLS record buffer sits below the read-ahead and is read only through it, a FIFO like the socket's; the
  read-ahead calls `cas_ssl_read` with its size, and `is_ssl_data_ready` is consulted only when the read-ahead is
  empty.
- A read of at least the read-ahead's size (a body past it, `CAS_REQUEST_BODY_KEEP_MAX`'s 64 KB and more) reads
  exactly what is asked into the caller's memory, after the read-ahead's leftover.
- Out of scope: `cub_cas` and the gateway (`cas_cgw.c`) keep develop's read (`#if defined (SERVER_MODE)`).

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `Top` | `request_loop` (`driver_session.cpp:546`): `registry_auto_ready ()` when `connection_is_detachable ()`, then `cas_process_request` → `net_read_int_keep_con_auto` (`cas_conn_helpers.c`) → `net_read_header` | the thread's own binding; the store is one atomic (B1b `Top`) |
| `Serve` | `read_buffer` (`cas_network.c:672-680`): `net_read_ahead_pos < net_read_ahead_len`, the copy of `MIN (size, len - pos)` bytes; site `cas.read.ahead` | thread-local state |
| `EnterPoll` | `read_buffer` reaches the poll (`:701`, site `cas.read.poll`) with the read-ahead empty | thread-local state |
| `PollWake` | the poll returns the wake descriptor; the eventfd read; `registry_auto_is_yielded ()` (`:748`): CHANGE CLIENT (`return -1`) or the retry | B1b `WakeSeen` |
| `PollData` | the poll returns the socket readable; `net_read_into_ahead` (`:603-644`): a read of `net_read_ahead_size` bytes into the read-ahead for `size` smaller than it, else of `size` bytes into the caller's buffer; site `cas.read.read` | one `read` system call on the thread's own socket |
| `PollEof` | the same read returns 0 (the peer closed and everything it sent was read) | — |
| `Fail` | `net_error_flag`, `cas_shutdown_signo` (`:659-670`), a poll error, the session timeout (`n == 0`), `cas_csql`'s interrupt; enabled by `Faults` | — |
| `Begin` | `registry_auto_begin_request ()` (`cas_conn_helpers.c:289`, ON path `cas_dispatch.c:562`): compare-and-swap idle → busy, or CON_STATUS_CLOSE_AND_CONNECT | one atomic (B1b `Request`) |
| `Exec` | `cas_process_request` reads the body (`net_read_stream`, `cas_dispatch.c`), runs the function, writes the reply; a Tool request (`CAS_FC_CSQL_REQUEST`) asks its tool (`csql_capture_ask`) | the thread's own session |
| `AnsRead`, `AnsEof` | `cas_csql.cpp:657` `read_exact` / `:345` `csql_wire_recv`: poll and `recv` on the session's socket | the thread's own socket |
| `Reset` | `driver_session_run`'s retire (`close (params.client_fd)`, `driver_session.cpp:1515`), then `driver_session_thread_reset` → `net_session_reset` (`cas_network.c:575`): `FREE_MEM (net_read_ahead)`, the counters 0; the pool thread's next session | the thread's own state, between two sessions |
| `Yield` | `handle_reset` (`adoption.cpp:2220`): under `registry_mutex`, `compare_exchange_strong (idle, yielded)` and `wake_session` (`:1130`) | one pass of the channel thread over the registry under `registry_mutex` |
| `SendReq`, `SendAns` | the driver writes `k` units (4 bytes each) to its socket | the environment |
| `ClientClose` | the driver's `shutdown (SHUT_WR)` or close | the environment |
| `c` | the connection the pool thread serves | |
| `bq`, `bc` | `net_read_ahead_len - net_read_ahead_pos`, the connection whose bytes they are (ghost) | |
| `snt`, `rd`, `got` | bytes the driver sent, read out of the socket, handed to the protocol, from the start of the current request (ghosts over the stream) | |
| `st`, `wake`, `outTran` | `session_binding::state`, the eventfd's count, `con_status == CON_STATUS_OUT_TRAN` with nothing tied to the connection (`connection_is_detachable`) | |
| `np`, `nr`, `whole` | polls and reads of the current request, whether the request was whole in the socket at its first poll (ghosts for C5) | |
| `cm`, `cpart`, `cu`, `replied`, `prompted`, `closed` | the driver's position: the message it sends, the bytes of it sent, the last reply, the last prompt, its close | |

Callers of the entry points (code-index `callers`): `read_buffer` — `net_read_stream` and `net_read_to_file` (no
callers); `net_read_stream` — `net_read_header` (both keep-connection readers and the shard path, not compiled into
the server), `cas_process_request` (the body), `net_read_int` (`cas_common_main.c`, not in the server),
`cas_cgw.c` (not in the server); `net_session_reset` — `driver_session_thread_reset` only. Reads of the client
socket past `read_buffer` in the server: `read_full` (`driver_session.cpp:151`, the connect phase before
`request_loop`, nothing buffered yet) and `cas_csql.cpp`'s two (`AnsRead`).

## Properties

| Property | Kind | Claim |
|---|---|---|
| `Delivered`, `AnsInOrder` | safety | C1 |
| `NoCarry` | safety | C2 |
| `NoPollWhileBuffered` | safety | C3 |
| `NoExecAfterYield` | safety | C4 |
| `CostOneRead` | safety | C5 |

## Fault model

| Fault | Where it can fire | In the model |
|---|---|---|
| error return | every `read_buffer` call (`net_error_flag`, poll error, read error) and `cas_csql`'s reads | `Fail` at `read`, `poll`, `ans` |
| interrupt / query cancel | the cancel reaches the server through the control channel, not the socket; `cas_csql`'s read checks `logtb_is_interrupted` | `Fail` at `ans` |
| lock timeout, deadlock victim | no lock is taken on the read path | not applicable |
| conditional latch failure | no page is fixed on the read path | not applicable |
| OOM | the read-ahead's `MALLOC` (`net_read_into_ahead`): on failure every read is a read of exactly `size`, develop's read | not modeled: the model's `no_ahead` mutant is that read, which C1–C4 hold for |
| crash / `kill -9` | nothing durable is written | not applicable |
| spurious wakeup | a wake descriptor readable for a session not yielded (`goto retry_poll`) | `PollWake`'s retry, dead here (`dead-ok` in the spec: a wake is written only after a yield's compare-and-swap) |
| concurrent DML | — | not applicable |
| vacuum | — | not applicable |
| checkpoint, page flush | — | not applicable |
| HA log apply | an HA idle close is a yield (`handle_ha_close`, `adoption.cpp:1179`) | `Yield` |
| nested statement | — | not applicable |
| the peer's close | at any time, mid-request too | `ClientClose`, `PollEof`, `AnsEof` |
| segmentation | the driver's bytes arrive in any split | `SendReq`'s `k` |
| session timeout, shutdown | a header or body wait inside a transaction; any read | `Fail` |
| shard mode (`cas_shard_flag`) | not compiled into the server | not applicable |

Environment assumptions: the driver sends at most one request ahead of the last reply (`Pipe`), never past a Tool
request before its prompt (a csql tool waits for the prompt); a driver that sends more is a client breaking the
protocol, whose own bytes it then reads in another order (no other connection's bytes, C2). No fairness: no claim is
a liveness claim; C3 is the safety form of "a request already read does not wait".

## Mutants

| Mutant | Code it stands for | Expect | Claim |
|---|---|---|---|
| `over_serve` | `Serve` sets `pos = len` after copying `MIN (size, len - pos)` | violation `Delivered` | C1 |
| `no_reset` | `net_session_reset` without the read-ahead lines | violation `NoCarry` | C2 |
| `poll_first` | the read-ahead check after the poll | violation `NoPollWhileBuffered` | C3 |
| `no_begin_check` | `registry_auto_begin_request`'s result ignored | violation `NoExecAfterYield` | C4 |
| `no_ahead` | `net_read_into_ahead` reads exactly `size` (develop's read) | violation `CostOneRead` | C5 |

## Witnesses

| Witness | Outcome |
|---|---|
| `pipelined` | a header handed out by the read-ahead (the request before it brought it) |
| `yield-buffered` | a yield while the next request's header waits in the read-ahead: CHANGE CLIENT, the request not run |
| `split-header` | a header that needs two reads |
| `big-body` | a body of at least the read-ahead's size, read straight into the body buffer |
| `whole` | a request whole in the socket at its first poll, run (C5's premise reached) |
| `second-conn` | a request run on the thread's second connection |
| `eof-mid` | the peer's close in the middle of a request |
| `end-buffered` | a connection that ends with bytes in the read-ahead (C2's premise reached) |

The witness and mutant cfgs run with `Faults = FALSE` (no `Fail`): their counterexamples are the path tests' paths,
and the path test drives no error return of the code (cubrid-unit-test P24); the pass cfgs and the trace cfgs run with
`Faults = TRUE`, and the fold items end connections by the peer's close and the session timeout.

## Trace validation

`ReadAheadTrace` (`TSpec`) is `ReadAhead` constrained by a recorded run: every action of the session thread and the
reset's yield is logged (events in the module's header), the driver's sends and close are hidden. The runs are
recorded on a copy of the optdebug unit install of the engine change with the events added in the worktree (added
lines only, thrown away after the build) and `CUBRID_UNIT_TEST_READ_AHEAD_SIZE=20`, a server and a broker (KEEP
AUTO, `DIRECT_HANDOFF=ON`) on the lane's claimed port, and a hand-made driver whose requests are END_TRAN commits of
3 and 5 body units (scratch scripts, not committed); `traces/convert.py` keeps the session thread of the run's first
connection. A `registry_auto_begin_request` after a failed read (on the way out, B1b's `ExitNotYielded`) is not
logged: the model's end leaves `st` as it was and no claim reads `st` after the end.

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/CBRD-27430-readahead/`: one item per mutant, witness, trace witness and reject cfg, in `test_master_adopt_paths` (`read_ahead_driver`): the broker of `broker_direct.cpp` (AUTO),
the server booted in-process, a loopback driver whose bytes the test writes as `SendReq` gives them; the session
thread parks at `drv.sess.top`, `adopt.auto.idle`, `cas.read.ahead`, `cas.read.poll`, `cas.read.read`,
`adopt.auto.begin`, `adopt.auto.exit` and `drv.thread.reset`; `Yield` is a broker reset; the read-ahead is 20 bytes
(`CUBRID_UNIT_TEST_READ_AHEAD_SIZE`). Compared after every step: the bytes the read-ahead holds
(`bridge_net_read_ahead_held`, read on the session thread) and the session's AUTO state. The second connection runs
on the same pool thread (checked by kernel thread id). `mutants/<Mutant>.patch` writes each model mutant into
`cas_network.c` or `cas_conn_helpers.c`.

## Bounds

Main: `NC = 2` connections, `NR = 2` requests of bodies 3 and 5 units (12 and 20 bytes), `HS = 2` (the 8-byte
header), `CAP = 5` (20 bytes in the unit-test build, `CUBRID_UNIT_TEST_READ_AHEAD_SIZE`), `Tool = {2}`, `AS = 2`,
`Pipe`. `intran`: `NR = 3`, `InTran = {1}`. Scale: `NC = 3`, `NR = 3`. The code's read-ahead is 16 KB; the model's
claims do not depend on the size, only on the read-ahead being larger than the header (`HS < CAP`). Apalache checks
IndInv's inductiveness for `NC = 2`, `NR = 2` and every `HS`, `CAP > HS`, `AS` and `Pipe`.

## Result

2026-12-16 (ws-726): `tools/tla/tla-check --final docs/tla/CBRD-27430-readahead` → `RESULT: OK`, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-readahead-20261216-145954-3730605` (scale and Apalache run there; the other
cfgs cited from the cache of run `CBRD-27430-readahead-20261216-145831-3715002`, the same specs).

| cfg | states (generated / distinct) | depth |
|---|---|---|
| `ReadAhead` (main) | 24059 / 9434 | 42 |
| `ReadAhead.intran` | 18845 / 8556 | 45 |
| `ReadAhead.scale-3` | 30943 / 13526 | 48 |
| 5 mutants | each violates its claim's property (`Delivered`, `NoCarry`, `NoPollWhileBuffered`, `NoExecAfterYield`, `CostOneRead`) | 8–17 |
| 8 witnesses | each reached | 8–17 |
| `ReadAheadInd.apalache-indinv` | IndInv inductive (14 conjuncts), Apalache 8 s; control: IndInv without `Acct` gives a CTI | — |
| 4 trace witnesses, 2 rejects | runs accepted (18, 25, 11, 14 events), corrupted runs refused | 14–32 |

TLAPS 요청 없음. Dead expressions: `PollWake`'s retry and `PollData`'s served-after-poll branch, each with its
`dead-ok` reason in the spec. Spec sha256 (`summary.txt`): `ReadAhead.tla` 4acffcbe…, `ReadAheadInd.tla` 32a105a3…,
`ReadAheadTrace.tla` 48c1b763…, `ReadAheadTraceData.tla` 88a80f1d….

Trace runs: recorded on a copy of the optdebug unit install of the change at its first build (fork `2cf67a82a8` plus
the read-ahead), `traces/raw-*.log`. Actions no recorded run reaches: `Begin`'s refusal (the yield must land between the
header's read and `registry_auto_begin_request`, a window of instructions; the path test's `witness-yield-buffered`
drives it with the thread parked at `cas.read.ahead`), `PollWake`'s retry (dead), `AnsRead`/`AnsEof` (a csql tool's
prompt; checked by the main cfg only).

Landed as fork `cas-fold-v2` `bc79852a37` (on `085838f56f`). Path tests (optdebug unit build of `a5ea7a17d4`, the same
engine before the rebases onto `5027d265f8` and `085838f56f`, which changed only unit-test files): 19 items and their
`_mc` twins pass; `tools/tla/mutant-paths … ReadAhead` 5 of 5 KILLED, `RESULT: OK`. Code coordinates of this MAP are at
`bc79852a37`.
