# SessionLifecycle (CBRD-28848 Wave W3)

trace-exempt: lifecycle protocol verified alongside live W3 optdebug/sysmalloc stress runs; trace validation deferred to final gate.

## Claim and sources

| Claim | Type | Statement | Source |
|---|---|---|---|
| C1 | safety | No `load_task` worker touches `session->rtmem_heap` (in `execute ()` or `retire ()`) after `rtmem_session_heap_destroy ()`. | `src/loaddb/load_session.cpp`: `m_unretired_task_count`, `notify_task_retired ()`, `wait_for_completion ()` |
| C2 | safety | No `stream_handle_table` op or deletion touches `session->rtmem_heap` after `rtmem_session_heap_destroy ()`, and `stream_handles_p` is NULL at `session_state_free ()` / `~session_state ()`. | `src/session/session.c`: `session_state_uninit ()`, `session_state_free ()`, `~session_state ()` |
| C3 | safety | No `PL_SESSION` worker stack runs during or after `PL_SESSION` deletion and `rtmem_session_heap_destroy ()`. | `src/session/session.c`: `session_interrupt_attached_threads ()`, `session_state_uninit ()` |
| C4 | liveness | Once `session_state_uninit ()` begins (`interrupted`), teardown eventually completes `session_freed`. | Wave W3 plan (`C4`) under weak fairness on worker task/stream/PL completion and teardown steps |

## Refinement map

| Action / Variable | Code site | Protection / One step because |
|---|---|---|
| `heapState` | `session->rtmem_heap` (`src/session/session.c`) | CAS on `session_ensure_rtmem_heap ()`; destroyed once in `session_state_uninit ()` after no worker reaches session |
| `EnsureHeap` | `session_ensure_rtmem_heap ()` (`src/session/session.c`) | Atomic CAS creating `rtmem_session_heap_t` |
| `LoadSubmit(t)` | `load_session::internal_lob_stream_open ()`, `load_batch ()` (`src/loaddb/load_session.cpp`) | `m_mutex` increments `m_active_task_count` and `m_unretired_task_count` together |
| `LoadStart(t)` / `LoadFinishExecute(t)` | `load_task::execute ()`, `notify_done ()`, `notify_done_and_tran_end ()` (`src/loaddb/load_session.cpp`) | `m_mutex` decrements `m_active_task_count`; `m_unretired_task_count` stays > 0 |
| `LoadRetireBegin(t)` | `load_task::retire ()` (`src/loaddb/load_session.cpp`) | `load_delete (hid, this)` runs before `notify_task_retired ()` |
| `LoadRetireNotify(t)` | `load_session::notify_task_retired ()` (`src/loaddb/load_session.cpp`) | Holds `m_mutex` across decrement and `m_cond_var.notify_all ()` |
| `StreamTableCreate` | `session_get_stream_handles ()` (`src/session/session.c`) | `stream_mutex` guards creation of `stream_handles_p` |
| `StreamHandleOpen(h)` / `Unpin(h)` / `Close(h)` | `stream_handle_table::begin_open ()`, `end_open ()`, `get_source ()`, `put ()`, `release ()` (`src/communication/stream_handle.cpp`) | `stream_handle_table::m_mutex` guards `m_requests` and `m_entries` |
| `PlSessionCreate` | `session_ensure_pl_session ()` (`src/session/session.c`) | Atomic CAS on `pl_session_p` |
| `PlStackPush(p)` / `PlStackPop(p)` | `cubpl::session::create_and_push_stack ()`, `pop_and_destroy_stack ()` (`src/sp/pl_session.cpp`) | `m_mutex_stack` guards `m_stack_map` and `m_cond_pl_session_done` |
| `TeardownInterrupt` | `session_interrupt_attached_threads ()` (`src/session/session.c`) | Interrupts load session and PL session |
| `TeardownWaitLoad` | `session_destroy_attached_sessions ()` -> `load_session::wait_for_completion ()` (`src/session/session.c`, `src/loaddb/load_session.cpp`) | Holds `m_mutex` waiting for `m_active_task_count == 0 && m_unretired_task_count == 0` |
| `TeardownClearStream` | `session_destroy_attached_sessions ()` -> `stream_handle_table::clear ()` (`src/session/session.c`, `src/communication/stream_handle.cpp`) | Holds `m_mutex` waiting for all pins and closing entries |
| `TeardownFreeStream` | `session_state_uninit ()` (`src/session/session.c`) | Detaches `stream_handles_p` under `stream_mutex` and deletes before `rtmem_session_heap_destroy ()` |
| `TeardownWaitPl` | `session_interrupt_attached_threads ()` -> `wait_until_pl_session_done ()` (`src/session/session.c`, `src/sp/pl_session.cpp`) | Holds `m_mutex_stack` waiting for `m_stack_map.empty ()` |
| `TeardownFreePl` | `session_state_uninit ()` (`src/session/session.c`) | Deletes `pl_session_p` before `rtmem_session_heap_destroy ()` |
| `TeardownDestroyHeap` | `session_state_uninit ()` -> `rtmem_session_heap_destroy ()` (`src/session/session.c`) | Single teardown thread after all owners freed |
| `TeardownFreeSession` | `session_state_free ()` / `~session_state ()` (`src/session/session.c`) | Asserts `stream_handles_p == NULL` |

Note: `session_interrupt_attached_threads ()` runs before `session_destroy_attached_sessions ()` in code, so `TeardownWaitPl` actually precedes `TeardownWaitLoad` and `TeardownClearStream`. The model checks `TeardownWaitPl` after `TeardownFreeStream` to keep the single linear teardown phase chain; in both orders every owner finishes before `TeardownDestroyHeap`.

