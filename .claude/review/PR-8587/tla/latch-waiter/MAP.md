# PageLatchWaiter — PR 8587 (CBRD-28163), head 76a68499e

Code: PR head `76a68499eb118d516476124d981518b4934d2ae7` (merge-base develop `cf9ef2888`): `src/storage/page_buffer.c`
(`pgbuf_latch_bcb_upon_fix`, `pgbuf_block_bcb`, `pgbuf_timed_sleep`, `pgbuf_timed_sleep_error_handling`,
`pgbuf_unlatch_bcb_upon_unfix`, `pgbuf_wakeup_reader_writer`, `pgbuf_lockfree_fix_ro`, `pgbuf_lockfree_unfix_ro`,
`pgbuf_wake_flush_waiters`), `src/thread/thread_entry.cpp` (`thread_suspend_timeout_wakeup_and_unlock_entry`).
Shared state: one BCB's atomic latch word (mode, fix count, `waiter_exists`) and wait queue, guarded by the BCB mutex
(the latch word also by CAS for the lock-free READ paths), and each thread entry's `request_latch_mode` /
`resume_status`, guarded by its `th_entry_lock`.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | With no thread between giving up and its error handling, `waiter_exists` is set exactly when a blocked reader or writer is queued | safety | JIRA Acceptance Criteria 2 ("BCB 대기열이 비면 waiter_exists 가 false"); PR body Remarks (단위: "표시가 선다 <=> 막힌 reader·writer 가 남아 있다") |
| C2 | A READ request on a READ-latched page blocks only behind a blocked reader or writer | safety | JIRA Acceptance Criteria 1, Description; PR body Purpose, Remarks (모델 검사 성질) |
| C3 | A thread granted the latch never returns the timeout error, so no granted latch is left without a holder | safety | PR body Implementation (타임아웃 갈래, CBRD-27739 두 번째 경로), 스펙 변화 |
| C4 | Every release of a thread entry lock, and every wait on it, is made by its holder | safety | PR body Implementation (한 번 더 푼 mutex, `pthread_mutex_destroy` EBUSY, `clear_resources` assert) |

`NoStranded` (a blocked READ waiter on a READ-latched page waits behind a blocked writer, transit excepted) is a hunting
property, not a claim: it is checked by TLC only and found the pre-existing hole H0.

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `Fix(t, m)` grant | `pgbuf_latch_bcb_upon_fix`: `is_page_idle` or READ-on-READ without `waiter_exists` (or holder), CAS, `PGBUF_BCB_UNLOCK` | BCB mutex held from the caller's lock to the unlock |
| `Fix(t, m)` block | same CAS setting `waiter_exists`; `pgbuf_block_bcb` appends with `request_latch_mode`; `pgbuf_timed_sleep`: `thread_lock_entry` then `PGBUF_BCB_UNLOCK` | BCB mutex held throughout; no waker can hold this entry lock while the BCB mutex is held here |
| `LfFix(t)` / `LfUnfix(t)` | `pgbuf_lockfree_fix_ro` / `pgbuf_lockfree_unfix_ro`: one CAS | an atomic |
| `Sleep(t)` | `pthread_cond_timedwait` releases `th_entry_lock` | condition wait, first half |
| `Wake(t)` | wait returns with `RESUMED`; `thread_lock_entry`, `RESUMED`, `thread_unlock_entry`, return | the waker set `RESUMED` and counted the latch first; nothing changes them back |
| `TimeoutRet(t)` / `Interrupt(t)` | wait returns `ER_CSS_PTHREAD_COND_TIMEDOUT` (also after a racing grant) / `NO_ERROR` without `RESUMED`, lock retaken and released by the wait | |
| `Check(t)` | head: timeout branch `thread_lock_entry` (new), `RESUMED` check, `logtb_is_current_active` -> `try_again`, `PGBUF_NO_LATCH`, `thread_unlock_entry`; interrupt branch the same | entry lock held across the check and the write |
| `MbCheck(t)`, `MbSet(t)` | merge-base timeout branch: check and write without the entry lock, then an unlock of an unheld lock | mutant only |
| `EH(t)` | `pgbuf_timed_sleep_error_handling` (BCB mutex): case 1 / 2 / 3, the case-3 grant loop, (head) `end:` clears `waiter_exists` when `pgbuf_is_exist_blocked_reader_writer` is false; the caller's `PGBUF_BCB_UNLOCK` | BCB mutex held |
| `Unfix(t)` | `pgbuf_unfix` -> `pgbuf_unlatch_bcb_upon_unfix` (BCB mutex): CAS fcnt--, at zero `pgbuf_wakeup_reader_writer` | BCB mutex held |
| `FlushWait(t)` / `FlushDone(t)` | `pgbuf_block_bcb` with `PGBUF_LATCH_FLUSH` (no `waiter_exists`) / `pgbuf_wake_flush_waiters` | BCB mutex held |

