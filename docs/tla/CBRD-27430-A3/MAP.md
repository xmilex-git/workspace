# CBRD-27430 A3 — the folded server's in-process boundary refines the CS wire boundary

Code coordinates are re-grounded on `cas-fold-v2` `7d3b5d5b5a` (2026-12-06, map ticket #664, develop `7ccb5bc867` merge); a coordinate that carries its own revision stays at that revision.

Map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618), ticket
[A3 이식](https://github.com/xmilex-git/workspace/issues/624). A folded CAS session's client half runs on a
server thread and reaches the server half through `enter_server ()` / `exit_server ()`
(`network_interface_cl.c`) instead of a request. #620 judged A3 to need no model for shared state (none
is added); this model checks the other axis: that the boundary does around each call what the wire
boundary does around each request.

Code: fork branch `cas-fold-v2` at `4ef7922ea` (worktree `~/dev/cubrid-worktree/cas-fold-v2`), A3 commit
on `2d04848a3`. Line numbers below are at `4ef7922ea`.

Scope: **one in-process session** (the A stages have one: the compile tracer). Under SERVER_MODE
`CUB_THREAD_LOCAL` is empty (`db_multi_threads_connections.h:54-61`), so `tm_Tran_invalidate_snapshot`
and `tm_Tran_rep_read_lock`, which this boundary reads and writes per call, are process globals; with
two folded sessions one session's statement start would be consumed by the other's enter. A4 makes
them session-owned (handed over in A4's body); the model is per session and holds then.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | Under READ COMMITTED every statement reads through a snapshot built after it started, and all reads of one statement read through one snapshot; under REPEATABLE READ all reads of a transaction share one snapshot. A statement run by a method inside a query starts a new one (existing behavior, kept). | manual `sql/transaction.rst` (READ COMMITTED: a new snapshot per statement); wire: `db_vdb.c:6854 db_invalidate_mvcc_snapshot_before_statement` sets `tm_Tran_invalidate_snapshot`, `client_support.cpp:276-284` sends it in the next request header and clears it, `network_sr.c:1009-1011 net_server_request` drops the snapshot; `db_method_static.cpp:761` (nested statement); `log_tran_table.c:4173` (RR keeps it) |
| C2 | A call that leaves its transaction to be aborted (deadlock victim, or a later error over the victim's) rolls it back on the server before the client half sees the error, which is then `ER_LK_UNILATERALLY_ABORTED`, and clears the abort reason; a victim never enters `lock_suspend` again. The request of a stored procedure's callback is the exception develop CBRD-26793 made (`e638a2f224`, merged by map ticket #653): it leaves the rollback to the call that raised the callback, so the transaction is not rolled back under the open call, and that call's exit rolls it back. | wire: `network_interface_sr.cpp:360 need_to_abort_tran`, `415 return_error_to_client`; `lock_manager.c:2900` assert "I must not be a deadlock-victim thread"; old fold commit `788c32ff44` |
| C3 | KILL TRANSACTION / KILL QUERY returns no error to the killer when it succeeded, and `ER_KILL_TR_NOT_ALLOWED` when a target was refused. (Until 2026-12-11 the claim also named the victims' `ER_CSS_CONN_SHUTDOWN` and unknown-target errors as kept off the killer's session: the kill no longer sets them on the killer, see Findings M1.) | wire: `network_interface_sr.cpp:8931 sthread_kill_or_interrupt_tran` (other errors ignored, the refusal returned); `log_tran_table.c:6308 logtb_slam_transaction` sets the error on the calling thread; old fold commits `6ba92b9f1f`, `dcb86d9876` |
| C4 | A REPEATABLE READ prefetch that returned `NO_ERROR` leaves the RR transaction lock held on the server, and the client's `tm_Tran_rep_read_lock` never claims a lock the server does not hold when the client reads it. | wire: `compile.c:466-489 pt_class_pre_fetch`, `network_interface_sr.cpp:8653` (`slocator_find_lockhint_class_oids` takes it), `transaction_sr.c:816 xtran_lock_rep_read`; client mirror `network_interface_cl.c` CS branches, `transaction_cl.c:458 tran_commit`, `607 tran_abort_only_client`; old fold commit `8eaa1feb6f` |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `StmtStart` | `db_vdb.c:6844 db_invalidate_mvcc_snapshot_before_statement` (RC: `tm_Tran_invalidate_snapshot = 1`), called at execution start by `db_execute_statement` & co. (`db_vdb.c:5751, 5559, 5687, 5714, 5728`); the compile's calls of a statement come before it | the flag is written only by the one in-process session's thread (scope above) |
| `Enter(k)` | `network_interface_cl.c:191 enter_server`: `db_on_server++`, `er_stack_push_if_exists`, then (fold) `logtb_invalidate_snapshot_data` when the flag is set and the flag cleared. `k`: `read` every call not below; `rr` `tran_lock_rep_read` (11055); `hint` `locator_find_lockhint_class_oids` (1501) under RR with a lock to take or a mirror to clear; `kill` `thread_kill_or_interrupt_tran` (8998); `commit` `tran_server_commit` (2995) | thread-local state plus the session's own tdes snapshot (`log_tran_table.c:4179-4182`); the tdes snapshot is only touched by the session's thread or its PX workers under `m_px_lock_mutex`, none of which run between calls |
| `NestedStmt` | a method or SP in an executing query runs SQL through the in-process client half (`db_method_static.cpp:761` sets the flag, `db_execute_statement` starts the statement, its first call enters at depth 2) | the nested statement start and its first enter are on the same thread with no shared access in between |
| `Read` | `log_tran_table.c:4515 logtb_get_mvcc_snapshot`: builds `tdes->mvccinfo.snapshot` when invalid (4397-4400), then the scan reads through it | the test and build of the thread's own tdes snapshot (no PX worker in the modeled calls) |
| `LockWait`, `Grant`, `Victim` | `lock_manager.c lock_suspend`: suspend at 2424-2430, resume `LOCK_RESUMED` / `LOCK_RESUMED_ABORTED_FIRST` (`lock_set_error_for_aborted`, `lock_set_tran_abort_reason (TRAN_ABORT_DUE_DEADLOCK)`) | the deadlock detector sets the waiter's state under the thread entry mutex; the waiter reads it after wakeup |
| `OtherErr` | any `er_set` of a call after its last logged step (including after a victim's error: `need_to_abort_tran`'s defence case) | a thread-local error |
| `RRLock` | `tran_lock_rep_read` fold branch (11055: `xtran_lock_rep_read`) and the RR part of `locator_find_lockhint_class_oids`' fold branch (1599-1610), skipped for a victim (`er_errid () == ER_LK_UNILATERALLY_ABORTED` or `tran_abort_reason != TRAN_NORMAL`); `lock_rep_read_tran` (`lock_manager.c:12590`, S on `oid_Rr`) | one lock request; its wait is the `waiting` branch |
| `KillStep(o)` | one `xlogtb_kill_or_interrupt_tran` of the fold loop (8998): only a refusal sets an error (`ER_KILL_TR_NOT_ALLOWED`), and the loop ends with it; the `er_clear ()` after any other target has nothing to clear (Findings M1) | one call on the killer's thread; the victim's side is not modeled (fault table) |
| `CommitStep` | `xtran_server_commit` in `tran_server_commit`'s fold branch (after `xsession_set_row_count`) | one server call; releases the RR lock and the snapshot |
| `Exit` | `network_interface_cl.c:244 exit_server`: when `er_errid () != NO_ERROR`, `network_interface_sr.cpp:409 abort_tran_on_error` (`need_to_abort_tran`, which also sees `tdes->abort_deferred`; `tran_server_unilaterally_abort_tran`, which defers when `session_is_pl_callback` — in a fold session the request runs on the thread of the call itself, `pl_session.cpp session::is_callback_thread`; abort reason cleared), then `er_restore_last_error`, `db_on_server--`; the client half's reaction on return: `tran_abort_only_client` on `ER_LK_UNILATERALLY_ABORTED` (mirror cleared), `tran_commit` (mirror cleared), the mirror set to the lock passed (`tran_lock_rep_read` on success, the lockhint call always) | the abort and the error-stack pop run on the session's thread with no other session touching its tdes abort state except the deadlock detector, which only marks waiters |
| `Done` | the session ends | — |
| `snap`, `snapCnt`, `snapTime` | `tdes->mvccinfo.snapshot` (valid, built at `clk`) | |
| `tmInv` | `tm_Tran_invalidate_snapshot` (`transaction_cl.c:92`; a process global under SERVER_MODE, see scope) | |
| `reason` | `tdes->tran_abort_reason` | |
| `plNested`, `deferred` | whether the nested statement is the SQL of a stored procedure's callback (a C method's is not) / `tdes->abort_deferred` (`transaction_sr.c tran_defer_abort_to_pl_caller`) | |
| `rrHeld` / `rrMirror` | the S lock on `oid_Rr` held by the transaction / `tm_Tran_rep_read_lock != NULL_LOCK` (`transaction_cl.c:93`; a process global under SERVER_MODE) | |
| `er`, `saved` | the error manager's thread context: current level and the pushed stack (`error_manager.c:2304 er_stack_push_if_exists`, `2357 er_restore_last_error`) | |
| `epochSnap`, `tranSnap`, `lastKind`, `lastErr`, `rrOk`, `stale`, `unstable`, `victimWait`, `victimLeak`, `underCall` | ghosts | — |
| trace events | `TLATRACE` lines from the instrumented scratch build (below), only on the folded session's thread | each emitted inside the step it records, on one thread; the RR lock's wait outcome is emitted right after `xtran_lock_rep_read` returns (no other logged step in between) |

Callers of the protocol entry points: every `enter_server ()` caller is a fold branch in
`network_interface_cl.c` (one per x call) — each is `Enter(read)` unless listed under `Enter(k)`.
`enter_server_no_thread_entry` (boot before a thread entry) is not a session call. `exit_server` has the
same callers.

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | variable types | — |
| `FreshSnapshot` | invariant | no READ COMMITTED read through a snapshot built before its statement started | C1 |
| `StableSnapshot` | invariant | the reads of one RC statement, and of one RR transaction, use one snapshot | C1 |
| `VictimRolledBack` | invariant | a call returning `ER_LK_UNILATERALLY_ABORTED`, or leaving a victim mark, rolled the transaction back and cleared the mark | C2 |
| `NoVictimWait` | invariant | no `LockWait` / RR lock wait with `reason = victim` | C2 |
| `NoAbortUnderCall` | invariant | no rollback at the exit of a stored procedure callback's request: the call above it is still open | C2 |
| `KillErrorsStay` | invariant | a finished KILL returns no error when it succeeded and `notallowed` when refused | C3 |
| `RRLockHeld` | invariant | an RR prefetch that returned `NO_ERROR`, and the mirror at the client, imply the server holds the RR lock | C4 |
| `IndInv` | invariant | inductive strengthening (Apalache) | all |

## Fault model

| Fault | Modeled | Where / why not |
|---|---|---|
| error return of a call | yes | `OtherErr` (read and lockhint calls), `KillStep` outcomes |
| interrupt | no | an interrupt is an error return of the call (`OtherErr`); the boundary has no interrupt-specific branch |
| lock timeout | no | a timeout returns an error without an abort mark (`OtherErr` after `Grant`). The lockhint call sets the mirror whatever the result, as the CS branch does; a timed-out RR lock with a lookup that succeeded would leave the mirror set without the lock — the same on the wire (question Q1 below), not added by the fold |
| deadlock victim | yes | `Victim` on any wait, including the RR lock's |
| OOM | no | an error return (`OtherErr`); `sqmgr_unpack_db_values` OOM is on the CS handler side |
| crash / `kill -9` | no | the boundary keeps no durable state |
| spurious wakeup | no | `lock_suspend` loops until a resumed state |
| concurrent DML / vacuum | no | only the session's own snapshot validity matters here; the snapshot contents are out of scope |
| KILL of the session itself, or of a victim mid-call | no | the victim's side is another session; C3 is about the killer |
| HA standby (`ER_DB_NO_MODIFICATIONS`) | no | `need_to_abort_tran` aborts on it like the wire, but `conn->reset_on_commit` is HA (B3) |
| PX workers building the snapshot | no | under `m_px_lock_mutex` with the session's thread waiting; `docs/tla/CBRD-27967` models it |

## Mutants

| Mutant | cfg | Re-enables | Expected | Claim |
|---|---|---|---|---|
| `snap_every_enter` | `mutant-snap-every-enter` | the old fold `f9a2d3e67c`: invalidate the snapshot at every enter | `StableSnapshot` | C1 |
| `snap_never` | `mutant-snap-never` | the fold before `f9a2d3e67c`: never invalidate | `FreshSnapshot` | C1 |
| `no_abort_at_exit` | `mutant-no-abort-at-exit` (RC) | the fold before `788c32ff44`: no rollback at exit | `VictimRolledBack` | C2 |
| `no_defer` | `mutant-no-defer` | the fold boundary before map ticket #653's `is_callback_thread` change: a callback's request on the call's own thread is not seen as a callback and rolls back at its own exit | `NoAbortUnderCall` | C2 |
| `kill_refusal_cleared` | `mutant-kill-refusal-cleared` | a kill loop that clears the refusal's error as it clears the others: KILL of a refused target returns no error | `KillErrorsStay` | C3 |
| `rr_noop` | `mutant-rr-noop` | the SA branches: `tran_lock_rep_read` returns `NO_ERROR` without the lock, the lockhint fold takes none | `RRLockHeld` | C4 |

`NoVictimWait` has no mutant (user 2026-12-11): two places keep it together, and a mutant of one is hidden by the
other. The boundary's rollback (`exit_server` → `abort_tran_on_error`; `mutant-no-abort-at-exit` proves it through
`VictimRolledBack`) and the lock manager's refusal (`lock_manager.c:2881-2888` `lock_suspend_internal` returns
`LOCK_RESUMED_ABORTED` for a transaction whose group has `ER_LK_UNILATERALLY_ABORTED`, CBRD-26793). The mutant
`hint_victim_locks` and the cfg `mutant-no-abort-victim-waits` (`no_abort_at_exit` under RR) were removed: on a build
with either defect the victim's next lock request returns `LK_NOTGRANTED_DUE_ABORTED` with no wait (measured with
`no_abort_at_exit.patch`), so their paths cannot be followed. `NoVictimWait` stays an invariant of the correct
model; the lockhint fold's guard (`noLock` for a victim, Findings) stays in the model without a mutant branch.

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-victim-rolled-back` | a victim's call returned `ER_LK_UNILATERALLY_ABORTED` after the rollback |
| `witness-rr-victim` | a victim of the RR lock wait rolled back |
| `witness-deferred-abort` | a callback's request left the abort to its stored procedure call |
| `witness-hint-victim` | a lockhint victim took no RR lock and rolled back |
| `witness-hint-error-locked` | a lockhint lookup failed with another error and the RR lock was still taken (the wire order) |
| `witness-kill-refused` | KILL returned `ER_KILL_TR_NOT_ALLOWED` |
| `witness-nested-rebuilt` | a nested statement rebuilt the snapshot inside the outer statement's call |
| `witness-two-snapshots` | two RC statements read through two snapshots |

## Counterexamples (correct variant) and their classification

1. `RRLockHeld` in `FoldBoundary.rr` (first run): commit released the RR lock while the client mirror still
   said held. **Model error**: the property read the mirror inside the commit call, where no reader exists
   (`pt_class_pre_fetch` reads it only at depth 0); the client clears it in `tran_commit` after the call.
   Property scoped to depth 0.
2. `IndInv` in `FoldBoundary` (first run): a nested statement's victim abort, then the outer call set another
   error. **Real path, same on the wire** (the outer request reports its own error after the nested request
   rolled back); IndInv was too narrow. The client half of the nested statement (same thread) clears the
   mirror on its `ER_LK_UNILATERALLY_ABORTED`, which the model now does at any depth.
3. Apalache inductive-check counterexamples while IndInv was built (unreachable starting states: `rr` call
   under RC, kill errors at a read level, a commit window with a valid snapshot, `er = unilat` without a
   mark): IndInv strengthened each time, never the spec. One was a spec error: overlapping `CASE` guards in
   `Exit` (TLC takes the first, TLA+ any) — rewritten as an IF chain.

## Findings

- **H1 (fixed in A3)**: the first A3 port of `locator_find_lockhint_class_oids` took the RR lock inside the
  bracket for a call that had made the transaction a deadlock victim; the wire path rolls the victim back
  first (`return_error_to_client` before `xtran_lock_rep_read`, `network_interface_sr.cpp:8645-8659`). With an
  X holder on `oid_Rr` (ALTER ... ADD NOT NULL under RR) the victim waits and trips `lock_manager.c:2900`.
  The model with that code failed `NoVictimWait` (the mutant `hint_victim_locks`, removed 2026-12-11: the lock
  manager hides it); the fix (skip the lock for a victim) passes. Not reproduced at runtime (needs a deadlock inside the lockhint lookup plus a concurrent ADD
  NOT NULL); the change is the fix.
- **Q1 (develop, wire too, not A3)**: the lockhint request sets `tm_Tran_rep_read_lock` whatever the result;
  if the RR lock timed out while the lookup succeeded, the mirror says held and the next statement passes
  `NULL_LOCK`. Fault-table row "lock timeout"; not modeled, not reproduced.

- **M1 (model followed the old kill path, fixed 2026-12-11, map ticket #703)**: the model had a successful kill and
  a kill of a target that is gone leave `ER_CSS_CONN_SHUTDOWN` / an unknown-target error on the killer's thread,
  which the fold loop's `er_clear ()` removed (mutant `kill_no_clear`). That was `logtb_slam_transaction`'s behavior;
  `xlogtb_kill_or_interrupt_tran` (`log_tran_table.c:6453-6523` at `35c632bb63`) no longer calls it:
  `css_shutdown_conn_by_tran_index` only returns a value and `logtb_check_kill_tran_auth` returns
  `ER_CSS_KILL_UNKNOWN_TRANSACTION` without `er_set`, so only a refusal sets an error on the killer. Measured on a
  unit build with the `er_clear ()` removed: after a kill of a transaction that is not there the killer's `er_errid ()`
  is 0, and the path test of `mutant-kill-no-clear` could not be made to fail. The model now has only the refusal's
  error (`Errs` lost `shutdown` and `unknown`), the mutant became `kill_refusal_cleared`, and the fold loop's
  `er_clear ()` is defence code with nothing to clear today. No engine change (orchestrator 2026-12-11).

## Dead expressions

| Line | Expression | Why TLC never evaluates it in the pass cfgs |
|---|---|---|
| FoldBoundary.tla:148 | `snap' = Invalidated /\ tmInv' = FALSE` in `EnterAt` | mutant-only branch (`snap_every_enter`); `mutant-snap-every-enter` fires it |
| FoldBoundary.tla:150 | `UNCHANGED <<snap, tmInv>>` in `EnterAt` | mutant-only branch (`snap_never`); `mutant-snap-never` fires it |
| FoldBoundary.tla:197 | `snap' = Invalidated /\ tmInv' = FALSE` in `NestedStmt` | mutant-only branch (`snap_every_enter`) |
| FoldBoundary.tla:199 | `snap' = snap /\ tmInv' = flag` in `NestedStmt` | mutant-only branch (`snap_never`) |
| FoldBoundary.tla:273 | line 273 of `RRLock`'s body | RC cfgs only (`FoldBoundary`, `FoldBoundary.scale-3`): READ COMMITTED never takes the RR lock (`compile.c:466-476`); the RR cfgs evaluate it |
| FoldBoundary.tla:274 | line 274 of `RRLock`'s body | RC cfgs only (`FoldBoundary`, `FoldBoundary.scale-3`): READ COMMITTED never takes the RR lock (`compile.c:466-476`); the RR cfgs evaluate it |
| FoldBoundary.tla:275 | line 275 of `RRLock`'s body | RC cfgs only (`FoldBoundary`, `FoldBoundary.scale-3`): READ COMMITTED never takes the RR lock (`compile.c:466-476`); the RR cfgs evaluate it |
| FoldBoundary.tla:276 | line 276 of `RRLock`'s body | RC cfgs only (`FoldBoundary`, `FoldBoundary.scale-3`): READ COMMITTED never takes the RR lock (`compile.c:466-476`); the RR cfgs evaluate it |
| FoldBoundary.tla:277 | line 277 of `RRLock`'s body | RC cfgs only (`FoldBoundary`, `FoldBoundary.scale-3`): READ COMMITTED never takes the RR lock (`compile.c:466-476`); the RR cfgs evaluate it |
| FoldBoundary.tla:278 | line 278 of `RRLock`'s body | RC cfgs only (`FoldBoundary`, `FoldBoundary.scale-3`): READ COMMITTED never takes the RR lock (`compile.c:466-476`); the RR cfgs evaluate it |
| FoldBoundary.tla:279 | line 279 of `RRLock`'s body | RC cfgs only (`FoldBoundary`, `FoldBoundary.scale-3`): READ COMMITTED never takes the RR lock (`compile.c:466-476`); the RR cfgs evaluate it |
| FoldBoundary.tla:280 | line 280 of `RRLock`'s body | RC cfgs only (`FoldBoundary`, `FoldBoundary.scale-3`): READ COMMITTED never takes the RR lock (`compile.c:466-476`); the RR cfgs evaluate it |
| FoldBoundary.tla:283 | line 283 of `RRLock`'s body | RC cfgs only (`FoldBoundary`, `FoldBoundary.scale-3`): READ COMMITTED never takes the RR lock (`compile.c:466-476`); the RR cfgs evaluate it |

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_fold_boundary_paths.cpp` of the engine fork drives the code along the paths of this
directory (cubrid-unit-test `TLA-PATHS.md`, map ticket [#703](https://github.com/xmilex-git/workspace/issues/703));
the path files are `unit_tests/tla_paths/CBRD-27430-A3/*.path`. The server is booted in-process on a database of the
test's own; the session is a thread with a thread entry, a transaction, a connection entry with no socket and a
session of the server, inside the bracket of a client context (`db_on_server = 0`, as `driver_session_run` leaves
it); a second thread holds the locks it waits for. Every step of the model runs in the server process. `ni` is
`src/communication/network_interface_cl.c`, coordinates at engine `41c66fdd63`.

| Step | In the path test |
|---|---|
| `StmtStart` | engine: `db_invalidate_mvcc_snapshot_before_statement ()` |
| `Enter(read)`, `Exit` of a read call | engine: `enter_server ()` / `exit_server ()` through `bridge_enter_server` / `bridge_exit_server` |
| `Enter(rr)`, `Enter(hint)`, `Enter(kill)`, `Enter(commit)` | engine: `tran_lock_rep_read (S_LOCK)`, `locator_find_lockhint_class_oids ()` (no class, the RR lock unless the mirror says it is held), `thread_kill_or_interrupt_tran ()`, `tran_server_commit ()`, parked at `call.entered` after their `enter_server ()` |
| `RRLock`, `CommitStep` | engine: the call goes on to `call.stepped` after its server step, or into the lock wait (`suspend.wait`) |
| `KillStep(o)` | engine: one target of the kill loop, parked at `call.killed`; a refused target (the system transaction) ends the loop at `call.stepped`; any other target is a transaction index nobody has |
| `Exit` of those calls | engine: the call returns from `call.stepped` (its `exit_server ()`, then the mirror it sets) |
| `NestedStmt` | engine: the statement start and `enter_server ()` at depth 2; for a stored procedure's callback (`plNested`) after `cubpl::get_session ()->create_and_push_stack ()` on the thread, which makes its request a callback's (`pl_session.cpp` `is_callback_thread`) |
| `Read` | engine: `logtb_get_mvcc_snapshot ()` |
| `LockWait` | engine: `lock_object ()` for a lock the holder thread keeps, parked at `suspend.wait` (`thread_entry.cpp` `thread_suspend_wakeup_and_unlock_entry`); inside a lockhint call the request is made by the thread at `call.entered` (the lookup's lock wait: the call has no class to look up) |
| `Victim` | engine: `lock_wakeup_deadlock_victim_aborted ()` through `bridge_lock_wakeup_deadlock_victim_aborted` (`lock_manager.c`), called by the test's own thread as the deadlock detector; the waiter then passes `suspend.woken` and the short sleeps of a victim that waits for its transaction's other threads |
| `OtherErr` | engine: `er_set ()` on the thread, inside the call |
| `Done` | mark: no code |
| `Grant` | no path of the directory takes it; the driver has no step for it |

Compared after every step: `depth` (`db_on_server`), `er` (the thread's error as none / unilat / notallowed / other),
`tmInv`, `snap` (whether the transaction's snapshot is valid) and `snapCnt` (the snapshots the test saw built),
`reason`, `tran` (rolled back: the transaction index has a new transaction id), `rrHeld` (the lock on
`oid_get_rep_read_tran_oid ()`), `rrMirror`, `deferred` (`logtb_is_abort_deferred`), `waiting`. The thread-local
values are read by the session's thread itself, at the site it is parked at.

What the code does differently from one model step, without changing a claim:
- After a failed RR lock a lockhint call sets `ER_GENERIC_ERROR` over the victim's error before its exit (`ni`
  `locator_find_lockhint_class_oids`, the block after `call.lock_failed`): the model's `OtherErr`, which the code
  always takes there. The test compares `er` at `call.lock_failed`, before it; `need_to_abort_tran`'s defence code
  restores `ER_LK_UNILATERALLY_ABORTED` at the exit, as the model's `Exit` does.
- `rrMirror` is not compared once a call returned `ER_LK_UNILATERALLY_ABORTED`: `tran_abort_only_client ()` clears
  the mirror only in a restarted client (`BOOT_IS_CLIENT_RESTARTED`), which the test's thread is not.

| cfg | ctest item | Note |
|---|---|---|
| 8 `witness-*` | `tla_FoldBoundary.witness-<name>` and `_mc` | followed to the end |
| `mutant-snap-every-enter`, `-snap-never`, `-no-abort-at-exit`, `-rr-noop`, `-no-defer`, `-kill-refusal-cleared` | `tla_FoldBoundary.mutant-<name>` and `_mc` | left by the code; patches `mutants/{snap_every_enter,snap_never,no_abort_at_exit,rr_noop,no_defer,kill_refusal_cleared}.patch`; `tools/tla/mutant-paths` `RESULT: OK`, 6 of 6 followed to the end on their own build (2026-12-11, engine `c58aa83687`) |
| `mutant-no-abort-victim-waits`, `mutant-hint-victim-locks` | removed from the model (user 2026-12-11) | see "`NoVictimWait` has no mutant" under Mutants |
| `witness-trace-rc-kill-bind`, `-rr-select`, `-rc-deadlock` | `tla_FoldBoundaryTrace.witness-trace-<run>` and `_mc` | generated without `-difftrace` from a scratch copy |
| `reject-inv-dropped` | none | `tools/tla/tla2path --reject` writes a path only for a run with one event dropped; this run has a value changed |
| `FoldBoundary`, `.rr` (base), `scale-3`, `scale-3-rr`, `apalache-indinv` | none | not paths: the exhaustive check and the inductive proof |

## Bounds

Main: `MaxStmts = 2`, `MaxCalls = 2`, `KillTargets = 2`, `Nested = TRUE`, `Iso` RC and RR; scale: 3 and 3.
IndInv: Apalache over every value of `MaxStmts`, `MaxCalls` and both `Iso`, `Nested` values.

## Trace validation

Instrumented scratch worktree `~/dev/cubrid-worktree/cas-fold-v2-tla` (detached at `4ef7922ea`, patch
`.git_ignored_dir/scratch/fold-v2/a3/instrument.py`), install `~/optdebug/CUBRID-cas-fold-v2-tla`.
Events go to `CUBRID_TLATRACE_OUT` from the tracer's thread only.

Events (`TLATRACE seq=<n> a=<action> p=S|E ...`): `StmtStart` (`db_invalidate_mvcc_snapshot_before_statement`),
`Enter k= inv= d=` (`enter_server`), `Read built=` (`logtb_get_mvcc_snapshot`), `LockWait` / `Grant` / `Victim`
(`lock_suspend`; for the RR lock emitted after `xtran_lock_rep_read` returns as `RRLock wait=` then `Grant` /
`Victim`), `KillStep o=`, `CommitStep`, `Exit e= abort=` (`exit_server` after `abort_tran_on_error`). Not
logged: `OtherErr` (hidden in the trace spec).

| Run | Scenario | Events | Result |
|---|---|---|---|
| `traces/rc-kill-bind.log` | RC; tracer PRE `KILL QUERY 9999`, case `SELECT ? + ?` bound 30,12, commit | 33 | accepted (`witness-trace-rc-kill-bind`) |
| `traces/rr-select.log` | RR (`db_set_isolation`); `SELECT COUNT(*) FROM a1p`: two lockhint calls (lock taken, then the mirror cleared by `NULL_LOCK`) | 46 | accepted (`witness-trace-rr-select`) |
| `traces/rc-deadlock.log` | RC; tracer PRE `UPDATE a3d … id = 1; SELECT SLEEP (3); UPDATE a3d … id = 2` against a CS csql session updating id 2 then id 1: the tracer is the victim (`LockWait`, `Victim`, `Exit e=unilat abort=1`) | 69 | accepted (`witness-trace-rc-deadlock`); the server then aborted in the client half's `tran_abort_only_client` (below) |
| `traces/rc-kill-bind-inv-dropped.log` | `rc-kill-bind` with the first `Enter` of the second statement claiming `inv=0` | 33 | refused at event 24 (`reject-inv-dropped`) |

Actions no run reaches: `NestedStmt` (no in-process nested statement before A7), `Grant` (the tracer
never waited and won), `RRLock` with a wait (needs an X holder on `oid_Rr`), `KillStep` `ok`/`notallowed`
(the tracer is DBA and has no other session to kill), `OtherErr` (hidden). Runs and the instrumentation
patch: `.git_ignored_dir/scratch/fold-v2/a3/trace/`, `instrument.py`.

Outside the model, the deadlock run and a plain `ROLLBACK` probe (PRE `UPDATE a3d …; ROLLBACK`, core pid
1717810) abort the server in the client half's rollback: `ws_abort_mops` → `ws_decache` →
`classobj_free_class_constraints` → `db_ws_free` → `mspace_free` (a workspace allocation freed into another
heap). The old implementation fixed this path in A4 (`c90ec1b5a`) and A5 (`cdea44b39`); handed over to A4.

## Result

- 2026-12-11 (map ticket #703, the mutant `hint_victim_locks` and the cfg `mutant-no-abort-victim-waits` removed:
  `NoVictimWait` has no mutant), `tools/tla/tla-check --workers 4 docs/tla/CBRD-27430-A3`: `RESULT: OK` (23 cfgs), run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-A3-20261211-104236-2890040`.
- 2026-12-11 (map ticket #703, Findings M1: the kill outcomes follow the code, mutant `kill_no_clear` replaced by
  `kill_refusal_cleared`), `tools/tla/tla-check --workers 8 docs/tla/CBRD-27430-A3`: `RESULT: OK` (25 cfgs), run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-A3-20261211-034722-3850790`. `FoldBoundary` 843,641 states / 422,010
  distinct, depth 39; `.rr` 2,384,122 / 1,212,695; `.scale-3` 7,617,431 / 3,679,764; `.scale-3-rr` 35,038,542 /
  17,279,974 (the same counts as before: a successful kill left `er = none` in the correct variant already). `IndInv`
  inductive (Apalache). The three recorded traces are still accepted. spec sha256
  `343e732cf0274abc0863919b97cdb78d7845b83b5cef08738a228a80d0bdc991  FoldBoundary.tla`.
- 2026-11-30 (map ticket #653, the develop merge that brought CBRD-26793), `tools/tla/tla-check --workers 8
  docs/tla/CBRD-27430-A3`: `RESULT: OK` (25 cfgs), run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-A3-20261130-173809-2246418`. The model gained the deferred abort of a
  stored procedure callback's request (`plNested`, `deferred`, `NoAbortUnderCall`, mutant `no_defer`, witness
  `deferred-abort`); `IndInv` with `R_defer` is inductive (Apalache). `FoldBoundary` 843,641 states / 422,010
  distinct, depth 39; `.rr` 2,384,122 / 1,212,695; `.scale-3` 7,617,431 / 3,679,764; `.scale-3-rr` 35,038,542 /
  17,279,974. The three recorded traces are still accepted; none reaches a nested statement, so the deferral has
  no trace run. Runtime evidence instead: breakpoint hits on the merged optdebug build during the victim scenario
  of `fold-v2/m653/smoke/smoke_m653.sh` (a `CALL` whose `UPDATE` is the deadlock victim) — `tran_defer_abort_to_pl_caller`
  once from the nested request's `exit_server`, then `xtran_server_abort` once from the outer request's.
- 2026-11-07, `tools/tla/tla-check docs/tla/CBRD-27430-A3`: `RESULT: OK` (23 cfgs), run dir
  `.git_ignored_dir/scratch/tla/CBRD-27430-A3-20261107-181424-1737918`.
- spec sha256: `93cecd14ff214afdf409436e69cf1bb51b9cade9d486ea28621c26b604f53512  FoldBoundary.tla`,
  `0f0fccefec465bf5c0f89fac4e2ab3a8449266754ce4bfe05e975f90d148ada9  FoldBoundaryTrace.tla` (cfgs and this
  file in the run's `summary.txt`; this section was written after the run).
- Correct variant: `FoldBoundary` 500,354 states / 247,240 distinct, depth 39; `.rr` 1,537,861 / 779,170,
  depth 40; `.scale-3` 4,527,323 / 2,153,492, depth 71; `.scale-3-rr` 22,422,196 / 11,025,392, depth 73.
- Mutants: 7 cfgs, each violates its property. Witnesses: 7 reached. IndInv: Apalache inductive check pass.
- Trace: 3 runs accepted, 1 corrupted run refused. Engine `4ef7922ea` + instrumentation, install
  `~/optdebug/CUBRID-cas-fold-v2-tla`.
- TLAPS: 요청 없음.