## Fault table

| Fault | Status | Reason |
|---|---|---|
| error return / OOM | modeled abstractly | `LoadFinishExecute` covers error exit; `LoadRetireBegin` still runs via `retire ()` |
| interrupt / cancel | modeled | `TeardownInterrupt` fires at any active state |
| lock timeout / deadlock | not applicable | Mutexes wait briefly on worker completion with no cyclic lock order |
| conditional latch | not applicable | No page latches involved |
| crash / `kill -9` | not applicable | In-memory session heap lifecycle only |
| spurious wakeup | modeled | Condition waits re-check predicates (`TeardownWaitLoad`, `TeardownClearStream`, `TeardownWaitPl`) |
| concurrent DML / vacuum / checkpoint / HA | not applicable | Session heap objects are private to one session |
| fairness (liveness C4) | modeled | Weak fairness on worker completion/retire, handle unpin, PL stack pop, and teardown steps |

## Mutants and witnesses

| Cfg | Claims | Expected | What it tests |
|---|---|---|---|
| `SessionLifecycle.cfg` | C1, C2, C3 | `pass` | C1–C3 + `IndInv` (1 task, 1 handle, 1 PL stack) |
| `SessionLifecycle.scale-1.cfg` | C1, C2, C3 | `pass` | C1–C3 + `IndInv` (2 tasks, 2 handles, 2 PL stacks) |
| `SessionLifecycle.liveness.cfg` | C4 | `pass` | C4 (`EventuallySessionFreed`) |
| `SessionLifecycle.apalache-1.cfg` | C1, C2, C3 | `pass` | Apalache 1-step inductive proof of `IndInv` |
| `SessionLifecycle.witness-1.cfg` | C1, C2, C3 | `violation NotFullCycle` | Full cycle: load + stream + PL all used then cleanly torn down |
| `SessionLifecycle.mutant-1.cfg` | C1 | `violation NoLoadUAF` | Drops `unretiredCount = 0` guard from `wait_for_completion ()` |
| `SessionLifecycle.mutant-2.cfg` | C2 | `violation NoStreamUAF` | Frees `stream_handles_p` in `session_state_free ()` after `rtmem_session_heap_destroy ()` |
| `SessionLifecycle.mutant-3.cfg` | C3 | `violation NoPlUAF` | Drops `stackState` emptiness check from `wait_until_pl_session_done ()` |

## Dead expressions

None expected; `tla-check --final` verifies coverage.

## Result

- Date: 2026-12-29
- Verdict: `RESULT: OK` (`tools/tla/tla-check --final docs/tla/CBRD-28848-session-lifecycle`)
- Run dir: `.git_ignored_dir/scratch/tla/CBRD-28848-session-lifecycle-20261229-150705-1392304`
- Configs:
  - `SessionLifecycle`: PASS (`states=808/409 depth=21 1s`, `dead-expr-lines=246,247,294,295,296`)
  - `SessionLifecycle.scale-1`: PASS (`states=53988/13729 depth=30 2s`, `dead-expr-lines=246,247,294,295,296`)
  - `SessionLifecycle.liveness`: PASS (`states=808/409 depth=21 2s`, `dead-expr-lines=246,247,294,295,296`)
  - `SessionLifecycle.mutant-1`: PASS (`violation NoLoadUAF`, `states=1049/508 depth=15 2s`)
  - `SessionLifecycle.mutant-2`: PASS (`violation NoStreamUAF`, `states=773/390 depth=17 1s`)
  - `SessionLifecycle.mutant-3`: PASS (`violation NoPlUAF`, `states=815/406 depth=16 2s`)
  - `SessionLifecycle.witness-1`: PASS (`violation NotFullCycle`, `states=807/409 depth=21 1s`)
  - `SessionLifecycle.apalache-1`: PASS (`apalache 7s`)
- Trace validation: skipped (`trace-exempt` above)
- Engine sha: `99fbe9e8f6`
- TLAPS: TLAPS 요청 없음
- Spec sha256 (`summary.txt`):
  - `54dbc8836dd921e7b1989f376cc8ad9d7a6639b12e49f9c41db42fd7a6bd2b95  SessionLifecycle.tla`
  - `426a3e5d61b349b55f5d7f40fbff285c06a08daf0cd59ac40d53a78713174db0  SessionLifecycle.apalache-1.cfg`
  - `5bc84a4c3bddc7e346e99b940d5df39d29f125a0bb9392967a8f951b73453942  SessionLifecycle.cfg`
  - `c1b7de943b3e004bc233b7a7c16a1649b8fa39ab7204e9aae4f11f515b2c7ddd  SessionLifecycle.liveness.cfg`
  - `05a9205b80ab0e6eb0df98208349c5be400e70baa4a7f7c09a8eb49243e73f4c  SessionLifecycle.mutant-1.cfg`
  - `6198a7b86457e9a8fc545faa7a8366ff74959f422d259e65c0d96cf650fe02b3  SessionLifecycle.mutant-2.cfg`
  - `45cdad8ce7b79c4eeb0fefeaef037aa8afa20e51196ca9ea4a1bb63f77defaa4  SessionLifecycle.mutant-3.cfg`
  - `0e6b4cfaf2ab92a24f65f9d5392d1e2cc8858b5dc3faa8902d9684d348014771  SessionLifecycle.scale-1.cfg`
  - `0edeb8f08fab19108f4e86206eaab3f674563491beca94b152534c79c43ab9e6  SessionLifecycle.witness-1.cfg`