Functions of the diff: `pgbuf_timed_sleep_error_handling` (`EH`), `pgbuf_timed_sleep` (`Check`). Callers: the error
handling is called only from `pgbuf_timed_sleep` (timeout and interrupt branches); `pgbuf_timed_sleep` only from
`pgbuf_block_bcb` (READ/WRITE waits).

## Fault model

| Fault | Modeled as |
|---|---|
| latch timeout | `TimeoutRet` for threads in `CanGiveUp`, enabled also after a racing grant |
| interrupt | `Interrupt` |
| rollback in progress (`logtb_is_current_active` false) | `Check` retry branch for `CanRetry` |
| conditional latch failure | not modeled: `pgbuf_latch_bcb_upon_fix` sets `waiter_exists` without queueing on a refused conditional request; the PR leaves it and asks about it (PR body 확인 부탁). Its stale bit is outside C1's scope |
| promotion (`as_promote`) | not modeled: the diff does not touch it; no promotion appears in the recorded runs |
| CAS-before-entry-lock order of the case-3 grant loop (CBRD-27739 first path) | not modeled: the grant is one step with the waiter's entry lock free; the PR leaves that order (PR body 관련) |
| flush waiters | `FlushWait`, `FlushDone` (they make H0 and the `early-return` / `head-only` mutants visible) |
| crash, DML, vacuum, checkpoint, HA, nested statement | not applicable: the diff touches one BCB's in-memory latch state |

## Properties

