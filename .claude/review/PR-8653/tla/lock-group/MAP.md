# LockGroup — the lock_group entrance of PR 8653 (CBRD-26793) at 802149e07

While a parallel section of a transaction is open, its threads pass `lock_group::enter ()` one at a time; the
owner keeps the entrance while it sleeps in `lock_suspend ()`, one guest may come in meanwhile, a conditional
request fails, a page-fixed release is handed to the owner. The model is the gated path only
(`lock_group::is_gated ()`); the ungated path is `TxEnd`'s execution token.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | While a section is open, one thread of the transaction writes its lock state at a time: the owner awake, or the guest while the owner sleeps. | PR body "트랜잭션의 락 상태를 쓰는 스레드를 하나로 만든다"; JIRA Proposed Design; `lock_group.cpp` header comment |
| C2 | A guest never takes or waits on the resource the sleeping owner waits for, the row it holds on a self-lock wait, or (as a class guest) the root the owner waits on. | PR body "owner 가 기다리는 자원은 들이지 않는다"; `lock_group::enter ()` guest test; `lock_join_existing_wait_train ()` assert |
| C3 | A page-fixed thread waits behind an owner asleep in another transaction's lock only for a catalog updater's lock (dir OID, MVCCID) or behind a guest; the deadlock detector never misses a cycle through the entrance. | PR body (commit 32), JIRA design "Guest"; `lock_group::enter ()` assert before `wait_for_owner ()`; hornetmj review 4674379614 |
| C4 | A release handed to the owner runs before the entrance is free, in the order handed, and none is lost. | PR body commit 16; `lock_group::leave ()`; `enter ()` comment "Owner NULL implies ... no release handed over" |
| C5 | Once the transaction is to abort (deadlock victim, interrupt, deferred abort), every lock call of its threads in the section ends. | PR body "구간 안의 획득은 입구에서와 잠들기 직전에 ... 오류로 돌아간다"; JIRA A/C "질의가 멈추지 않고 오류로 끝난다"; `wait_guest_locked ()` comment |

## Refinement map (model -> code, 802149e07)

| Model | Code | One step because |
|---|---|---|
| `Begin(t, rq)` | `lock_group_guard` constructor -> `lock_group::enter ()` / `enter_object ()` / `enter_release ()` (guest key, release copy) | thread-local work before any shared access |
| `Fast(t)` | `enter ()`: `(request == LK_GROUP_NEVER_REFUSED \|\| abort_reason () == NO_ERROR)` | one read of the abort state, no mutex |
| `CasOk` / `CasFail` | `try_own ()` CAS, `spin_to_own ()` (its 64 reads only repeat the CAS; giving up is `CasFail`) | one CAS |
| `Recheck(t)` | `enter ()`: `error = ... abort_reason ()`, `give_back ()` on an abort | the owner's own read; `give_back ()` one store |
| `Alloc(t)` | `enter ()`: `malloc` of the `LK_PENDING_RELEASE` copy when `release && pgbuf_has_perm_pages_fixed ()` | thread-local |
| `Loop(t)` / `LoopOutcome` | `enter ()` loop body under `m_mutex`: abort test, `try_own ()`, guest test, `m_owner_blocked` -> COND timeout / hand over / drop, `wait_for_owner ()` | `m_mutex` held; other writers of `m_owner` (CAS, `give_back ()`) without it are folded: a NULL owner found by `wait_for_owner ()` leads to the next pass, the same as this pass's `try_own ()` |
| `TWake(t)` | `timed_wait ()` return (10 ms bound) | condition wait wake + mutex retake |
| `OwnerSleepK(t, k, h)` | `lock_suspend_internal ()`: section abort test (thread entry locked), `owner_sleeps ()`, `thread_suspend_wakeup_and_unlock_entry ()`; on the abort `lock_suspend ()` still calls `wait_for_guest ()` | the thread entry lock covers test-and-sleep against the detector's resume |
| `OwnerResume(t)` | `lock_resume ()` by the granter, the timeout or the detector (environment) | resume under the thread entry lock |
| `OwnerWakes(t)` | `lock_group::wakes ()` (owner) | `m_mutex` |
| `OwnerWaitGuest(t)` | `wait_for_guest ()` / `wait_guest_locked ()` pass, `lock_interrupt_lockwait ()` on an abort | `m_mutex` (the interrupt drops it; a coarser step is safe: the guest leaves only under `m_mutex`) |
| `OwnerDone(t)` | the owner's lock work returns to the guard destructor | owner-only state |
| `OwnerExit(t)` | `lock_group::exit ()` owner at depth 0: `m_pending_release` load then `give_back ()` or `leave ()` | no hand-over is possible once the owner is awake and unblocked (`m_owner_blocked` cleared under `m_mutex`) |
| `Leave(t)` | `leave ()`: `m_pending_release.exchange (NULL)` and `m_owner.store (NULL)` under `m_mutex` | `m_mutex` |
| `RunRelease(t)` | `leave ()`: list reversal, each `lock_unlock_object*` re-entered as the owner | owner only (`m_depth = 1`) |
| `GuestSleep(t)` | `lock_suspend_internal ()` of the guest: section abort test with the thread entry locked, then the sleep | thread entry lock |
| `GuestResume(t)` | `lock_resume ()` of the guest (environment) | |
| `GuestWake(t)` | `lock_group::wakes ()` (guest) | |
| `GuestNoSleep(t)` | the guest's call returns without a wait | guest-only state |
| `GuestExit(t)` | `guest_leave ()` | `m_mutex` |
| `Abort` | `lock_force_timeout_expired_wait_transactions ()` / `lock_detect_local_deadlock ()` marking the victim and resuming the waiters it read; `lock_group::defer_abort ()`; `logtb_set_tran_index_interrupt ()` | environment |
| `hiddenWait`, `badOrder`, `guestRanOnOwnerRes`, `runCount`/`handSeq` | ghosts | |

