# CBRD-27430 U2 — unloaddb's extractor and writer threads inside the server

Map ticket [U2 — loaddb, unloaddb, compactdb 이전](https://github.com/xmilex-git/workspace/issues/668). `unloaddb`
runs on the tool's session thread in the server. With `--thread-count N` the session's thread fetches the rows of a
class and lends its run to N extractor threads and one writer thread, which it starts and joins for each class
(`unload_object.c` `process_class`). The threads are server threads: each claims a thread entry
(`unload_server_thread`), reads records as the server does, and borrows the session thread's three run structures
(`unld_Main`, `unld_File`, `unld_Obj`), the frame of `process_class` (`UNLD_CLASS_PARAM`, the copy area list, the
`unld_server_thread` array) and the class structure of the session's workspace. Engine: fork `cas-fold-v2`, the U2
commit (sha in `## Path tests


> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_unload_lend_paths.cpp` of the engine fork drives the code along the paths of this
directory (cubrid-unit-test `TLA-PATHS.md`); the path files are `unit_tests/tla_paths/CBRD-27430-U2/*.path`, the
mutant patches `mutants/<Mutant>.patch`. The server is booted in-process on a database of the test's own
(`u2pathsdb`). The session thread is an actor that boots the in-process client as a driver session does, makes a
class of one area per heap page (random rows, which do not compress, two or more a page), and runs the unloaddb
request of a thin tool of this host (`util_server_request`); the extractor and writer threads are the server threads
`process_class ()` creates, each an actor from its first site (the extractors in the order the model creates them).
A path names the process of each step (`SNext`, `ENext`, `WNext`, or a recorded run's action); which action it is
follows from how the step changes the process's pc, and the step lets the thread go on to the site of its next pc.

| Step | Site, or the choice the test answers |
|---|---|
| `SCreate`, `SCreated`, `SCreateFail`, `SCreateWriter` | `unload.s.create`, `unload.s.created`, `unload.s.wcreate`; choices `unload.create`, `unload.wcreate` (a thread that cannot be created) |
| `SFetchTest`, `SFetch` | `unload.s.fetch` (in the loop test), `unload.s.fetching`; choice `unload.fetch_error`; a fetch error passes `unload.s.sfail` |
| `SAdd`, `SAddFail`, `SSelf`, `SSignal` | `unload.s.add`; choice `unload.list_full` (the list's `Max`); `unload.s.signal` |
| `SSelfPrint`, `SSelfFlushMid`, `SSelfEnq`, `SSelfFail`, `EPrint`, `EFlushMid`, `EEnq` | `unload.p.row`, `unload.p.flush_mid`, `unload.p.flush_last` (`unload_printer`); choices `unload.print_error` (a row that fails: at its first row when the model loses the area, at a later row when its rows stay in the text), `unload.flush` (a block queued after a row, `Keep` and `MidMax`), `unload.q_room` (`QMax`); a full queue retries at `unload.q.full`; `unload.s.sfail` |
| `STerm`, `SBroadcast`, `SJoin`, `SRest`, `SSelfRest`, `SWriterTerm`, `SJoinWriter`, `SLeave` | `unload.s.term`, `unload.s.bcast`, `unload.s.join`, `unload.s.rest`, `unload.s.rested`, `unload.s.srest`, `unload.s.wterm`, `unload.s.wjoin`, `unload.s.leave`, then the request's return |
| `ELoop`, `EGet`, `ERecheck`, `EWake`, `EExit` | `unload.e.loop` (in the loop test), `unload.e.get`, `unload.e.recheck`, `unload.e.wait`, `unload.e.drain`, `unload.e.exit`; a thread that ended parks at `unload.t.end` until the session joins it |
| `WLoop`, `WFlush`, `WWait`, `WExit` | `unload.w.loop`, `unload.w.flush` (before each dequeue), `unload.w.wait` (before the wait on an empty queue), `unload.w.exit`; choice `unload.write_error` |

Compared after every step while the session thread is in `process_class`: `extTerm`, `wrTerm`, `err`, `signaled`,
`broadcasted` and the areas on the list (`bridge_unload_state`), the blocks in the write queue (`qb`,
`bridge_unload_queued`); in `mutant-thread-prints`, `capBad` (below). Where each area's rows are (`loc` beyond the
list), the threads' pcs, `joined`, `cur`, `eerr`, `werr`, `hold`, `mid`, `shold`, `smid`, `frame`, `faulted`, `uaf`
are not compared.

Over-approximation (`Followable`): the model joins the created extractors in any order; `process_class` joins them by
index, in the order it created them. The four cfgs whose paths joined in another order (`witness-extractor-error`,
`witness-self-mid`, `witness-self-rest`, `mutant-no-session-rest`) carry `ACTION_CONSTRAINT Followable` (created and
joined in name order); their regenerated paths no longer join out of creation order, and every path was checked for it.

Rows for a fetch after the last area: a recorded run whose second fetch fails (`witness-trace-fetch`) fetched again
after its only area because its class had more rows; the test's class gets one more area of rows when a path's fetch
fails with no area left.

`mutant-thread-prints` runs in binary format (data format 1): a thread prints only one row failure, a binary row too
large (`process_object`'s `binary_fill_row_size`), whose message goes into the thread's console
(`util_server_thread_console`); the choice `unload.row_too_large` takes that branch with its real `fprintf` and error
handling. `capBad` is TRUE in the code when a thread whose row failed has nothing in its console
(`bridge_util_server_thread_console_size`, which only reads its size); the mutant patch removes the console, so the
message goes to the server's stderr and the item follows the path to the end (orchestrator 2026-12-12, A).

Liveness mutants (`self-waits`, `enq-no-err-check`, `no-broadcast`): after the lasso a process the model never moves
again is let go with the last state's answers; the code leaves the lasso when it reaches another site (a retry at a
full queue is not a move). Liveness pass cfgs: `witness-finished-ends` (`liveness`), `witness-finished-one`
(`liveness-one`), `Finished == spc = "done"`.

Items: 12 witnesses, 8 mutants, 10 recorded runs, 2 finished runs, each with its memory-check twin. Engine fork
commits `a8b26511ed`, `9b0a0b9533`: release unit build 66 of 66 items; `tools/tla/mutant-paths` `RESULT: OK`, 8 of 8
(2026-12-12). With `Finished`, `NotFinished` and `Followable` added, `tools/tla/tla-check docs/tla/CBRD-27430-U2`
prints `RESULT: OK`, 38 cfgs (run dir `…/CBRD-27430-U2-20261212-033123-2260665`). The reject cfg
(`reject-ok-add-dropped`, #744) has an item: the code cannot follow the run past the missing `SAdd`.

### UnloadFetch path tests

`unit_tests/tla_paths/test_unload_fetch_paths.cpp` drives the code along the paths of `UnloadFetch`
(`tla_path_items (test_unload_fetch_paths CBRD-27430-U2 UnloadFetch)`; the UnloadLend items take the prefix
`UnloadLend`). Same database as UnloadLend (`u2pathsdb`). The session thread boots the in-process client, makes K
classes of rows of 1920 bytes of hex kept in the heap record (`INSERT ... SELECT`, 4 sectors of pages for each
fetcher: the file-order scan gives part k the sectors whose id modulo N is k, so every part has more areas than
`PartAreas` wherever the volume put the sectors) and runs the unloaddb request in binary format with `8 * N` threads.
The choice `fetch.f.small` gives a small class the N fetchers of `-t` and one extractor; the fetchers are actors
`f0 .. f<N-1>` from `fetch.f.assign` in the order the session creates them, the extractor of class k the actor `x<k>`;
the writer runs free. The test sites of this model have the prefix `fetch.`, so the UnloadLend and ToolFiles drivers
pass them.

| Step | Site, or the choice the test answers |
|---|---|
| `SExport`, `SCreate`, `SStartWait` | `fetch.p.export`, `fetch.p.create`, `fetch.p.startwait`, `fetch.p.started`; choices `fetch.f.export_fails`, `fetch.f.create` |
| `SPlan`, `SSelf`, `SBusyWait` | `fetch.p.plan`, `fetch.p.run`, `fetch.p.busywait`, `fetch.p.ran`; choices `fetch.f.self` (the session alone), `fetch.f.fewer` (one fetcher less); the list's room is set to `Room` at `fetch.p.run` (`bridge_unload_fetchers`); `SSelf` is the session's own fetch loop (`unload.s.fetch` to `unload.s.term`, choice `unload.fetch_error`) |
| `SClassEnd` | the extractor's join (`unload.s.join`, the extractor to `unload.t.end`), then the next class (`fetch.p.plan`), the stop (`fetch.p.stop`) or the request's return; choice `fetch.p.fatal` (UNLD_FATAL_EXIT, `extract_objects_give_up`) |
| `SStop`, `SJoin`, `SEnd`, `SLeave` | `fetch.p.stop`, `fetch.p.join`, the request's return; at `SLeave` the transactions assigned against the model's fetchers with a transaction left |
| `FAssign`, `FImport`, `FStarted`, `FWait`, `FReport`, `FExit` | `fetch.f.assign`, `fetch.f.import`, `fetch.f.started`, `fetch.f.wait`, `fetch.f.job`, `fetch.f.report`, `fetch.f.exit`, `fetch.f.end`; choices `fetch.f.assign`, `fetch.f.import_fails` |
| `FTest` | `unload.s.fetch` (the loop test) to `unload.s.fetching`, or to `fetch.f.report` when the loop ends |
| `FFetch` | `unload.s.fetching`, `unload.s.add`; choices `unload.fetch_error` (an interrupted fetch: `ER_INTERRUPTED` set), `fetch.f.part_last` (the part ends with this area: the model's `left` is 1 after the step) |
| `FAdd`, `FAddCheck`, `FAddWake` | `fetch.l.add`, `fetch.l.wait`, `unload.s.signal`; a fetcher asleep on `m_not_full` parks nowhere (its advance times out) until a broadcast, and then parks at its next site |
| `EDrain`, `EFail`, `EFDrain`, `EFDrained`, `EFExit` | `unload.e.get` to the next `unload.e.get` (choice `unload.print_error`), `unload.e.drain`, `unload.e.exit`, `unload.t.end` |

Compared after every step: `job`, `nbusy`, `nactive`, `quit`, `nstarted` and whether a fetch error is kept, while
the pool has its slots; `error_occurred`; the areas on the list while the pool reads a class (not while a woken
fetcher runs to its next site). Items: 9 witnesses (`witness-finished-ends` for `UnloadFetch.liveness`), 10 mutants,
each with its memory-check twin; the mutant patches are `mutants/<Mutant>.patch`. Since #744 also the trace paths:
3 recorded runs and 1 corrupted run (`UnloadFetchTrace.*`), whose hidden steps (`Hidden`) the driver tells apart by
what they change (the session's end, or the extractor's drain, failure and exit). Numbers in `## Result`.

When the list of fetched areas is full the session's thread does not wait for an extractor: it prints the area it
just fetched itself, into a text output of its own, and queues its blocks as an extractor does (ADR 0083 decision
30, user 2026-12-07). What it still holds is queued after the extractors are joined, before the writer is told to
end.

This extends A4 (`docs/tla/CBRD-27430-A4`, "one workspace per session, one thread in its bracket"): the bracket's
thread may lend what it owns to threads it starts, read-only for the workspace, as long as it joins them before it
leaves the frame it lent. One module: `UnloadLend`.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `NoUseAfterLend` | safety | No extractor or writer thread takes a step after the session's thread left `process_class`: the frame and the run structures it reads are still there at every step. | #668 body ("추출 스레드는 서버 워커 스레드", "세션이 끝난 뒤 남는 워커 스레드가 없다"); `unload_object.c` comment on `unld_server_thread` ("borrows the run of the session's thread, which joins it before the class is done") |
| C2 | `NoThreadLeft` | safety | When the session's thread leaves `process_class`, on any path, every thread it created has ended. | #668 acceptance ("도구가 죽거나 오류로 끝나도 남는 워커 스레드가 없다") |
| C3 | `AllWritten` | safety | Without an error every fetched area's rows are in the object file when the class is done: nothing is left on the list, in a thread's text output or in the write queue. | ADR 0083 decision 8 (output equal to the build before the move); manual, `unloaddb --thread-count` |
| C4 | `CaptureBySession` | safety | Only the session's thread writes the tool's output streams. | `cas_csql.cpp` `csql_capture_write` (appends to one chunk vector, calls `db_commit_is_needed ()` and writes the socket: session state); `util_cs.c` `util_server_thread_console` comment |
| C5 | `Ends` | liveness | The class ends on every path: no thread waits for ever and the session's thread always reaches its return. | #668 acceptance (a tool that is killed or fails leaves no session behind); ADR 0083 decision 8 (the server stops the work when the tool dies) |
| C6 | `NoFetcherAfterRun` | safety | No fetcher thread of `-t` takes a step after the session's thread left the unload, on any path (the end of the classes, an error, a failed start, `UNLD_FATAL_EXIT`): the run structures it borrows are still there. | #744 body ("CBRD-28240 … 동시성"); #668 acceptance ("세션이 끝난 뒤 남는 워커 스레드가 없다"); `unload_object.c` comment above `unload_fetcher_thread` |
| C7 | `NoTranLeft` | safety | When the session's thread leaves the unload, no fetcher's transaction is left: each assigned one was committed and its index freed. | develop `load_session.cpp` (a load worker frees its transaction index); `unload_fetcher_thread` ("its end gives its locks and the snapshot it took over back") |
| C8 | `OneSnapshot` | safety | Every fetch of a fetcher reads the session's snapshot: a fetcher that could not take it over reads nothing, and the unload fails rather than read with a snapshot of its own. | CBRD-28240 (develop 6b00f460e6 PR: "All read one snapshot"); `unload_fetchers_start` note |
| C9 | `ClassBound` | safety | A fetcher reads only the class of the job the session's thread is waiting for: `unload_fetchers_run` returns only when no fetcher of the class is busy. | develop `unload_fetchers_run` ("wait until they are done") |
| C10 | `OnePart` | safety | Each fetcher of a class reads its part once, a slot above the class's fetchers reads nothing, and when the session's thread is past the class every part of it was read. | develop `unload_fetcher_thread` (`job`, `nactive`); the server reads sector id modulo N = i for fetcher i |
| C11 | `ErrorKept` | safety | A class in which a fetcher's part failed comes back to the session's thread with the error kept (the first one), which it reports as with one fetcher. | develop `unload_fetchers_run` note |
| C12 | `Ends` (UnloadFetch) | liveness | The unload ends on every path: a fetcher waiting for room on the list is woken by an extractor's failure, and the session's thread never waits for a fetcher that ended. | develop `copyarea_list::wake_up_adders`; #668 acceptance |

Not claimed: the order of a class's rows in the object file (any order, as before the move: the smoke compares the
sorted lines), and that a thread's error text reaches the tool at the moment it is printed (it is shown after the
join).

## Refinement map

Shared state and its protection: the copy area list (`copyarea_list` `m_root`, `m_used`, `m_free`) under its
`m_cs_lock`; `signaled`, `broadcasted` and the condition under `g_uci->mtx`; the write queue
(`write_block_queue`) under its `m_cs_lock`; `extractor_thread_proc_terminate`,
`writer_thread_proc_terminate`, `error_occurred` are `volatile bool` written and read without a lock, so each
read and each write is a step of its own. A thread's `text_output` and `desc_obj` are its own until the session's
thread flushes the text output after the join.

| Model | Code | One step because |
|---|---|---|
| `loc[a]` | where the rows of a copy area are: `locator_fetch_all`'s area on the list, an extractor's `desc_obj` / `text_output`, a block of the write queue, the object file | each move is under the lock of the structure it leaves or enters |
| `qb` | `write_block_queue` `m_front`, `m_rear` | under `m_cs_lock` |
| `SCreate(e)`, `SCreateFail` | `process_class`: `pthread_create (… unload_server_thread …)` per extractor; on failure `error_occurred = true`, `break` | the thread does not exist before; the flag write is one store |
| `SCreated`, `SCreateWriter` | `process_class`: the writer's `pthread_create`, or its failure with `error_occurred = true` | as above |
| `SFetchTest` | `unload_fetcher`: the loop test `(nobjects != nfetched) && (error_occurred == false)` | one volatile read; whether more is left is what the last fetch told, so after the last area the test may still say go |
| `SFetch` | `unload_fetcher`: `locator_fetch_all` gives an area, or none ("No more objects"), or an error, which leaves the loop and sets `error_occurred`; what the fetcher throws is caught in `process_class` (`fetcher_fatal`, `error_occurred = true`) | the fetch touches no state the threads share; apart from the test because an error flag set in between is not seen by this fetch |
| `SAdd`, `SAddFail`, `SSelf` | `unload_fetcher`: `copyarea_list::is_full ()` under `m_cs_lock`, then `add` (the link under `m_cs_lock`; after `error_occurred` the area is freed, `ER_FAILED` turned into `NO_ERROR` and the loop left: `SAddFail`, logged as the run's `SFetchTest out=term`) or the area stays with the session's thread | only the session's thread adds, so a list seen with room still has it at the link (`add`'s wait loop is never entered by it); a list seen full is `SSelf`'s step |
| `shold`, `smid` | the area `unload_printer` is in on the session's thread, and the blocks it queued while in it | the thread's own |
| `SSelfPrint` | `unload_fetcher`: `make_desc_obj` once, `unload_printer (fetch_area, desc_obj, g_uci->session_out)`; an error leaves the loop | touches the session thread's own desc object and text output and the class it owns; what it prints about an error goes to the tool's stream, which is the session thread's to write |
| `SSelfFlushMid`, `SSelfEnq` | `unload_printer`: `text_print_request_flush` on the session thread's text output, as `EFlushMid` and `EEnq` | one queue lock section per try |
| `SSelfFail` | `unload_fetcher` after the loop: `if (error != NO_ERROR) error_occurred = true` | one store |
| `SSelfRest` | `process_class`: `text_print_request_flush (unld_cls_info.session_out, true)` after the extractor loop, before `writer_thread_proc_terminate = true` | one queue lock section per try |
| `SSignal` | `unload_fetcher`: `signaled = true; pthread_cond_signal` under `g_uci->mtx` | one mutex section |
| `STerm` | `process_class`: `extractor_thread_proc_terminate = true` | one store |
| `SBroadcast` | `process_class`: `broadcasted = true; pthread_cond_broadcast` under `g_uci->mtx` | one mutex section |
| `SJoin(e)` | `process_class`: `pthread_join` of each created extractor in index order (`server_threads[i].tid != INVALID_THREAD_ID`); the model names the extractors in creation order (`Rank`: `SCreate` creates e1 before e2), so the join takes the earliest one not joined | returns only after the thread ended; the order is the code's loop, which a path the code must follow needs (#744: a path that joined e1 while e2 was still running made the session wait for e2 at its first join) |
| `SRest` | `process_class`: `text_print_request_flush (&g_thr_param[i].text_output, true)`: the enqueue, or `ER_FAILED` when the queue stays full and `error_occurred` | one queue lock section per try |
| `SWriterTerm` | `process_class`: `writer_thread_proc_terminate = true` after the extractor loop and the session thread's own rest | one store |
| `SJoinWriter` | `process_class`: `pthread_join (server_threads[nthreads].tid)` when created; after `error_occurred`, `discard_write_blk_queue ()` frees the blocks the extractors queued after the writer stopped | returns only after the thread ended; the queue is the session thread's alone then |
| `SLeave` | `process_class` returns, or `UNLD_FATAL_EXIT ()` after the joins; at the request's end `unloaddb_server_request` deletes the run structures | the frame is gone at the return |
| `Lent` (in every thread action) | the thread reads `unld_Main`/`unld_File`/`unld_Obj`, `g_uci`, `g_thr_param`, `server_threads[i]` | ghost |
| `ELoop(e)` | `unload_extractor_thread`: `while (extractor_thread_proc_terminate == false)` | one volatile read |
| `EGet(e)` | `copyarea_list::get` under `m_cs_lock`, in the loop and in the drain after it; after an error the drain only puts the node on the free list | one lock section |
| `ERecheck(e)` | `else if (extractor_thread_proc_terminate == false)` | one volatile read, apart from the wait |
| `EWake(e)` | `pthread_mutex_lock (&g_uci->mtx); while (!signaled && !broadcasted) pthread_cond_wait; signaled = false; unlock` | the predicate loop makes the wait one step that is enabled when a flag is set; a spurious wakeup re-enters the wait |
| `hold[e]`, `mid[e]` | the area `unload_printer` is in, and the blocks it queued while in it | the thread's own |
| `EFlushMid(e)` | `unload_printer`: `text_print_request_flush` after a row that is not the area's last finds the text buffer full and queues the block (the rows of the areas kept before and a part of this one); a full queue is retried until `error_occurred` | one queue lock section per try |
| `EPrint(e)` | `unload_printer`: `desc_disk_to_obj`, `process_object` into the thread's `text_output`; an error breaks the loop; `fprintf (stderr …)` goes to the thread's text (`util_server_thread_console`) | touches only the thread's own objects and the read-only class |
| `EEnq(e)` | `text_print_request_flush` after the area's last row: keep the block (while the buffer has room: `Keep`), or `write_block_queue::enqueue`; a full queue waits in `wait_not_full` (`while (full && !error_occurred) pthread_cond_wait (&m_not_full)`, signaled by each `dequeue`, broadcast by `wake_up_write_blk_queue` after the writer's error) and the enqueue is tried again | one queue lock section per try; the wait is a predicate loop under the queue's lock, so the try after it is enabled when the queue has room or `error_occurred` is set. An extractor's error sets the flag without a broadcast: a waiter then wakes at the writer's next `dequeue` (the queue is full, so the writer has a block to take), later than the model lets it |
| `EExit(e)` | `if (thr_ret != NO_ERROR) error_occurred = true;` then `unload_server_thread` ends its console and retires its entry | one store; the wrapper's epilogue writes `th->said`, which is in the lent frame |
| `WLoop` | `unload_writer_thread`: `while (writer_thread_proc_terminate == false)` | one volatile read |
| `WFlush` | `flushing_write_blk_queue`: `dequeue` under `m_cs_lock`, `write_object_file`; an error ends the thread; an empty queue sends the writer to its wait | one lock section, then a write to the descriptor only this thread writes |
| `WWait` | `wait_write_blk_queue` (site `unload.w.wait` before it): `while (m_front == m_rear && !writer_thread_proc_terminate) pthread_cond_wait (&m_not_empty)`; `enqueue` signals `m_not_empty`, `process_class` calls `wake_up_write_blk_queue ()` after it sets `writer_thread_proc_terminate` | the predicate loop under the queue's lock makes the wait one step, enabled when a block is queued or the flag is set; a wait that starts after the flag does not sleep |
| `WExit` | `if (thr_ret != NO_ERROR) error_occurred = true;` | one store |

Callers of the entry points (code-index `callers`): `process_class` ← `extract_objects` (once per class, on the
session's thread); `unload_fetcher` ← `process_class`; `unload_server_thread` ← `pthread_create` in
`process_class` only; `copyarea_list::add` ← `unload_fetcher`; `unload_printer` ← `unload_extractor_thread`, `unload_fetcher` (without threads, and
`SSelfPrint`); `text_print_request_flush` ← `unload_printer`, `process_class` (`SRest`, `SSelfRest`, headers
before the threads start); `flushing_write_blk_queue` ← `unload_writer_thread`.

Not modeled, with the code fact: classes with an object-typed column run without threads (`process_class` sets
`nthreads = 0`), so no thread calls `locator_does_exist` or `locator_fetch_class`; `update_hash` for a
referenced class runs under `g_update_hash_cs_lock` on a hash file only that mutex's holder writes; the gauge is
printed by the session's thread (`gauge_show` in `unload_fetcher`); `claim_entry` failing in a thread is
`EPrint`'s error shape before the first get (the thread sets `error_occurred` and ends).

### UnloadFetch: the fetcher pool of `-t` (CBRD-28240)

Shared state and its protection: `unload_Fetchers` (`nstarted`, `job`, `nbusy`, `nactive`, `quit`, `fetch_error`,
the slots' `error` and `import_error`) under `unload_Fetchers.mtx`, whose condition wakes both sides (broadcast); the
copy area list under its `m_cs_lock` (`add` waits on `m_not_full`); `error_occurred` a volatile flag. A fetcher's
transaction and thread entry are its own. All of it is the run's (`unld_obj_vars`), which the request deletes after
`extract_objects` returns.

| Model | Code | One step because |
|---|---|---|
| `SExport` | `unload_fetchers_start`: `log_export_mvcc_snapshot` (`xlogtb_export_mvcc_snapshot` pins the session's snapshot); an error returns -1, `extract_objects` ends with status 1 | no fetcher exists yet |
| `SCreate` | `unload_fetchers_start`: `pthread_create (unload_fetcher_thread)` per slot in order; a failure (`fetch.f.create`) stops the creation | the thread does not exist before |
| `SStartWait` | `unload_fetchers_start`: under the mutex `while (nstarted < i) cond_wait`, then the slots' `error` and `import_error`; an import error stops the pool and fails the unload, another error (or a thread not created) stops it and goes on with one fetcher | the predicate loop under the mutex; spurious wakeups wait again |
| `SPlan` | `process_class` (site `fetch.p.plan`): `unload_plan_class` gives `unload_Class_nfetchers`; 1: `unload_fetcher` (`SSelf`); more: `unload_fetchers_run` (site `fetch.p.run`) sets `nactive`, `nbusy`, `job++`, broadcasts | one mutex section; the wait that follows is a section of its own (`SBusyWait`) |
| `SSelf` | `unload_fetcher` on the session's thread (UnloadLend models it) | the fetchers wait in `FWait` meanwhile |
| `SBusyWait` | `unload_fetchers_run` (site `fetch.p.busywait`): under the mutex `while (nbusy > 0) cond_wait`, then takes `fetch_error` and clears it | the predicate loop under the mutex, a lock section of its own |
| `SClassEnd` | the rest of `process_class` and the class loop of `extract_objects`: the next class, the end (`goto end` on an error), or `UNLD_FATAL_EXIT ()` | the extractors are joined (UnloadLend) |
| `SStop`, `SJoin` | `unload_fetchers_stop`: `quit = true`, broadcast under the mutex; `pthread_join` of every created slot; called from the cleanup of `extract_objects` and from `extract_objects_give_up` | the join returns after the thread ended |
| `SEnd`, `SLeave` | the cleanup of `extract_objects`; `unloaddb_server_request` deletes the run | |
| `FAssign(f)` | `unload_fetcher_thread`: `claim_entry`, `logtb_assign_tran_index` with the session tdes's client ids (choice `fetch.f.assign`) | the thread's own entry; the transaction table has its own lock |
| `FImport(f)` | `xlogtb_import_mvcc_snapshot` (TR table CS and the snapshot share lock inside) | one call; what it reads of the session's transaction is held by the share lock |
| `FStarted(f)` | under the mutex: `slot->error`, `nstarted++`, broadcast; a start error skips the loop | one mutex section |
| `FWait(f)` | each turn of the loop (site `fetch.f.wait`) locks the mutex: `while (!quit && job == my job) cond_wait`; `quit` ends the loop; `job` copied; `idx >= nactive` continues | the predicate loop under the mutex, a lock section of its own per turn |
| `FTest(f)` | `unload_fetch_part`: the loop test `(nobjects != nfetched) && (error_occurred == false)` | one volatile read; whether more is left is what the last fetch told |
| `FFetch(f)` | `unload_fetch_part`, the loop body: `unload_fetch_all_on_fetcher`: the interrupt check of the session's transaction, `css_request_slot_enter`, `xlocator_fetch_all` of the part (`_unload_cnt_parallel_process`, `_unload_parallel_process_idx`), `css_request_slot_leave`; an error sets `error_occurred` (`unload.s.sfail`); an area may be the part's last (`nobjects = nfetched`) | the fetch touches no state the threads share; the slot pool has its own lock; apart from the test because another fetcher may set `error_occurred` in between (a recorded run, `fetch-intr`, has it) |
| `FAdd(f)` | `copyarea_list::add`, its first section under `m_cs_lock` (site `fetch.l.add`): after `error_occurred` the area is freed and the part ends (`ER_FAILED` turned into `NO_ERROR`); with room it is linked; full, it unlocks for the wait | one lock section |
| `FAddCheck(f)`, `FAddWake(f)` | the wait, a lock section of its own (site `fetch.l.wait`): `while (m_max / 2 < m_used && !error_occurred) pthread_cond_wait (&m_not_full)`; `woken` is a broadcast of `m_not_full` that came while it slept: `get ()` when `m_used` comes down to `m_max / 2`, and `wake_up_adders ()` | the predicate read under the lock is `FAddCheck`; the return of `pthread_cond_wait` after a broadcast is `FAddWake` (two steps of a condition wait) |
| `FReport(f)` | under the mutex: the first error kept (`fetch_error`, its severity and message), `--nbusy`, broadcast at 0 | one mutex section |
| `FExit(f)` | after the loop: `xtran_server_commit`, `logtb_free_tran_index`, `retire_entry` | the thread's own |
| `EDrain` | `unload_extractor_thread` (sites `unload.e.get`, `unload.e.loop`): `copyarea_list::get` takes one area off the list, and `m_used == m_max / 2` after it broadcasts `m_not_full`; then `unload_printer` prints it | `get` is one lock section; the print touches no state of this model |
| `EFail` | the same get, and `unload_printer` fails (choice `unload.print_error`): the loop breaks to the drain | the get is one lock section; the failed print is the thread's own state |
| `EFDrain`, `EFDrained` | the drain (site `unload.e.drain`): a `get` for each area left, none printed (`thr_ret` is set), until a `get` finds the list empty; the fetchers still add while it drains | each `get` is one lock section |
| `EFExit` | the end of `unload_extractor_thread` (site `unload.e.exit`): `error_occurred = true`, then `wake_up_adders ()` (a broadcast of `m_not_full` under `m_cs_lock`) | the flag is a plain store a fetcher reads in its own lock section: read before it, the fetcher sleeps and the broadcast after it wakes the fetcher; read after it, the fetcher drops its area; either order gives the states of one step |

Callers (code-index `callers`): `unload_fetchers_start` ← `extract_objects`; `unload_fetchers_run` ← `process_class`;
`unload_fetchers_stop` ← `extract_objects` (cleanup), `extract_objects_give_up`; `unload_fetch_all_on_fetcher` ←
`unload_fetch_part` when `unload_Fetcher_entry` is set (a fetcher thread only); `unload_fetcher_thread` ←
`pthread_create` in `unload_fetchers_start` only.

## Fault table

| Fault | UnloadLend |
|---|---|
| error return | `SFetch` (fetch error), `SAddFail` (the session's add after another thread failed drops the area), `EPrint`, `SSelfPrint` (a row cannot be printed, a compressed block cannot be built), `WFlush` (write error), `SCreateFail`, `SCreateWriter` (thread cannot be created) |
| interrupt / query cancel | the tool's SIGINT or hang-up interrupts the transaction: `locator_fetch_all` returns `ER_INTERRUPTED`, which is `SFetch`'s error branch; the threads call nothing that checks an interrupt |
| OOM | `std::bad_alloc` or `unload_fatal` in the fetcher is `SFetch`'s error branch (caught, joined, rethrown); in a thread it is caught by `unload_server_thread` (`EPrint`'s error shape) |
| crash / kill -9 | the tool: as the interrupt; the server: all state is memory, the object file is partial as before the move |
| spurious wakeup | `EWake` is guarded by the flags, so a wakeup without a flag is no step |
| lock timeout, deadlock victim | not applicable: the fetch takes its class lock before the threads start; a timeout is a fetch error |
| conditional latch, concurrent DML, vacuum, checkpoint, HA apply, nested statement | not applicable: the threads read copy areas the fetch already filled and fix no page |

Environment: C5 assumes weak fairness of every thread (the scheduler runs a runnable thread) and strong fairness
of an extractor's enqueue (`SF_vars(EEnq(e) /\ qb' # qb /\ UNCHANGED <<hold, mid>>)`): the retry is a condition wait that each `dequeue` signals
once, and a woken extractor can find the queue refilled by another extractor's enqueue (which does not wait while
there is room) and wait again, so an extractor that always lost that race would wait for ever; the code relies on
the writer draining faster than that, as it did in the tool.

| Fault | UnloadFetch |
|---|---|
| error return | `SExport` (export), `SCreate` (thread), `FAssign` (entry or transaction), `FImport`, `FFetch` (fetch); `EFail` (an extractor) |
| interrupt / query cancel | `FFetch`'s error branch: `unload_fetch_all_on_fetcher` checks the interrupt of the session's transaction (a cancel of the tool, killtran) before each fetch; a killtran of the fetcher's own transaction fails its fetch the same way |
| OOM | a fetcher's `catch (...)` around `unload_fetch_part` is `FFetch`'s error branch; `calloc` of the slots failing is one fetcher (no pool) |
| lock timeout, deadlock victim | a fetch's lock request failing is `FFetch`'s error; the fetchers' locks are compatible with the session's (`lock_holder_is_snapshot_exporter`) |
| spurious wakeup | every wait is a predicate loop (`SStartWait`, `SBusyWait`, `FWait`, `FAddWake`) |
| crash / kill -9 | the server's: memory only; the tool's: the interrupt |
| conditional latch, concurrent DML, vacuum, checkpoint, HA apply, nested statement | the page reads and the snapshot share are develop's (CBRD-28240), unchanged by the move: the fetch is `xlocator_fetch_all` as the request ran it |

Environment (UnloadFetch): C12 assumes weak fairness of the session's thread and of every fetcher, of the
extractors taking areas off the list while they live (`EDrain`), and of a failing extractor going on to its end
(`EFDrain`, `EFDrained`, `EFExit`); an extractor failure is not forced. The extractors are one environment process:
another extractor that goes on after one failed takes areas the list no longer gets (the fetchers drop theirs after
`error_occurred`), so it adds no state the claims read.

## Mutants

| cfg | Removes | Rejected by |
|---|---|---|
| `UnloadLend.mutant-create-fail-exit` | the joins after a failed `pthread_create` (the old `_exit (1)` turned into a throw at once) | C1 `NoUseAfterLend`, C2 `NoThreadLeft` |
| `UnloadLend.mutant-no-join-on-throw` | the `try`/`catch` around `unload_fetcher` in `process_class` | C1 `NoUseAfterLend` |
| `UnloadLend.mutant-writer-first` | setting `writer_thread_proc_terminate` only after every extractor is joined and its rest flushed | C3 `AllWritten` |
| `UnloadLend.mutant-thread-prints` | `util_server_thread_console` (a thread writes the request's capture) | C4 `CaptureBySession` |
| `UnloadLend.mutant-self-waits` | the session thread's own printing: it waits for room on a full list without looking at `error_occurred` (the wait loop as it was before the move) | C5 `Ends` |
| `UnloadLend.mutant-no-session-rest` | the flush of the session thread's own text output before `writer_thread_proc_terminate = true` | C3 `AllWritten` |
| `UnloadLend.mutant-no-broadcast` | `broadcasted = true` before the joins | C5 `Ends` |
| `UnloadLend.mutant-enq-no-err-check` | `if (error_occurred) return ER_FAILED` in the enqueue retry | C5 `Ends` |
| `UnloadLend.mutant-no-wterm-wake` | `wake_up_write_blk_queue ()` after `writer_thread_proc_terminate = true` in `process_class`: the writer asleep on an empty queue sleeps for ever; a writer that finds the queue empty after the flag is set returns at once (the predicate is read under the queue's lock), so only a writer asleep before the flag misses the wake (`WFlush` under this mutant) | C5 `Ends` |
| `UnloadFetch.mutant-no-busy-wait` | the wait for `nbusy == 0` in `unload_fetchers_run` | C9 `ClassBound` |
| `UnloadFetch.mutant-import-ignored` | the import error check in `unload_fetcher_thread` and in `unload_fetchers_start` (each restores C8 alone: `unload_fetchers_start` stops the pool on an import error, the thread skips its loop) | C8 `OneSnapshot` |
| `UnloadFetch.mutant-no-job-update` | the copy of `job` in the fetcher's wait loop | C10 `OnePart` |
| `UnloadFetch.mutant-ignore-nactive` | the skip of a slot above `nactive` (N = 3) | C10 `OnePart` |
| `UnloadFetch.mutant-giveup-no-stop` | `unload_fetchers_stop` in `extract_objects_give_up` | C6 `NoFetcherAfterRun` |
| `UnloadFetch.mutant-no-tran-free` | the commit and free of the fetcher's transaction at its end | C7 `NoTranLeft` |
| `UnloadFetch.mutant-no-error-keep` | keeping the first fetch error under the mutex | C11 `ErrorKept` |
| `UnloadFetch.mutant-no-start-wait` | the wait for `nstarted` before the slots' errors are read | C12 `Ends` |
| `UnloadFetch.mutant-no-failure-wake` | `wake_up_adders ()` at the end of a failing extractor: the fetchers that fill the list after its drain ended sleep in `add`, and nothing else takes an area off the list of that class | C12 `Ends` |
| `UnloadFetch.mutant-no-half-broadcast` | the broadcast of `m_not_full` in `copyarea_list::get` when the list comes down to half | C12 `Ends` |

## Witnesses

`witness-done-clean` (a class ends without a fault), `-writer-error`, `-create-fail`, `-extractor-error` (it
ends after each fault), `-waited` (an extractor waits on the condition), `-self` (the session's thread prints an area
itself), `-self-mid` (a class ends without a fault after it queued a block in the middle of an area), `-self-merged`
(its text output holds two areas), `-self-rest` (it holds rows when the extractors are joined), `-self-given-up`
(its enqueue meets a full queue after an error), `-rest-given-up` (the session's thread gives a joined extractor's rest up),
`-merged` (a thread's text output holds two areas).

Found while modeling: `copyarea_list::add` waited for room without looking at `error_occurred` (the wait loop
is older than the move). When the last extractor ends with an error between the session thread's loop test and
its add to a full list, nothing reads the list again; `mutant-self-waits` is that wait. In the tool the
user killed the process; in the server the session's thread would spin for ever. The check is in `add` (the SA
build still waits there); in the server the session's thread no longer waits on the list at all.

UnloadFetch: `witness-done-with-pool` (an unload of K classes read by the pool ends without a fault), `-add-waited`
(a fetcher sleeps on `m_not_full` for room on the list), `-woken-by-error` (a broadcast of an extractor's failure wakes it), `-fallback` (a failed
start falls back to one fetcher), `-import-fail-end` (an import error ends the unload), `-give-up` (`UNLD_FATAL_EXIT`
stops the pool), `-error-reported` (a fetch error comes back to the session's thread), `-idle-skip` (N = 3: a class
of 2 fetchers, the third skips it).

## Dead expressions

None: in the whole-directory run of 2026-12-08 no pass cfg (`UnloadLend`, the two liveness cfgs, `scale-1`) reports
a sub-expression TLC never evaluated, and none reports an action that never fired.

UnloadFetch: two, each explained by a `\* dead-ok:` line in `UnloadFetch.tla` (the idle-slot branch at N = 2, the
next-class branch of the liveness cfg's K = 1).

## Bounds

Main: 2 extractors, 3 areas, `Max = 1`, `QMax = 1`, `Keep = 2`, `MidMax = 1` (a list of one area is full after
the first add, so the session's thread prints areas itself at this bound). Scale: 2 extractors, 3 areas,
`Max = 2`, `QMax = 2`; with 3 extractors and 3 areas, and with 2 extractors and 4 areas, the check did not end in
1800 s. Liveness (its own cfgs): 2 extractors with 2 areas, and 1 extractor with 3 areas (the mutants that need
every extractor gone while areas are left). IndInv is inductive by Apalache for 2 extractors, 3 areas, `Max`,
`QMax`, `Keep` in 1..2, `MidMax` in 0..1.

UnloadFetch: main N = 2 fetchers, K = 2 classes, `Room = 1`, `PartAreas = 2` (a part fills the list, so `add`
waits); scale N = 3; liveness K = 1. IndInv is inductive by Apalache at N = 2, K = 2, `Room = 1`, `PartAreas = 2`.

## Trace validation

Instrumented build: a scratch worktree of the #744 merge `c060931037` (`~/dev/cubrid-worktree/cf744tla`, optdebug
install `~/optdebug/CUBRID-cf744tla`, removed after recording) with `traces/tooling/instrument.py` (UnloadLend:
`TLATRACE` events into `$CUBRID_TLA_TRACE_FILE` and `CUBRID_TLA_FAULT=<what>:<n>` fault points, lines added only)
and runner `traces/tooling/record.sh` / `rec_self.sh`. The unload code of the landed merge `860d46f179` differs from
`c060931037` only in unit-test code (`unload.fetch_error`, the bridge) and the fetcher's `catch (...)` that sets an
error when a throw set none, which no UnloadLend step reads. A flag read or write that the model takes as a step is
logged under one trace mutex together with the access; the test of the full list is logged inside `is_full` under
the list's lock. Runs re-recorded on 2026-12-16 (the earlier recordings of 2026-12-08 were on the code before the
merge), one class, one server start per run; `--thread-count 2` except the two runs of the session's thread, which
have one extractor. The trace cfgs keep `-difftrace`; their path files come from a scratch copy without it
(tla2path needs every variable in each state).

| cfg | Run | Verdict |
|---|---|---|
| `UnloadLendTrace.witness-trace-ok` | 330 rows, 4 areas (`--use-request-pages 1`), no fault | accepted (84 events) |
| `UnloadLendTrace.witness-trace-mid` | 40,000 rows, areas of 100 pages, each larger than a text buffer: blocks queued in the middle of an area | accepted (105 events) |
| `UnloadLendTrace.witness-trace-werr` | the writer's second block fails (`wflush:2`) | accepted (80 events) |
| `UnloadLendTrace.witness-trace-midwerr` | large areas, the writer's third block fails: the session's thread stops fetching with an area left, and the blocks queued after the writer stopped are discarded at its join (`SJoinWriter`) | accepted (90 events) |
| `UnloadLendTrace.witness-trace-eprint` | an extractor's second area cannot be printed (`eprint:2`) | accepted (56 events) |
| `UnloadLendTrace.witness-trace-fetch` | the second fetch fails (`fetch:2`) | accepted (48 events) |
| `UnloadLendTrace.witness-trace-create` | the second extractor cannot be created (`create:2`) | accepted (21 events) |
| `UnloadLendTrace.witness-trace-wcreate` | the writer cannot be created (`wcreate:1`) | accepted (24 events) |
| `UnloadLendTrace.witness-trace-self` | one extractor, 8,000 rows: the list is full and the session's thread prints areas, then queues its text after the join | accepted (693 events) |
| `UnloadLendTrace.witness-trace-selferr` | one extractor, the second area the session's thread prints fails (`sprint:2`) | accepted (454 events) |
| `UnloadLendTrace.reject-ok-add-dropped` | the `ok` run without its first `SAdd`: an extractor gets an area the session's thread never added | refused (at that `EGet`) |

The reject was a run with the writer's creation flipped to failed until this round; the unit build can make that
creation fail (`unload.wcreate`), so its path test could not show the code refusing it, and a dropped `SAdd` (which
no code path can skip) replaced it. The `midwerr` run was refused by the model before this round: after the writer's error the extractors queued
blocks the writer no longer takes, and `process_class` frees them after the writer's join
(`discard_write_blk_queue`); the model kept them queued. `SJoinWriter` now discards the queue when the unload
failed.

UnloadFetch: `traces/tooling/instrument_fetch.py` on the same scratch worktree at `ba316b504e` (the merge before
the fork tip moved; its unload code is the landed one), runner `traces/tooling/record_fetch.sh`: events of the
session's thread (`SExport` .. `SJoin`) and of each fetcher (`FAssign` .. `FExit`; `FTest`, `FFetch`; the list's
`FAdd`, `FAddCheck`, `FAddWake` for fetcher threads only), each inside the lock section of its action or right
after the unlocked read it records. The extractors are not logged: their steps and the session's end after the
pool are the trace spec's hidden steps. A class of rows of 1,920 bytes in row (VARCHAR(2000)), `-t 16` with
`--data-format 1` (two fetchers), `--use-request-pages 64`.

| cfg | Run | Verdict |
|---|---|---|
| `UnloadFetchTrace.witness-trace-ok` | one class of 6,000 rows: two fetchers, 12 areas | accepted (61 events) |
| `UnloadFetchTrace.witness-trace-two` | that class, then a class of 3 rows the session fetches itself (`SSelf`) | accepted (64 events) |
| `UnloadFetchTrace.witness-trace-intr` | a class of 60,000 rows, SIGINT 50 ms into the unload: one fetcher's fetch fails (`FFetch out=err`), the other's next area is dropped (`FAdd out=drop`), the session keeps the error | accepted (271 events) |
| `UnloadFetchTrace.reject-no-started` | the `ok` run without the second fetcher's `FStarted` | refused |

The `intr` run was refused by the model as it stood: a fetcher's loop test and its fetch were one step, and in the
run the second fetcher's fetch returned an area after the first fetcher had set `error_occurred`. `FTest` (the
unlocked read of `error_occurred`) and `FFetch` are now two steps. Not reached by a run: a part with no area (a
class with fewer heap sectors than fetchers), the import or assignment failures and the fallback, which need the
unit build's choices; the path tests run them.

What the runs changed in the model: the `eprint` run was refused by the model as it stood, because a failed print
always left the area in the thread's text and the join then had a rest to queue; in the run the print failed
before the area's first row and the rest was empty. `EPrint` and `SSelfPrint` now leave the failed area in the
text or nowhere (`lost`), and the whole directory was run again on that text.

How the trace spec follows a run: the log does not name the area a step moves and the model does not tell areas
apart, so `SAdd`, `SSelf` and `EGet` take the lowest area, and the writer's block (`BlockSets`, every subset of
the queue's areas in the model) is the lowest k areas of the queue (`TraceBlockSets`, set by the trace cfgs). A
run of 88 areas is checked in 44 s this way; following every choice did not end in 10 minutes.

Actions no run reaches: `SRest`, `SSelfRest`, `EEnq`, `SSelfEnq`, `EFlushMid` and `SSelfFlushMid` giving up on a
full queue (the queue holds 16 blocks; no run fills it), and `SSelfFlushMid` at all (the runs where the session's
thread prints have areas smaller than a text buffer). The witness cfgs reach them in the model. `WFlush` is
logged after the write, the dequeue being earlier: with a queue that is never full the order of a dequeue and an
enqueue does not change what the model accepts. The session's thread printed an area in 3 of the 3 recordings of
8,000 rows and in none of 6 recordings of 9 large areas and one of 33 small ones: a list of 3 areas fills only
when the extractor falls behind for long enough.

## Result

**RESULT: OK** — whole directory, 2026-12-17 (#744, the develop merge with the fetcher pool),
`tools/tla/tla-check --final docs/tla/CBRD-27430-U2` (run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-U2-20261217-054801-891303`, after the `no_wterm_wake` mutant was narrowed
to a writer asleep before the flag), 66 cfgs, 0 failed. TLAPS 요청 없음.

- `UnloadLend` pass: 9,652,542 distinct states, depth 55; `scale-1` 13,620,112, depth 55; `liveness`, `liveness-one`
  pass; `apalache-indinv` pass. The model changed this round: the writer's join discards the queue after a failure
  (`SJoinWriter`), extractors are created and joined in creation order (`Rank`), `WWait` and `SAddFail` steps.
- `UnloadFetch` (CBRD-28240's fetcher pool, new): pass 26,150 distinct, depth 59; `scale-1` 1,600,499, depth 83;
  `liveness` pass; `apalache-indinv` pass; 10 mutants rejected, 9 witnesses reached.
- 19 mutants rejected, 36 witness cfgs reached (16 of them recorded runs and finished runs), 2 corrupted runs refused.
- Trace runs: UnloadLend 10 runs on `c060931037`, UnloadFetch 3 runs on `ba316b504e` (Trace validation).
- Path tests: `tools/tla/mutant-paths` `RESULT: OK` for UnloadLend (9 of 9 killed) and UnloadFetch (10 of 10) on
  the merge; the UnloadFetch driver now takes the fatal end of `SClassEnd` (its third branch) and stops the fetchers
  there in the code's order (`fetch.p.join`, the fetchers' end, the return).
- Engine: fork `cas-fold-v2` merge `eb7d29e079` (parents `c0d90537dd`, develop `7722adcd0c`).

Spec sha256 (`summary.txt`):

```
827cd20ec4372ca6016bf13a4c31af5585ff8a4821bf4f76c7dae4e4a5f8b209  UnloadFetch.tla
0ede2d5e0bb1246c3f70d07a272aa74af40ca4604f044f916157e66c399bf967  UnloadFetchTrace.tla
b042680c14c1bcc4e201106763b8e25ed515043767e8d19682bf0f2f1a9ed4a3  UnloadFetchTraceData.tla
106b159fb3159efc6f665ec72ee5a94e404102a40a33e07a94e3fb195f611194  UnloadLend.tla
b1b20e15c9b018a7768f801c90c19b0172b3643da6aa920a37301c277e5a01c7  UnloadLendTrace.tla
35bec16d616fbb7934f4ab9c13038878654a91cb58688c12b8e1c3ad938d2102  UnloadLendTraceData.tla
```

Earlier record (2026-12-08):

**RESULT: OK** — whole directory, 2026-12-08, `tools/tla/tla-check docs/tla/CBRD-27430-U2 --workers 6`
(run dir `.git_ignored_dir/scratch/tla/CBRD-27430-U2-20261208-023403-1462823`), 0 failed.

- `UnloadLend` pass: 8,568,988 distinct states, depth 54. `liveness` and `liveness-one` pass. `scale-1` pass:
  12,055,796 distinct states, depth 54.
- 8 mutants rejected as expected (`create-fail-exit`, `no-join-on-throw`: `NoUseAfterLend`; `no-session-rest`,
  `writer-first`: `AllWritten`; `thread-prints`: `CaptureBySession`; `enq-no-err-check`, `no-broadcast`,
  `self-waits`: liveness).
- 12 witnesses reached. 10 recorded runs accepted, the corrupted run refused.
- `UnloadLend.apalache-indinv` pass (16 s).
- Dead expressions: none. TLAPS 요청 없음.
- Engine: fork `cas-fold-v2` `f40f72bd8e` (the tree the gate chain passed as `88e1d02d1b`; the commit message
  differs). `UnloadLend.tla` sha256 `3b2f9b9cbe50…`.

