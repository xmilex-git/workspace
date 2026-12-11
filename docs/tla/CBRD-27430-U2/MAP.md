# CBRD-27430 U2 — unloaddb's extractor and writer threads inside the server

Map ticket [U2 — loaddb, unloaddb, compactdb 이전](https://github.com/xmilex-git/workspace/issues/668). `unloaddb`
runs on the tool's session thread in the server. With `--thread-count N` the session's thread fetches the rows of a
class and lends its run to N extractor threads and one writer thread, which it starts and joins for each class
(`unload_object.c` `process_class`). The threads are server threads: each claims a thread entry
(`unload_server_thread`), reads records as the server does, and borrows the session thread's three run structures
(`unld_Main`, `unld_File`, `unld_Obj`), the frame of `process_class` (`UNLD_CLASS_PARAM`, the copy area list, the
`unld_server_thread` array) and the class structure of the session's workspace. Engine: fork `cas-fold-v2`, the U2
commit (sha in `## Path tests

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
| `SAdd`, `SSelf`, `SSignal` | `unload.s.add`; choice `unload.list_full` (the list's `Max`); `unload.s.signal` |
| `SSelfPrint`, `SSelfFlushMid`, `SSelfEnq`, `SSelfFail`, `EPrint`, `EFlushMid`, `EEnq` | `unload.p.row`, `unload.p.flush_mid`, `unload.p.flush_last` (`unload_printer`); choices `unload.print_error` (a row that fails: at its first row when the model loses the area, at a later row when its rows stay in the text), `unload.flush` (a block queued after a row, `Keep` and `MidMax`), `unload.q_room` (`QMax`); a full queue retries at `unload.q.full`; `unload.s.sfail` |
| `STerm`, `SBroadcast`, `SJoin`, `SRest`, `SSelfRest`, `SWriterTerm`, `SJoinWriter`, `SLeave` | `unload.s.term`, `unload.s.bcast`, `unload.s.join`, `unload.s.rest`, `unload.s.rested`, `unload.s.srest`, `unload.s.wterm`, `unload.s.wjoin`, `unload.s.leave`, then the request's return |
| `ELoop`, `EGet`, `ERecheck`, `EWake`, `EExit` | `unload.e.loop` (in the loop test), `unload.e.get`, `unload.e.recheck`, `unload.e.wait`, `unload.e.drain`, `unload.e.exit`; a thread that ended parks at `unload.t.end` until the session joins it |
| `WLoop`, `WFlush`, `WExit` | `unload.w.loop`, `unload.w.flush` (before each dequeue), `unload.w.exit`; choice `unload.write_error` |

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
(`reject-writer-not-created`) flips an outcome of a recorded run; `tools/tla/tla2path --reject` writes a path only for
a run with one event dropped, so it has no item (`witness-trace-wcreate` follows a writer that is not created).

## Result`).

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
| `SAdd`, `SSelf` | `unload_fetcher`: `copyarea_list::is_full ()` under `m_cs_lock`, then `add` (the link under `m_cs_lock`) or the area stays with the session's thread | only the session's thread adds, so a list seen with room still has it at the link (`add`'s wait loop is never entered in the server); a list seen full is `SSelf`'s step |
| `shold`, `smid` | the area `unload_printer` is in on the session's thread, and the blocks it queued while in it | the thread's own |
| `SSelfPrint` | `unload_fetcher`: `make_desc_obj` once, `unload_printer (fetch_area, desc_obj, g_uci->session_out)`; an error leaves the loop | touches the session thread's own desc object and text output and the class it owns; what it prints about an error goes to the tool's stream, which is the session thread's to write |
| `SSelfFlushMid`, `SSelfEnq` | `unload_printer`: `text_print_request_flush` on the session thread's text output, as `EFlushMid` and `EEnq` | one queue lock section per try |
| `SSelfFail` | `unload_fetcher` after the loop: `if (error != NO_ERROR) error_occurred = true` | one store |
| `SSelfRest` | `process_class`: `text_print_request_flush (unld_cls_info.session_out, true)` after the extractor loop, before `writer_thread_proc_terminate = true` | one queue lock section per try |
| `SSignal` | `unload_fetcher`: `signaled = true; pthread_cond_signal` under `g_uci->mtx` | one mutex section |
| `STerm` | `process_class`: `extractor_thread_proc_terminate = true` | one store |
| `SBroadcast` | `process_class`: `broadcasted = true; pthread_cond_broadcast` under `g_uci->mtx` | one mutex section |
| `SJoin(e)` | `process_class`: `pthread_join` of a created extractor (`server_threads[i].tid != INVALID_THREAD_ID`) | returns only after the thread ended |
| `SRest` | `process_class`: `text_print_request_flush (&g_thr_param[i].text_output, true)`: the enqueue, or `ER_FAILED` when the queue stays full and `error_occurred` | one queue lock section per try |
| `SWriterTerm` | `process_class`: `writer_thread_proc_terminate = true` after the extractor loop and the session thread's own rest | one store |
| `SJoinWriter` | `process_class`: `pthread_join (server_threads[nthreads].tid)` when created | returns only after the thread ended |
| `SLeave` | `process_class` returns, or `UNLD_FATAL_EXIT ()` after the joins; at the request's end `unloaddb_server_request` deletes the run structures | the frame is gone at the return |
| `Lent` (in every thread action) | the thread reads `unld_Main`/`unld_File`/`unld_Obj`, `g_uci`, `g_thr_param`, `server_threads[i]` | ghost |
| `ELoop(e)` | `unload_extractor_thread`: `while (extractor_thread_proc_terminate == false)` | one volatile read |
| `EGet(e)` | `copyarea_list::get` under `m_cs_lock`, in the loop and in the drain after it; after an error the drain only puts the node on the free list | one lock section |
| `ERecheck(e)` | `else if (extractor_thread_proc_terminate == false)` | one volatile read, apart from the wait |
| `EWake(e)` | `pthread_mutex_lock (&g_uci->mtx); while (!signaled && !broadcasted) pthread_cond_wait; signaled = false; unlock` | the predicate loop makes the wait one step that is enabled when a flag is set; a spurious wakeup re-enters the wait |
| `hold[e]`, `mid[e]` | the area `unload_printer` is in, and the blocks it queued while in it | the thread's own |
| `EFlushMid(e)` | `unload_printer`: `text_print_request_flush` after a row that is not the area's last finds the text buffer full and queues the block (the rows of the areas kept before and a part of this one); a full queue is retried until `error_occurred` | one queue lock section per try |
| `EPrint(e)` | `unload_printer`: `desc_disk_to_obj`, `process_object` into the thread's `text_output`; an error breaks the loop; `fprintf (stderr …)` goes to the thread's text (`util_server_thread_console`) | touches only the thread's own objects and the read-only class |
| `EEnq(e)` | `text_print_request_flush` after the area's last row: keep the block (while the buffer has room: `Keep`), or `write_block_queue::enqueue`; a full queue is retried after `YIELD_THREAD ()` until `error_occurred` | one queue lock section per try; the flag read is its own step, modeled in the same action because the retry re-reads it |
| `EExit(e)` | `if (thr_ret != NO_ERROR) error_occurred = true;` then `unload_server_thread` ends its console and retires its entry | one store; the wrapper's epilogue writes `th->said`, which is in the lent frame |
| `WLoop` | `unload_writer_thread`: `while (writer_thread_proc_terminate == false)` | one volatile read |
| `WFlush` | `flushing_write_blk_queue`: `dequeue` under `m_cs_lock`, `write_object_file`; an error ends the thread | one lock section, then a write to the descriptor only this thread writes |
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

## Fault table

| Fault | UnloadLend |
|---|---|
| error return | `SFetch` (fetch error), `EPrint`, `SSelfPrint` (a row cannot be printed, a compressed block cannot be built), `WFlush` (write error), `SCreateFail`, `SCreateWriter` (thread cannot be created) |
| interrupt / query cancel | the tool's SIGINT or hang-up interrupts the transaction: `locator_fetch_all` returns `ER_INTERRUPTED`, which is `SFetch`'s error branch; the threads call nothing that checks an interrupt |
| OOM | `std::bad_alloc` or `unload_fatal` in the fetcher is `SFetch`'s error branch (caught, joined, rethrown); in a thread it is caught by `unload_server_thread` (`EPrint`'s error shape) |
| crash / kill -9 | the tool: as the interrupt; the server: all state is memory, the object file is partial as before the move |
| spurious wakeup | `EWake` is guarded by the flags, so a wakeup without a flag is no step |
| lock timeout, deadlock victim | not applicable: the fetch takes its class lock before the threads start; a timeout is a fetch error |
| conditional latch, concurrent DML, vacuum, checkpoint, HA apply, nested statement | not applicable: the threads read copy areas the fetch already filled and fix no page |

Environment: C5 assumes weak fairness of every thread (the scheduler runs a runnable thread) and strong fairness
of an extractor's enqueue (`SF_vars(EEnq(e) /\ qb' # qb /\ UNCHANGED <<hold, mid>>)`): the retry is a yield loop, not a queue of waiters, so
an extractor that always finds the queue refilled by the others would wait for ever; the code relies on the
writer draining faster than that, as it did in the tool.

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

## Dead expressions

None: in the whole-directory run of 2026-12-08 no pass cfg (`UnloadLend`, the two liveness cfgs, `scale-1`) reports
a sub-expression TLC never evaluated, and none reports an action that never fired.

## Bounds

Main: 2 extractors, 3 areas, `Max = 1`, `QMax = 1`, `Keep = 2`, `MidMax = 1` (a list of one area is full after
the first add, so the session's thread prints areas itself at this bound). Scale: 2 extractors, 3 areas,
`Max = 2`, `QMax = 2`; with 3 extractors and 3 areas, and with 2 extractors and 4 areas, the check did not end in
1800 s. Liveness (its own cfgs): 2 extractors with 2 areas, and 1 extractor with 3 areas (the mutants that need
every extractor gone while areas are left). IndInv is inductive by Apalache for 2 extractors, 3 areas, `Max`,
`QMax`, `Keep` in 1..2, `MidMax` in 0..1.

## Trace validation

Instrumented build: scratch worktree of the commit this record names (`## Result`) plus 290 added lines
(`TLATRACE` events into `$CUBRID_TLA_TRACE_FILE` and `CUBRID_TLA_FAULT=<what>:<n>` fault points; the diff,
`tools/fold-v2/harness/u2/tla/u2-instrumented.diff`, only adds lines), optdebug, its own prefix. A flag read or
write that the model takes as a step is logged under one trace mutex together with the access; the test of the
full list is logged inside `is_full` under the list's lock. Runs recorded on 2026-12-08, one class, one server
start per run (the fault is the server's environment); `--thread-count 2` except the two runs of the session's
thread, which have one extractor.

| cfg | Run | Verdict |
|---|---|---|
| `UnloadLendTrace.witness-trace-ok` | 330 rows, 4 areas (`--use-request-pages 1`), no fault | accepted (82 events) |
| `UnloadLendTrace.witness-trace-mid` | 40,000 rows, 5 areas of 100 pages, each larger than a text buffer: 4 blocks queued in the middle of an area | accepted (375 events) |
| `UnloadLendTrace.witness-trace-werr` | the writer's second block fails (`wflush:2`) | accepted (82 events) |
| `UnloadLendTrace.witness-trace-midwerr` | large areas, the writer's third block fails: the session's thread stops fetching with an area left | accepted (490 events) |
| `UnloadLendTrace.witness-trace-eprint` | an extractor's second area cannot be printed (`eprint:2`); the extractor that fails has printed nothing before | accepted (65 events) |
| `UnloadLendTrace.witness-trace-fetch` | the second fetch fails (`fetch:2`) | accepted (48 events) |
| `UnloadLendTrace.witness-trace-create` | the second extractor cannot be created (`create:2`) | accepted (19 events) |
| `UnloadLendTrace.witness-trace-wcreate` | the writer cannot be created (`wcreate:1`) | accepted (20 events) |
| `UnloadLendTrace.witness-trace-self` | one extractor, 8,000 rows, 88 areas: the list (3 areas) is full at 45 fetches and the session's thread prints those 45 areas, then queues its text after the join | accepted (679 events) |
| `UnloadLendTrace.witness-trace-selferr` | one extractor, 10 areas, the second area the session's thread prints fails (`sprint:2`): `SSelfFail`, and the area it printed before is still queued and written | accepted (117 events) |
| `UnloadLendTrace.reject-writer-not-created` | the first run with the writer's creation flipped to failed | refused (at the writer's first event) |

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