Not modeled (reason): re-entry (`m_depth`/`m_guest_depth` increments: thread-local, logged as `Reenter`/`Reexit` and checked as stutters in the trace spec); the first victim's `step_out ()` / `step_back ()` (a request thread that is the first victim; `TxEnd` holds its token side, and no recorded run reached it); `solo_*` debug tracking; sections open/close (`section_begin ()`/`section_end ()`, in `TxEnd`); hold-list walking inside the lock calls (the entrance makes them single-writer, C1).

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK`, `RolesOK` | invariant | variable ranges; roles match `pc` | — |
| `SingleWriter` | invariant | at most one thread writes | C1 |
| `GuestOffOwnerResource` | invariant | ghost never set | C2 |
| `NoHiddenPageWait` | invariant | ghost never set | C3 |
| `PendingDrained`, `HandedRunInOrder`, `NoLostRelease` | invariant | | C4 |
| `AbortEndsCalls` | liveness, WF per thread, environment unfair | `[](abort => <>AllDone)` | C5 |
| `IndInv` | inductive, Apalache (`apalache-indinv`, `CInit` fixes 3 threads and the bounds) and TLC on every reachable state of the main cfg | the conjuncts above plus well-formedness (`WfReq`, `WfRoles`, `WfSleep`, `WfHand`) | C1-C4 |

## Fault model

| Fault | Modeled as |
|---|---|
| deadlock victim, interrupt, deferred abort | `Abort`, once, at any point; resumes the sleeping owner, the sleeping guest nondeterministically (detector reads waiters before marking) |
| lock timeout / grant | `OwnerResume`, `GuestResume`, unfair (another transaction may hold forever) |
| OOM | `Alloc` failure for the release types in `OOMRels` (class/transient in the main cfg; row in `witness-hole-oom-row`) |
| spurious wakeup | `TWake` always enabled (10 ms timed wait) |
| conditional request on a page | `COND` request with `page` |
| crash | not modeled: no durable state in the entrance |
| other faults of the checklist | not applicable: the entrance holds no page, snapshot or log record |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-pre-change` | no entrance (merge-base behavior) | `SingleWriter` | C1 |
| `mutant-guest-awake` | guest admitted while the owner is awake | `SingleWriter` | C1 |
| `mutant-no-wait-guest` | owner skips `wait_for_guest ()` | `SingleWriter` | C1 |
| `mutant-guest-same-key` | guest on the owner's wait key | `GuestOffOwnerResource` | C2 |
| `mutant-guest-held-row` | guest on the held row | `GuestOffOwnerResource` | C2 |
| `mutant-guest-root` | class guest while the owner waits on the root | `GuestOffOwnerResource` | C2 |
| `mutant-cond-waits` | COND request waits for a blocked owner | `NoHiddenPageWait` | C3 |
| `mutant-no-hand` | page-fixed release waits instead of handing over | `NoHiddenPageWait` | C3 |
| `mutant-lifo` | handed releases run newest first | `HandedRunInOrder` | C4 |
| `mutant-fast-giveback` | owner gives the entrance back with releases pending | `PendingDrained` | C4 |
| `mutant-live-no-abort-checks` | no abort test at the fast path, loop or pre-sleep | liveness `AbortEndsCalls` | C5 |
| `mutant-live-no-recheck-no-presleep` | the fast path's recheck and the pre-sleep test removed (the loop test stays) | liveness | C5 |
| `mutant-live-no-guest-interrupt` | owner does not end the guest's wait on an abort | liveness | C5 |