`WexExact` (C1), `NoFalseBlock` (C2), `NoLostGrant` (C3), `EntryLockOK` (C4); `NoStranded`, `NoStrandedStrict`
(hunting); `IndInv` (the four claims and the shape conjuncts `CountMatch`, `ModeMatch`, `HoldPc`, `QueuedPc`,
`ReqQueued`, `FlushOnly`, `NoLatchGaveUp`, `LockOwn`, `TicketBound`, `ResumedOut`, `WaitShape`, `SleepLocked`, `IntRes`,
`EhShape`, `GaveUpEh`, `IdleShape`, `MbsetShape`, `ReqShape`, `FlushShape`, `NonFlushReq`, `HolderModes`, `DistinctTk`,
`NreqShape`, `BlockedWex`, `WexWeak`, `NoGrantInSleep`, `IdleNoBlocked`, `FwaitShape`, `QueuedState`).

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base-eh` | merge-base: the error handling leaves `waiter_exists` | `NoFalseBlock` | C2 |
| `mutant-merge-base-eh-wex` | the same | `WexExact` | C1 |
| `mutant-merge-base-timeout` | merge-base: timeout branch without the entry lock | `NoLostGrant` | C3 |
| `mutant-merge-base-timeout-lock` | the same | `EntryLockOK` | C4 |
| `mutant-clear-always` | clear `waiter_exists` unconditionally | `WexExact` | C1 |
| `mutant-head-only` | look only at the queue head | `WexExact` | C1 |
| `mutant-early-return` | cases 1 and 2 return before the check | `WexExact` | C1 |
| `mutant-flush-stranded-merge-base` | merge-base error handling, strict stranded property | `NoStrandedStrict` | H0 is pre-existing |

## Witnesses

`witness-flush-stranded`: H0 on the head (expected violation of `NoStrandedStrict`).

## Dead expressions

`PageLatchWaiter.tla:182`, `PageLatchWaiter.tla:183`, `PageLatchWaiter.tla:184`, `PageLatchWaiter.tla:185`,
`PageLatchWaiter.tla:186`, `PageLatchWaiter.tla:187`, `PageLatchWaiter.tla:188`, `PageLatchWaiter.tla:189`,
`PageLatchWaiter.tla:190`, `PageLatchWaiter.tla:191`, `PageLatchWaiter.tla:192`, `PageLatchWaiter.tla:193`,
`PageLatchWaiter.tla:194`, `PageLatchWaiter.tla:195`: `MbCheck` and `MbSet`, the merge-base timeout branch; mutant only
(reached in `mutant-merge-base-timeout*`).

## Bounds

Main: threads h (holds READ at the start), b (WRITE, may give up and retry), c (READ, may give up), f (flush waiter);
2 requests per thread, 4 queue tickets. Scale: adds d (READ, never gives up, so a lost wakeup is a TLC deadlock) and b
requests READ or WRITE. Apalache: `CInit` (main constants), one step from any IndInv state.

## Trace validation

Instrumented build: `76a68499e` + `TLATRACE` (scratch worktree `pr8587-tla`, additions only, 99 lines, patch script
`.git_ignored_dir/scratch/pr8587/tla-instr/instr.py`); a BCB is logged from the first request that blocks on it.
optdebug, `libcubrid.so.11.5` sha256 `d61973b7c6e46089...`; CS mode, `page_latch_timeout_in_msecs=5000`, table of 40
rows on one heap page, session A `select id, sleep (1)` holding it.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-r1` | B's WRITE wait times out (case 3, `wex=0`), then C reads lock-free twice, A releases, a daemon takes WRITE (11 events) | accepted |
| `witness-trace-r2` | C's READ queues behind B; B times out and its case 3 grants C (`g=1`); C wakes (11) | accepted |
| `witness-trace-r3` | A releases while B waits: the unfix grants B WRITE (`g=1`), then idle grants (13) | accepted |
| `witness-trace-r4` | `cubrid killtran` interrupts B's wait: interrupt branch, case 3 (9) | accepted |
| `reject-no-grant` | r2 with B's error handling granting nobody | refused (depth 7) |
| `reject-wex-kept` | r1 with `waiter_exists` left set by the error handling (merge-base) | refused (depth 5) |
| `reject-unfix-no-grant` | r3 with A's release granting nobody | refused (depth 3) |

A CS worker thread serves several sessions (B and C ran on one thread in r1), so threads carry mode sets. Not reached by
a run: the `try_again` retry branch (needs a rolled-back transaction waiting on a page latch) and flush waiters.

## Counterexamples

- Model errors during modeling: a falseBlock ghost that also flagged the transient block during a giver's transit
  (the giver's case 3 grants it; the ghost now requires no thread in transit); a fixed mode per thread (trace r1).
- H0 (pre-existing, out of scope): queue `[b WRITE gave up, f flush, c READ]` or `[f flush, b WRITE gave up, c READ]`:
  the error handling's case-3 loop stops at the flush waiter (`can_grant` needs READ) and case 2 grants nobody, so c
  waits on a READ-latched page until the holder releases. Every step maps to the code above; the merge-base error
  handling has it too (`mutant-flush-stranded-merge-base`), and the PR body names it ("flush 대기자 뒤의 READ 대기자가
  래치를 넘겨받지 못하는 것은 develop 과 같고 이 PR 밖"). Not reproduced at runtime (a flush waiter needs a page being
  flushed at that moment).

## Findings

None introduced by the PR.

## Result

- 2026-11-19, `tools/tla/tla-check .claude/review/PR-8587/tla/latch-waiter` -> `RESULT: OK` (19 cfgs), run dir
  `.git_ignored_dir/scratch/tla/latch-waiter-20261119-144841-379237*`.
- main 238,659 generated / 76,128 distinct, depth 24; scale 3,658,738 / 972,185, depth 28 (no deadlock: no lost
  wakeup of the READ waiter d that never gives up); Apalache IndInv inductive (77 s); 8 mutants rejected; 1 witness
  (H0) reached.
- Trace: 4 runs (11 + 11 + 13 + 9 events) accepted, 3 corrupted runs refused, on 76a68499e + TLATRACE, optdebug CS.
- spec sha256: `PageLatchWaiter.tla` b36d1b27...86f7ad8, `PageLatchWaiterTrace.tla` 0d3c93a3...75c34ebf.
- TLAPS 요청 없음.
