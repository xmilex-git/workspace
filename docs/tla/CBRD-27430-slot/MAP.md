# CBRD-27430 slot — a session thread of the CAS fold holds a concurrency slot while its request runs

Map ticket [폴드 세션 스레드가 요청 실행 중 요청 풀의 concurrency slot 을 쥔다](https://github.com/xmilex-git/workspace/issues/685),
part of [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). On develop a request off the wire runs as a task
of the request worker pool, and the task holds one concurrency slot of its core (CBRD-26662):
`max_request_concurrency` bounds the tasks that run, a task that waits for a lock longer than 50 ms loses its slot
to the slot daemon and takes one back when the lock is granted, and the pool adds a stall slot when queued work
waits. In the fold a session thread calls the server functions itself, outside the pool, so none of this reached
it. The change: the outermost in-process request (`enter_server` .. `exit_server`) enters the slot pool of the
core its connection maps to, and leaves it when the request ends.

Module `SlotLend`: one core's slot pool, the sessions that share it, the slot daemon, and one lock a session
holds between two requests (so that its holder needs a slot to release it). Code read at fork `cas-fold-v2`
`3b9dd02ffc` (the implementing commit). Decisions of round 1 (orchestrator
2026-12-09, by `principles.md` "CAS fold keeps develop's behavior"): the slot is held over the server half only,
`max_request_concurrency` and the request pool's slot pool are shared with the request workers, and the deadlock
daemon's "all request handlers suspended" check is not widened to sessions (claim C5 instead).

Decision of round 2 (user 2026-12-09, #685): a released slot is not always handed to the queue's head. Handed to
a sleeping thread, the slot stays unused until that thread gets a CPU while the running threads find none and
sleep in turn (YCSB C on 8 cores, 100 clients, 48 slots: 41K ops/s against 57K before the slot; 62.6% of the
server's context switches were this wait). A request that has waited less than `REQUEST_HANDOFF_AGE` (4 ms) is
only woken: the slot goes into the pool, where a thread that enters first may take it, and the woken thread takes
it or queues again in its place. An older request is handed the slot (claim C7). Throughput comes before the
p99 of develop here (user principle 2026-12-09).

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `Conserved`, `CapOK` | safety | Every slot is in one place (free, held by a thread, on its way to a popped waiter, carried by a releaser), and no more threads hold a slot than the pool has: `max_request_concurrency` plus the stall slots the pool added. | #685 resolution ("동시에 슬롯을 쥔 엔트리 수가 `max_request_concurrency` 를 넘지 않는다"); CBRD-26662; `thread_worker_pool_elastic.hpp` `get_target_slot_count` |
| C2 | `SlotOrLost` | safety | A session runs the server half of a request with a slot, unless an interrupt ended its wait for one or its lock wait timed out. | #685 Question ("요청을 실행하는 동안 요청 풀의 concurrency slot 을 쥐고"); `concurrency_slot.cpp` `acquire_slot` (an interrupted wait returns without a slot), `thread_entry.cpp` `thread_prepare_resumption` case 0 |
| C3 | `RegOK` | safety | The list the daemon walks holds exactly the threads inside a request. | this change (`m_request_entries`); #685 fact: `steal_from_entries_if_excess` walked the pool's own contexts only |
| C4 | `IdleClean` | safety | A thread outside a request holds no slot and waits for none. | #685 "할 일" 3 ("드라이버 소켓에서 다음 요청을 기다리는 동안에는 슬롯을 쥐지 않는다") |
| C5 | `Starts`, `Resumes` | liveness | With every slot held by sessions that wait for a lock, a session that waits to start a request gets a slot, with no stall slot added; so does the granted waiter that takes its slot back. | round 1 Q3 (orchestrator 2026-12-09: the deadlock daemon's check is not widened, on the condition that TLC passes this claim); #685 resolution (CBRD-28402~28404: the server does not stop when lock waits block every slot) |
| C7 | `Starts` (with endless plain requests) | liveness | A request that waits for a slot starts although other sessions keep entering and taking the released slot first: once it has waited the handoff age, the next released slot is handed to it. | round 2 (user 2026-12-09: wake-and-retry, with a no-starvation claim); `concurrency_slot.cpp` `release_slot` (`wake_only`), `acquire_slot` (the queue keeps arrival order) |
| C9 | `HandedKept` | safety | A slot handed to a waiting thread is never taken back by an interrupt: an interrupt reaches only a waiter that is still suspended. | `thread_entry.cpp` `thread_wakeup_internal` keeps a RESUMED status the thread has not read (CBRD-28191); #698 round 2 (orchestrator 2026-12-10: the model refines the code, the guard is narrowed, the code stays) |
| C6 | `Starts` (with sleepers) | liveness | With every slot held by statements that do not end, a session that waits to start a request gets a stall slot. | develop measured 2026-12-09 (`tools/fold-v2/harness/r685/smoke-develop.log` E1: six statements that sleep 8 s on 2 slots end after 8.03–8.10 s, slots 2 → 7 → 2); `principles.md` "CAS fold keeps develop's behavior" |

Not claimed: FIFO order among waiters (the queues are bags here; the code's lists are in arrival order, and the
model keeps of it only that an aged request is served before a young one), so C7 is checked with two sessions:
which of two aged requests is served first is outside the model. The 50 ms, 500 ms and 4 ms thresholds (a wait
may be taken as long, a request as aged, at any moment), how many stall slots a ramp adds per step, and
the rebalancing of slots between cores (below, Bounds). A thread that takes its slot back after a lock wait gets
no stall slot (the pool's rule for entry waiters, unchanged): with every slot held by a statement that does not
end it waits for one to end (`liveness-sleep` runs with the deadlock check off for this reason).

## Refinement map

`cs` is `src/thread/concurrency_slot.cpp`, `te` `src/thread/thread_entry.cpp`, `el`
`src/thread/thread_worker_pool_elastic.hpp`, at `3b9dd02ffc`.

| Model step / variable | Code site | One step because |
|---|---|---|
| `Enter`, `reg`, `rq` | `network_interface_cl.c` `enter_server` (`fold_request_depth` 0 → 1) → `server_support.c` `css_request_slot_enter` → `cs` `concurrency_slot_pool::enter_request` → `acquire_slot (thread_p, ulock, true)`: the push into `m_request_entries` and the take from `m_available_slots` or the push into `m_request_wait_queue` | one core mutex section; the thread holds its entry lock from before it to the `pthread_cond_wait` |
| `rs = "susp"` and the sleep | `acquire_slot`: `resume_status = THREAD_CONCURRENCY_SLOT_SUSPENDED`, `pthread_cond_wait (&wakeup_cond, &th_entry_lock)` | the status is written under the entry lock, which the wait releases |
| `WakeGiven` | `acquire_slot`: the wait returns with `THREAD_CONCURRENCY_SLOT_RESUMED` | under the entry lock |
| `WakeIntr` | `acquire_slot`: the wait returns with `THREAD_RESUME_DUE_TO_INTERRUPT`; `ulock.lock ()`, then `release_slot` of a slot it was handed, or the erase from its queue and, with a free slot and a waiter queued, the `release_slot` of that free slot (it was left for this thread) | one core mutex section, the entry lock held |
| `Rel` | `cs` `release_slot (slot, ulock, handoff)`: the destroy of a slot over the target, the pop of `m_wait_queue`'s head, else of `m_request_wait_queue`'s (with the push of the slot into `m_available_slots` when the head is younger than `REQUEST_HANDOFF_AGE`: `wake_only`), else the push into `m_available_slots` | under the core mutex, up to the `ulock.unlock ()` before the give or the wake |
| `aged`, `Age` | `release_slot`: `steady_clock::now () - front ().arrived_at < REQUEST_HANDOFF_AGE`; `arrived_at` is written once, when the wait starts | time passes; the model lets a waiting request become aged at any moment |
| `poke`, `Poke` | `release_slot` with `wake_only`: `waiter->lock ()`, the look at `resume_status`, `thread_wakeup_already_had_mutex` with no slot given; a waiter that is gone: `ulock.lock ()` and the loop's `if (stored)` takes the slot back from the pool, if it is still there, for the next waiter | under the waiter's entry lock; the take-back is one core mutex section (merged into the step: the look's result is a local) |
| `WakeRetry` | `acquire_slot`: the wait returns with `THREAD_CONCURRENCY_SLOT_RESUMED` and no `m_slot`; `ulock.lock ()`, the loop takes a free slot or puts the thread back (a request by `arrived_at`, a thread that takes its slot back at the head of `m_wait_queue`) | one core mutex section, the entry lock held |
| `fly`, `Give` | `release_slot`: `waiter->lock ()`, the look at `resume_status`, `waiter->m_slot = std::move (slot)`, `thread_wakeup_already_had_mutex` | under the waiter's entry lock; split from the pop because the core mutex is released in between |
| `hand`, `PopHand` | `release_slot`'s loop after a give that found the waiter gone ("already INTERRUPTED": `ulock.lock ()`, next round); `cs` `distribute_slots` → `release_slot` of a slot the daemon took | one core mutex section |
| `Plain` | a request's server function that waits for no lock of another session | not shared state of the pool |
| `LockFree`, `Unlock`, `owner` | the lock manager's grant and release of one object lock (`lock_manager.c`); the grant to a waiter is `lock_grant_blocked_holder` / `lock_resume` | the lock manager's own mutex; one lock stands for the resource a session keeps between requests |
| `LockWait`, `held0`, `wflag` | `te` `thread_prepare_suspension` case `THREAD_LOCK_SUSPENDED`: `m_status = TS_WAIT`, `holder = m_slot->get_holder_pool ()`, `start_waiting ()`; the same shape in `thread_slot_wait_begin` (the execution token's wait, `transaction_exec_token.cpp` `tx_exec_token::own`) | under the entry lock |
| `WakeLock` | `te` `thread_prepare_resumption` under `if (holder)`: case 0 (timed out or interrupted: `release_slot` of a slot still held), case 1 (`stop_waiting ()`), case 2 (`acquire_slot (thread_p)`: the take or the push into `m_wait_queue`); `thread_slot_wait_end` has cases 1 and 2 | the entry lock is held from the look at `m_slot` through the core mutex section |
| `Sleep` | a statement that keeps running (`fetch_arith_ops.c` `fetch_op_sleep`) | the thread itself |
| `LeaveTake`, `mine` | `exit_server` (`fold_request_depth` 1 → 0) → `css_request_slot_leave` → `cs` `leave_request`: `slot = std::move (thread_p->m_slot)` | under the entry lock (the daemon takes a slot under it) |
| `LeaveRel` | `leave_request`: the erase from `m_request_entries`, `++m_completed_request_count`, `release_slot (slot, ulock)` | one core mutex section |
| `Snap`, `snap` | `cs` `get_request_entries` called by `steal_from_entries_if_excess` | one core mutex section; the daemon then works on its copy |
| `Steal` | `steal_from_entries_if_excess`'s `func`: `m_status == TS_WAIT && m_slot && m_slot->has_wait_expired (now)`, the move of `m_slot` into the daemon's vector | under the entry lock |
| `Expand`, `stall` | `el` `check_progress` → `expand_for_aged_queue` / `expand_for_stall` → `try_expand_for_queued_task`: `++m_stall_slot_count`, `adjust_concurrency` (a new slot, handed to the queue's head whatever its age: `release_slot (slot, ulock, true)`) for `m_slots.has_request_waiter ()`; the aged-queue rule reads `queued_at`, the last time the head joined the queue, so the 50 ms are time with no slot released | one core mutex section |
| `Shrink` | `el` `shrink_idle_slot_capacity`: `--m_stall_slot_count`, `adjust_concurrency` (free slots over the target are destroyed) | one core mutex section |
| `Interrupt` | a thread that wakes the waiter with `THREAD_RESUME_DUE_TO_INTERRUPT` (`thread_wakeup`) while it is suspended; a RESUMED status (after a give or a wake to retry) is kept and the interrupt waits for the thread's next check (`thread_wakeup_internal`, CBRD-28191) | under the waiter's entry lock |
| `LockTimeout`, `lres = "denied"` | the lock manager ends the wait without the lock (its timeout, a deadlock victim): it resumes the thread as it does for a grant (`lock_manager.c` `lock_resume`), so `thread_prepare_resumption` takes cases 1 and 2 | the lock manager |
| `LockTimeout`, `lres = "timeout"` | the wait itself is cut: `thread_suspend_timeout_wakeup_and_unlock_entry` times out, or the thread is woken with `THREAD_RESUME_DUE_TO_INTERRUPT` / `_SHUTDOWN`: case 0 | under the entry lock |
| `total`, `avail` | `m_slot_count`, `m_available_slots.size ()` | core mutex |
| `left`, `fin`, `lost`, `grown`, `passed`, `faults` | ghosts and bounds | — |

Callers of the entry points (code-index `callers`, `3b9dd02ffc`): `css_request_slot_enter` and
`css_request_slot_leave` are called only by `enter_server` and `exit_server`; `acquire_slot (thread_p)` by
`thread_prepare_resumption`, `thread_slot_wait_end` and `thread_concurrency_slot_acquire`
(`pl_execution_stack_context.hpp` `read_data_from_java`); `thread_concurrency_slot_release` by
`read_data_from_java`.

## Fault table

| Fault | Where | Modeled |
|---|---|---|
| interrupt / query cancel | the wait for a slot (`acquire_slot`), before and after a give or a wake without a slot | `Interrupt` (from `susp`, `resumed`, `retry`), `WakeIntr`; `Poke`'s branch for a waiter that is gone |
| a wake without a slot that reaches a later wait of the same thread | `release_slot` pops a request waiter, the thread is interrupted and comes to wait for its slot after a lock before the releaser locks its entry | `Poke` sets `retry` for any `susp` wait; `WakeRetry` queues the thread in the queue of its wait (`m_wait_queue` for `resumewait`) |
| lock timeout, deadlock victim | the lock wait | `LockTimeout` with `denied` (a normal resume without the lock) |
| interrupt of a lock wait, server stop | the lock wait | `LockTimeout` with `timeout`, `WakeLock`'s case 0 |
| spurious wakeup | `acquire_slot`'s `while (resume_status == THREAD_CONCURRENCY_SLOT_SUSPENDED)` loops again | not applicable: the loop reads the status under the entry lock, so a spurious return is no step |
| error return | `enter_request` and `leave_request` return nothing; a request that fails leaves through `exit_server` as any other | not applicable: the request's result does not reach the slot (`exit_server` gives the slot back after the abort handling) |
| OOM | `m_request_entries.push_back`, `m_request_wait_queue.emplace_back` | not modeled: `std::bad_alloc` in the server ends the process, as for `m_wait_queue.push_back` before the change |
| a wait for the PL server's answer | `read_data_from_java`: `thread_concurrency_slot_release` before the receive, `thread_concurrency_slot_acquire` after | not a new step: the release is `WakeLock`'s timeout release without the timeout, the take-back is `WakeLock` case 2; the thread is blocked in the receive in between (not `run`); measured by the smoke's E5 on develop and the fold |
| the log sender's wait (`THREAD_CSS_QUEUE_SUSPENDED` with `stop_phase == THREAD_STOP_LOGWR`) | `thread_prepare_suspension` keeps the slot | not applicable to a session: the fold's sender waits in `poll` on its socket inside one request (`network_interface_sr.cpp` `xlog_serve_log_pages`) and keeps the slot for the whole request, which is `Sleep` |
| server stop | `server_support.c` `css_init`'s end: `cubconn::adoption::stop ()` joins the session threads before `css_stop_all_workers` and the pool's destruction | not modeled: no session thread is inside a request when the pool goes |
| crash / `kill -9` | — | not applicable: the pool has no durable state |
| concurrent DML, vacuum, checkpoint, HA apply, nested statement | — | not applicable: no page or snapshot is read by the change |
| a request worker's task on the same pool | `get_task_and_slot_or_become_available`, `try_dispatch_queued_task` take from `m_available_slots` | not modeled as a role: a task takes and releases a slot as a session's `Enter` take and `LeaveRel` do (no queue wait: a task without a slot stays in the task queue), so a session stands for it |
| fairness | `Spec` | weak fairness on each session's steps, the give, the carried slot's release, the daemon's copy, steal and expand: the threads run, and the daemon loops every 50 ms (`concurrency_slot_daemon::create_daemon`); none on `Interrupt`, `LockTimeout`, `Shrink` |

## Mutants

| Mutant | cfg | Claim | Kills |
|---|---|---|---|
| `no_steal` — the daemon takes no slot from a session | `mutant-no-steal` | C5 | `Starts` (liveness) |
| `no_register` — the thread is not put on the daemon's list | `mutant-no-register`, `mutant-no-register-starves` | C3, C5 | `RegOK`; `Starts` (liveness) |
| `enter_no_wait` — a request with no free slot runs without one | `mutant-enter-no-wait` | C1, C2 | `SlotOrLost` |
| `steal_running` — the daemon takes the slot of a running thread | `mutant-steal-running` | C2 | `SlotOrLost` |
| `resume_no_reacquire` — a granted waiter whose slot was taken runs on without one | `mutant-resume-no-reacquire` | C2 | `SlotOrLost` |
| `leave_no_release` — the request's end drops its slot | `mutant-leave-no-release` | C1 | `Conserved` |
| `give_unchecked` — the give does not look at the waiter's status | `mutant-give-unchecked` | C4 | `IdleClean` |
| `no_expand_request` — a waiting request is not queued work for the pool | `mutant-no-expand-request` | C6 | `Starts` (liveness) |
| `never_aged` — no request is ever handed a slot (every release only wakes) | `mutant-never-aged` | C7 | `Starts` (liveness) |
| `intr_resumed` — an interrupt overwrites a RESUMED status (a slot handed, or a wake to retry) | `mutant-intr-resumed` | C9 | `HandedKept` |

`no_steal` and `no_register-starves` run with `MaxStall = 0`: with stall slots allowed the waiting request gets one,
so the claim would hold by the second mechanism (`el` `try_expand_for_queued_task`'s request branch) and the
mutant would survive (cubrid-tla P74).

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-request-waited` | a request waits in the queue |
| `witness-stolen-resumed` | a granted lock waiter whose slot was taken waits to take one back |
| `witness-grown` | a stall slot is added |
| `witness-shrunk-back` | after stall slots the pool is back at `Slots` with every session done |
| `witness-passed-on` | a give finds its waiter gone and the slot goes on |
| `witness-ran-without-slot` | a request runs without a slot after an interrupt or a timeout |
| `witness-requeued` | a woken waiter finds the slot taken and queues again |

## Dead expressions

| Lines | Why |
|---|---|
| SlotLend.tla:129 | `Rel`'s destroy of a slot over the target: the target drops with no free slot only by a runtime change of `max_request_concurrency` (`el` `adjust_runtime_parameter`), which is not modeled; `Shrink` always finds a free slot to destroy (`el` `shrink_idle_slot_capacity` returns when `m_slots.available_slots () == 0`) |
| SlotLend.tla:134, SlotLend.tla:135, SlotLend.tla:146 | `Rel` as `WakeIntr` calls it for a slot left in the pool: it never meets a thread that takes its slot back (`Rel` serves those first, so a slot is in the pool only when none waits, and `WakeLock` takes a free slot without queueing), and it is called only with a waiter queued, so it never stores the slot; both branches fire where a request's end calls `Rel` |
| SlotLend.tla:148, SlotLend.tla:305 | `WakeLock` running on without a slot, and `NoRel` as that branch calls it: `mutant-resume-no-reacquire` only |
| SlotLend.tla:163 | `Enter` running without a slot: `mutant-enter-no-wait` only |
| SlotLend.tla:317, SlotLend.tla:319, SlotLend.tla:320 | `Sleep`: only with `Sleepers` (`liveness-sleep`, `mutant-no-expand-request`) |
| SlotLend.tla:130, SlotLend.tla:140, SlotLend.tla:143, SlotLend.tla:145, SlotLend.tla:214, SlotLend.tla:216, SlotLend.tla:217, SlotLend.tla:219, SlotLend.tla:220, SlotLend.tla:226, SlotLend.tla:227, SlotLend.tla:238, SlotLend.tla:297, SlotLend.tla:299, SlotLend.tla:300, SlotLend.tla:301, SlotLend.tla:395, SlotLend.tla:400, SlotLend.tla:401, SlotLend.tla:405, SlotLend.tla:407, SlotLend.tla:408, SlotLend.tla:409 | the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` as it calls it, the give that finds its waiter gone, `WakeLock`'s case 0 and its branch for a request that already lost its slot; all fire in `SlotLend.cfg` |
| SlotLend.tla:188 | `WakeRetry` putting back a thread that takes its slot back after a lock: a wake without a slot reaches that wait only when an interrupt ended the request wait it was sent for, and the one fault of `liveness-wake-passed` is not always spent there in the runs its property needs; fires in `SlotLend.cfg` |
| SlotLend.tla:200, SlotLend.tla:201 | `Poke`'s branch for a waiter that is gone: needs a fault (`MaxFault = 0` in the liveness cfgs of C5, C6, C7); fires in `SlotLend.cfg` and `liveness-wake-passed` |
| SlotLend.tla:252, SlotLend.tla:254, SlotLend.tla:255 | `Plain`: off in the liveness cfgs but `liveness-nostarve` (`PlainOn = FALSE`, Bounds); fires in `SlotLend.cfg` |
| SlotLend.tla:303 | `WakeLock` case 1 (the slot was kept) in `liveness-starts` and `liveness-nostarve`: with one slot and no stall slot the lock's holder cannot run its release while the waiter keeps the slot, so every grant comes after the daemon took it; fires in `SlotLend.cfg` |
| SlotLend.tla:362, SlotLend.tla:365, SlotLend.tla:373, SlotLend.tla:374, SlotLend.tla:377, SlotLend.tla:378, SlotLend.tla:380, SlotLend.tla:384, SlotLend.tla:386, SlotLend.tla:389, SlotLend.tla:390 | `Expand` and `Shrink` in the cfgs with `MaxStall = 0` (`liveness-starts`, `liveness-nostarve`, `liveness-wake-passed`: the claim is that the mechanism named holds without a stall slot), and `Expand`'s give to a thread that takes its slot back in `liveness-sleep`; fire in `SlotLend.cfg` |

## Bounds

`SlotLend.cfg`: 3 sessions, 1 slot, 1 stall slot, 1 transaction each (two requests and any number of plain ones),
1 fault. `scale-2`: 2 slots (2 slots, 2 stall slots, 2 transactions and 2 faults did not end: 38M distinct states after 41 minutes, the queue still growing). The inductive check (Apalache,
`apalache-indinv`): 3 sessions, `Slots` 1..2, `MaxStall` 0..2, `MaxTx` 1..2, `MaxFault` 0..2, plain requests on
and off. The liveness cfgs of C5 and C6 run without plain requests (the bag queues are not FIFO: two sessions'
endless plain requests would starve a third only in the model) and without faults; `liveness-nostarve` (C7) has
plain requests and two sessions, no stall slot (the handoff age alone must start the request);
`liveness-wake-passed` has one fault and no stall slot.

Not covered: more than one core. A slot the daemon moves to another core (`steal_from_cores_if_excess`,
`distribute_slots`) is released at its owner or its holder by `return_to_pool`, each a `Rel` of that pool;
`leave_request` takes that path for a slot whose owner is another pool. The moves themselves are the pool's
code before the change.

## Trace validation

Instrumented build: a scratch worktree of the change with `tools/fold-v2/harness/r685/tla/instrument.py` (lines
added only: `r685-instrumented.diff`), optdebug, its own prefix. The server ran on one CPU (one core, one slot
pool) with `max_request_concurrency=1` and `stored_procedure=no` (no request worker takes a slot), driven by
`tla/record.sh`; `tla/names.py` renames the thread entry indexes to `s1`..`s3`. `SlotLendTrace` reads a run with
`Snap`, `Plain`, `LockFree`, `Unlock`, `Age`, `Interrupt` and `LockTimeout` unseen; `Renew` gives an idle session
its transactions again (a thread entry serves one connection after another).

| Run | What it did | Events | Accepted |
|---|---|---|---|
| `lend` | a session holds a row 3 s, a second waits for it (its slot is taken after 50 ms), a third runs a statement, the waiter takes a slot back; one young request is woken without a slot | 469 | `witness-trace-lend` |
| `sleep` | three statements sleep 2 s on one slot: two stall slots handed to the waiters, then two shrinks; 4 wakes without a slot | 468 | `witness-trace-sleep` |
| `kept` | two sessions update one row 12 times each: a lock wait shorter than the threshold keeps the slot (`WakeLock out=kept`); 7 gives to aged requests, 2 wakes without a slot | 1132 | `witness-trace-kept` |
| `timeout` | `lock_timeout=1s`: the waiter is denied the lock after its slot was taken and takes a slot back (`Acq`) | 316 | `witness-trace-timeout` |
| `retry` | three sessions run 8 short statements each: 6 young requests are woken without a slot (`rel=wake`, `Poke`); 5 take the slot, one finds it taken and queues again (`WakeRetry out=queue`) | 1173 | `witness-trace-retry` |
| `lend-steal-dropped` | `lend` without its `Steal` event | 468 | refused (`reject-lend-steal-dropped`) |
| `sleep-give-dropped` | `sleep` without its first `Give` event | 467 | refused (`reject-sleep-give-dropped`) |
| `retry-poke-dropped` | `retry` without its first `Poke` event | 1172 | refused (`reject-retry-poke-dropped`) |

Actions no run reached, with the reason:

- `WakeIntr`, `Interrupt`, and with them `Poke` with `out=gone`, the slot `WakeIntr` passes on and `WakeRetry` of a
  thread that takes its slot back after a lock: a cancel does not wake a thread that waits for a slot. Tried on
  `42c42f6bae`: server with `CUBRID_TLA_NO_EXPAND=1`, one statement sleeps 5 s on the only slot, a second csql
  waits in the queue and gets SIGINT: it ended 3021 ms later, when the sleeper ended, with its result (no
  `WakeIntr` event). The interrupted return is the pool's code before the change; the model keeps it as a fault,
  and the slot it passes on is checked by TLC only. The build logs the passed-on slot as a `PopHand` after `WakeIntr has=0` and the
  take-back after `Poke out=gone` as the next `PopHand`, where the model has one step each: a run that reaches
  them needs the trace spec extended first.
- `WakeLock`'s case 0 (`lres = "timeout"`): needs an interrupt or the server's stop during a lock wait; the
  lock manager's own timeout resumes the thread normally (run `timeout`).
- `Give` with `out=passed`, `PopHand` after it: the window is the few instructions between `release_slot`'s
  pop and its lock of the waiter, and needs the interrupt above.
- `LockWait` with `held=0`, `WakeLock` with `out=noholder`: a request that already lost its slot to an interrupt.
- `Sleep`: a statement that never ends is a model device; a statement that sleeps and ends is a `Plain` request.


## Result

2026-12-10 (#698 round 2, `Interrupt` reaches only a suspended waiter; C8 and `intr_no_pass` removed, C9
`HandedKept` and `intr_resumed` added; NotFinished witnesses and Followable from #698): `tools/tla/tla-check
docs/tla/CBRD-27430-slot` → `RESULT: OK`, 37 cfgs, 0 failed, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-slot-20261210-064931-1620881`. The table below is this run.

2026-12-09 (round 2, the handoff age): `tools/tla/tla-check docs/tla/CBRD-27430-slot` → `RESULT: OK`, 34 cfgs,
0 failed, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-slot-20261209-194853-2405948` (deleted). TLAPS 요청 없음.
The round-1 run (27 cfgs, model without the handoff age, `SlotLend.tla` sha256 `dbd4c615…`) was `RESULT: OK` on
the same day.

| cfg | Result |
|---|---|
| `SlotLend` | pass, 104,327,063 states / 18,224,447 distinct, depth 43 |
| `SlotLend.scale-2` | pass, 128,685,842 / 22,628,301, depth 45 |
| `SlotLend.liveness-starts` (C5) | pass, 55,831 / 18,845, depth 32 |
| `SlotLend.liveness-sleep` (C6) | pass, 1,125,322 / 259,063, depth 40 |
| `SlotLend.liveness-nostarve` (C7) | pass, 6,589 / 2,349, depth 24 |
| `SlotLend.liveness-wake-passed` | pass, 1,762,613 / 464,612, depth 39 |
| `SlotLend.apalache-indinv` | pass: `IndInv` is inductive |
| 11 mutant cfgs | each fails as expected (Mutants) |
| 7 witness cfgs, 4 `witness-finished-*` | each reached (Witnesses, Path tests) |
| `SlotLendTrace.witness-trace-{lend,sleep,kept,timeout,retry}` | accepted (depth 630, 620, 1516, 429, 1566) |
| `SlotLendTrace.reject-{lend-steal-dropped,sleep-give-dropped,retry-poke-dropped}` | refused |

Spec sha256 (`summary.txt` of the run):

```
2ad48bff6ea84d8d1fe76114f75bfde7c240b4f75bad030aa9aa501e9df02dad  SlotLend.tla
1f5a92a7ad7d3b901c0dd7ee46d9c70d2f819e99da16b3f2f4ba395f30bae427  SlotLendTrace.tla
29b0066e2c0d9f12687074829f8bca1a1b3ccebe29a80058047c4791bec8123c  SlotLendTraceData.tla
```

Engine: fork `cas-fold-v2` `3b9dd02ffc`. The traces ran on the instrumented optdebug build of the same
`src/thread` code on the commit's parent before its rebase (`ea1f6a6393`): that tree plus
`tools/fold-v2/harness/r685/tla/r685-instrumented.diff` (adds lines only), libcubrid `5840203ae160`, prefix
`~/optdebug/CUBRID-tla685`, deleted after the runs. The rebase brought two commits that touch no file under
`src/thread`.

Not covered: the number of cores (one slot pool), the length of `REQUEST_HANDOFF_AGE` and of the CPU's run queue
(`Age` is an action that may fire at any time), the `sched_yield` before the queue (it changes no state of the
pool), throughput.

## Path tests (#698, cubrid-unit-test)

The paths TLC finds are driven through the code in the fork's `unit_tests/tla_paths/CBRD-27430-slot/`
(`test_slot_lend_paths.cpp`, local branch `ws698-slot-unit` until #697 lands it): one ctest item per witness, mutant,
trace-witness and reject cfg and per liveness cfg through `witness-finished-*`, each with an `_mc` twin. The engine
marks the model steps with `UNIT_TEST_STEP` sites (`slot.wait`, `slot.woken`, `enter.done`, `leave.took`,
`leave.done`, `rel.popped`, `rel.gave`, `rel.missed`, `suspend.wait`, `suspend.woken`, `suspend.done`) and decides
`Age` and the steal threshold through `UNIT_TEST_CHOICE` (`slot.young`, `slot.wait_expired`).
`tools/tla/mutant-paths` proves each mutant item on a build with `mutants/<Mutant>.patch`.
On the pilot branch `545dd255b1`: `ctest -L tla` 60 of 60 (30 paths with their `_mc` twins), `mutant-paths`
`RESULT: OK`, 11 of 11 mutant items fail on their mutant builds.

What the paths showed (2026-12-10), and what changed in the model for it:
- `Interrupt` was enabled with `rs[s]` = `resumed` or `retry`; the code's interrupt reaches only a suspended waiter
  (CBRD-28191). The guard is now `rs[s] = "susp"` (C9 `HandedKept`, mutant `intr_resumed`). It removed the witness
  `witness-handed-then-interrupted` (the outcome is unreachable: in `acquire_slot` the interrupted return that
  releases a slot "handed over and just after interrupted" never runs) and the claim C8 with its mutant
  `intr_no_pass`: an interrupt that reaches a suspended waiter after a release left a slot in the pool for it is
  answered twice, by that waiter's pass of the free slot and by the releaser's loop, which takes the slot back when
  it finds the waiter gone; without the pass `Starts` still holds (TLC, 1,354,061 states), so no mutant can show the
  pass necessary. The pass branch is reachable and stays in the code.
- An idle session may `Enter` while a slot it released is in `fly` or `poke`; the code's releaser is that same
  thread and finishes the give or the wake before its call returns. Paths the code must follow are generated under
  `ACTION_CONSTRAINT Followable` (`witness-requeued`).