The loop's abort test alone survives removal: an acquirer that enters as owner afterwards fails at the pre-sleep test (`lock_suspend_internal ()`); `mutant-live-no-abort-checks` removes both (P74).

## Witnesses

| cfg | Reached |
|---|---|
| `witness-guest` | a guest admitted while the owner sleeps |
| `witness-hand-run` | a handed release run by the owner |
| `witness-cond-timeout` | a COND request refused for a blocked owner |
| `witness-abort-error` | an acquisition failed on the abort |
| `witness-hole-same-class` | (PR Remarks, design 7.3) a page-fixed class request up to IS for the class the owner waits on waits behind the sleeping owner: `NoHiddenPageWait` violated |
| `witness-hole-oom-row` | a page-fixed row release whose copy `malloc` failed, with the guest slot taken, waits behind the sleeping owner: `NoHiddenPageWait` violated |
| `witness-hole-root` | (`ReqRoot`: the owner may also wait on the root class) a page-fixed class request up to IS is refused as the guest while the owner waits on the root and waits behind it: `NoHiddenPageWait` violated. `LockGroup.root` checks the other invariants on the same requests |

The three hole witnesses are counterexamples whose every step maps to code (`lock_group::enter ()`: guest test fails on `m_owner_wait_key`, on the root clause, or on `m_guest != NULL`; `handed == NULL`; `lock_pending_release_may_drop ()` false for a row; then `wait_for_owner ()`); not reproduced at runtime (no run reached them); the first is stated in the PR's Remarks and asserted in debug, the third is asserted in debug but not in the Remarks (a review question), the second is the residue of greptile 4666897798 and hornetmj 4674379614 after commit 32.

## Counterexamples classified

| Run | Classification |
|---|---|
| main cfg, first run: page-fixed class acquire waits while the owner is awake but still `m_owner_blocked` (guest just left) | model error: the property was stricter than the code's own assert, which allows the wait once `m_owner_sleeping` is false (`lock_group::enter ()` assert); no cycle closes behind an awake owner. `PageWaitOK` now mirrors the assert |
| `root` cfg, first run: `NoHiddenPageWait` violated, a page-fixed class IS request waits behind an owner asleep on the root | hole: every step maps to `lock_group::enter ()` (the root clause of the guest test, then `wait_for_owner ()`); debug asserts it, release waits. Moved to `witness-hole-root`, a review question; not reproduced at runtime |

## Dead expressions

Not recorded: the final spec's main cfg never finished (see Result).

## Bounds

Main: 3 threads, 2 calls each, 1 sleep per call, 8 request shapes, SYMMETRY on threads. Scale: 4 threads, 1 call. Mutants, witnesses, liveness: 3 threads, 1 call. `root`: `ReqRoot` (the owner may wait on the root), 3 threads, 1 call, every invariant but `NoHiddenPageWait`. `order`: requests that hand several releases, for C4. `live-abort`: `AbortEndsCalls` alone, 3 threads, 1 call.

## Trace validation

Instrumented scratch worktree `pr8653-instr` (802149e07 + TLATRACE lines only, `git diff | grep -E '^-[^-]'` empty), optdebug install `~/optdebug/CUBRID-pr8653-instr` (libcubrid sha256 `694bf8df59243697…` after the second instrumentation pass; the LockGroup runs used `2161f91adca2bee3…`, the same lock_group events). Runs: test2's hash-join `FOR UPDATE` (parallelism 6) with session B holding `s.k=10`.

| Run | Events | Outcome | cfg |
|---|---|---|---|
| guest (`INDEX_CARDINALITY ()` in the data filter; cut at quiescent points around the owner's sleep) | 1,254 | accepted | `LockGroupTrace.witness-trace-guest` |
| victim (B requests `s.k=0`) | 1,299 | accepted | `witness-trace-victim` |
| timeout (`lock timeout 3`) | 780 | accepted | `witness-trace-timeout` |
| guest run without its first `GuestExit` | | refused | `reject-guest-no-exit` |
| victim run with a `Cas ok=1` moved before the previous owner's exit | | refused | `reject-cas-before-exit` |

Actions no run reached: `Leave` with handed releases and `RunRelease` (needs a page-fixed release while the owner sleeps; test2 `guest_row` holds it with gdb, banned here), `OwnerWaitGuest` with an interrupt (test2 `guest_victim`, gdb), `GuestSleep` (same).

## Result

- Incomplete (2026-11-24). The final spec (sha256 `7d0934271450…`) passed `apalache-indinv`; the cfgs passed one by one while the spec was iterated, the main cfg last on an earlier version (102,165,686 distinct states, depth 58, 3,525 s). The record run of the whole directory hit the main cfg's 3,600 s limit while another TLC run shared the host, and its rerun was stopped at the user's request. No `RESULT:` line.
