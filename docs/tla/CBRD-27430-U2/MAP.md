# CBRD-27430 U2 — unloaddb's extractor and writer threads inside the server

Map ticket [U2 — loaddb, unloaddb, compactdb 이전](https://github.com/xmilex-git/workspace/issues/668). `unloaddb`
runs on the tool's session thread in the server. With `--thread-count N` the session's thread fetches the rows of a
class and lends its run to N extractor threads and one writer thread, which it starts and joins for each class
(`unload_object.c` `process_class`). The threads are server threads: each claims a thread entry
(`unload_server_thread`), reads records as the server does, and borrows the session thread's three run structures
(`unld_Main`, `unld_File`, `unld_Obj`), the frame of `process_class` (`UNLD_CLASS_PARAM`, the copy area list, the
`unld_server_thread` array) and the class structure of the session's workspace. Engine: fork `cas-fold-v2`, the U2
commit (sha in `## Result`).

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
| `SAdd` | `copyarea_list::add`: the wait `while (m_max <= m_used && !error_occurred)` and the link under `m_cs_lock` | one lock section per test; the yield between tests changes nothing |
| `SSignal` | `unload_fetcher`: `signaled = true; pthread_cond_signal` under `g_uci->mtx` | one mutex section |
| `STerm` | `process_class`: `extractor_thread_proc_terminate = true` | one store |
| `SBroadcast` | `process_class`: `broadcasted = true; pthread_cond_broadcast` under `g_uci->mtx` | one mutex section |
| `SJoin(e)` | `process_class`: `pthread_join` of a created extractor (`server_threads[i].tid != INVALID_THREAD_ID`) | returns only after the thread ended |
| `SRest` | `process_class`: `text_print_request_flush (&g_thr_param[i].text_output, true)`: the enqueue, or `ER_FAILED` when the queue stays full and `error_occurred` | one queue lock section per try |
| `SWriterTerm` | `process_class`: `writer_thread_proc_terminate = true` after the extractor loop | one store |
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
`process_class` only; `copyarea_list::add` ← `unload_fetcher`; `text_print_request_flush` ← `unload_printer`
(threads, and the session's thread without `--thread-count`), `process_class` (`SRest`, headers before the
threads start); `flushing_write_blk_queue` ← `unload_writer_thread`.

Not modeled, with the code fact: classes with an object-typed column run without threads (`process_class` sets
`nthreads = 0`), so no thread calls `locator_does_exist` or `locator_fetch_class`; `update_hash` for a
referenced class runs under `g_update_hash_cs_lock` on a hash file only that mutex's holder writes; the gauge is
printed by the session's thread (`gauge_show` in `unload_fetcher`); `claim_entry` failing in a thread is
`EPrint`'s error shape before the first get (the thread sets `error_occurred` and ends).

## Fault table

| Fault | UnloadLend |
|---|---|
| error return | `SFetch` (fetch error), `EPrint` (a row cannot be printed, a compressed block cannot be built), `WFlush` (write error), `SCreateFail`, `SCreateWriter` (thread cannot be created) |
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
| `UnloadLend.mutant-add-no-err-check` | `&& !error_occurred` in `copyarea_list::add`'s wait | C5 `Ends` |
| `UnloadLend.mutant-no-broadcast` | `broadcasted = true` before the joins | C5 `Ends` |
| `UnloadLend.mutant-enq-no-err-check` | `if (error_occurred) return ER_FAILED` in the enqueue retry | C5 `Ends` |

## Witnesses

`witness-done-clean` (a class ends without a fault), `-writer-error`, `-create-fail`, `-extractor-error` (it
ends after each fault), `-waited` (an extractor waits on the condition), `-add-past-full` (the session's thread
adds to a full list after an error), `-rest-given-up` (the session's thread gives a joined extractor's rest up),
`-merged` (a thread's text output holds two areas).

Found while modeling: `copyarea_list::add` waited for room without looking at `error_occurred` (the wait loop
is older than the move). When the last extractor ends with an error between the session thread's loop test and
its add to a full list, nothing reads the list again; `mutant-add-no-err-check` is that code. In the tool the
user killed the process; in the server the session's thread would spin for ever. Fixed in this commit.

## Dead expressions

Not read yet: the whole-directory run that lists them was stopped at the pause (see `## Result`).

## Bounds

Main: 2 extractors, 3 areas, `Max = 1`, `QMax = 1`, `Keep = 2`, `MidMax = 1`. Scale: 3 extractors, 3 areas,
`Max = 2`, `QMax = 2`. Liveness (its own cfgs): 2 extractors with 2 areas, and 1 extractor with 3 areas (the two
mutants that need every extractor gone while areas are left). IndInv is inductive by Apalache for 2 extractors,
3 areas, `Max`, `QMax`, `Keep` in 1..2, `MidMax` in 0..1.

## Trace validation

Instrumented build: scratch worktree of `cas-fold-v2` `218feba273` plus this ticket's change plus 262 added lines
(`TLATRACE` events into `$CUBRID_TLA_TRACE_FILE` and `CUBRID_TLA_FAULT=<what>:<n>` fault points; the diff against
the change only adds lines), optdebug, its own prefix. A flag read or write that the model takes as a step is
logged under one trace mutex together with the access. Runs recorded on 2026-12-07: one class, `--thread-count 2`,
one server start per run (the fault is the server's environment). The source the runs were built from differs
from the commit in formatting, the TLS model of the three run pointers and the threads' names only.

| cfg | Run | Verdict |
|---|---|---|
| `UnloadLendTrace.witness-trace-ok` | 330 rows, 4 areas (`--use-request-pages 1`), no fault | accepted (53 events) |
| `UnloadLendTrace.witness-trace-mid` | 40,000 rows, 5 areas of 100 pages, each larger than a text buffer: 4 blocks queued in the middle of an area | accepted (1,262 events) |
| `UnloadLendTrace.witness-trace-werr` | the writer's second block fails (`wflush:2`) | accepted (198 events) |
| `UnloadLendTrace.witness-trace-midwerr` | large areas, the writer's third block fails: the session's thread stops fetching with an area left | accepted (1,900 events) |
| `UnloadLendTrace.witness-trace-eprint` | an extractor's second area cannot be printed (`eprint:2`) | accepted (50 events) |
| `UnloadLendTrace.witness-trace-fetch` | the second fetch fails (`fetch:2`) | accepted (89 events) |
| `UnloadLendTrace.witness-trace-create` | the second extractor cannot be created (`create:2`) | accepted (21 events) |
| `UnloadLendTrace.witness-trace-wcreate` | the writer cannot be created (`wcreate:1`) | accepted (28 events) |
| `UnloadLendTrace.reject-writer-not-created` | the first run with the writer's creation flipped to failed | refused (at the writer's first event) |

Actions no run reaches: `SRest` and `EEnq`/`EFlushMid` giving up on a full queue, and `SAdd` past a full list (the
queue holds 16 blocks and the list 5 areas with two extractors; the runs never fill them). `WFlush` is logged
after the write, the dequeue being earlier: with a queue that is never full the order of a dequeue and an enqueue
does not change what the model accepts.

## Result

**미완 (paused 2026-12-07 on the user's instruction; map ticket #668 has the state).** No whole-directory
`RESULT: OK` exists yet.

- Last whole-directory run, 2026-12-07, stopped at the pause (`.git_ignored_dir/scratch/tla/CBRD-27430-U2-20261207-15*`):
  main cfg pass (2,648,086 distinct states, depth 56), both liveness cfgs pass, the 7 mutants rejected as
  expected, the 8 witnesses reached, trace cfgs `reject-writer-not-created`, `create`, `eprint`, `fetch`, `mid`
  as expected; `midwerr` was running when stopped. In the run before it (the same spec) all 8 trace witnesses
  were accepted and the reject cfg refused.
- `UnloadLend.scale-1` (3 extractors, 3 areas, `Max = 2`, `QMax = 2`) timed out at 1800 s: to do, a smaller scale
  bound or a `\* timeout:` line.
- `UnloadLend.apalache-indinv` passed on its own (`--only`, 18 s) with this spec's IndInv before `SFetchTest`
  was split from `SFetch`; it has not run since.
- Dead expressions: not read. TLAPS 요청 없음.
- Engine: fork `cas-fold-v2` branch `wip/668-u2` `e8655741c4` (not gated). The traces were recorded on the
  instrumented build of an earlier state of that source (see Trace validation).
