# ClassLockFp — the fastpath of weak class locks (workspace #684, CBRD-27430)

Model of code: `src/transaction/lock_manager.c` of fork `xmilex-git/cubrid` branch `cas-fold-v2-fp684`
(base `cas-fold-v2` 2702fd0e00). One class, one hash partition of the close counter, transactions `Trans`,
one thread of a transaction in the lock manager at a time (see Bounds).

The PoC `poc/u1-class-lock-fastpath` b086f17aee was compared against this model before the port: three of the
mutants below are the PoC's behavior (`h1`, `h2`, `h3`), and three more are its listed simplifications
(`non2pl_not_counted`, `reader_no_count` for lockdb, and the strong count kept across a demotion, which the port
drops at the demotion and `demote_dec_first` guards).

## Claim and sources

| Id | Kind | Claim | Source |
|---|---|---|---|
| C1 | safety | No two transactions hold incompatible modes on the class, wherever their entries are (`Compatible`). | workspace #684 Question ("강한 락 전환"); the lock compatibility table `lock_Comp` (`lock_table.c`) |
| C2 | safety | While a strong mode (S, SIX, X, SCH_M, BU) is held or waited for, every holder's entry is in the resource's holder list (`AllShared`): the deadlock detector and `lock_grant_blocked_*` read only that list. | workspace #684 Question ("교착 탐지"); grill 2026-11-05; PoC commit b086f17aee message |
| C3 | safety | The close counter equals the counts its owners hold: in-flight strong requests, strong-granted entries, class non2pl entries, readers (`CntExact`). No count leaks, so the fastpath reopens when they are gone. | GLOSSARY "강한 락 카운터"; PoC protocol comment (`lk_Fp_strong_count`) |
| C4 | safety | With the resource mutex free, no sleeping request could be granted (`NoGrantableSleeper`): a release on the fastpath loses no wakeup. | workspace #684 할 일 1 ("타임아웃·인터럽트", 대기) |
| C5 | safety | A fastpath entry never stands where the shared grant would have removed the transaction's own non2pl entry or marked another's incompatible one (`Non2plSeen`). | grill 2026-11-05 ("non2pl 엔트리가 있으면 fastpath 를 닫는다"); PoC §5 ① |
| C6 | safety | No state without a step other than all transactions done: `res_mutex` is never waited for with a `hold_mutex` held (TLC deadlock check). | PoC protocol comment ("Lock order: res_mutex -> hold_mutex") |
| C7 | safety | A reader of the class's holder list (lockdb, `lock_class_has_other_writer`) reads it with no fastpath entry outside it (`ReaderSeesAll`). | grill 2026-11-05 ("lockdb 가 fastpath 락을 보인다"); PoC §5 ② |
| C8 | cost | A weak request that reads a count of 0 and has no entry in the holder list takes no `res_mutex` (`FastIsFast`). | workspace #684 Question (기여); PoC commit message |
| C9 | safety | A commit leaves no lock of the transaction (`CommitReleasesAll`). | `lock_unlock_all` header comment |

## Refinement map

`lock_manager.c` line numbers are those of the port's head (the Result section). "hold_mutex of t" is
`lk_Gl.tran_lock_table[t].hold_mutex`; "res_mutex" is the class resource's `LK_RES::res_mutex`.

| Model | Code | One step because |
|---|---|---|
| `fp[t]` | the transaction's class entry with `is_fastpath` set, linked in `class_hold_list` / `root_class_hold`, `res_head == NULL` | written under hold_mutex of t: by t (`lock_fp_try_grant` :4123, `lock_fp_release_entry` :4328) and by a mover (`lock_fp_transfer_one` :4222) |
| `shg[t]`, `shb[t]`, `wm[t]`, `wt[t]` | the entry in `LK_RES::holder` (granted_mode, blocked_mode) or `LK_RES::waiter` (blocked_mode, list order) | under res_mutex |
| `flag[t]` | `LK_ENTRY::holds_close_count` of a held entry | written by the entry's own transaction (:5561, :5940, :13454), one thread of it at a time (Bounds) |
| `n2[t]` | the non2pl entry in `LK_RES::non2pl`; its count is `holds_close_count`, set in `lock_initialize_entry_as_non2pl` :1356 | under res_mutex |
| `cnt` | `lk_Fp_close_count[hash (class)]` (`lock_fp_close_count` :666) | a `std::atomic<int>`: every load, `fetch_add` and `fetch_sub` is its own step |
| `counted[t]` | the local `fp_counted` of `lock_internal_perform_lock_object` :4803 | thread-local |
| `sawZero[t]`, `obs[t]` | the result of the load at :4155 / :4199, and `*entry_out`, `*is_fastpath_out` | thread-local |
| `scan[t]`, `rscan` | the loop index of `lock_fp_transfer_all` :4261: the hold lists still to visit, taken in the order of the transaction indexes (`Idx`, `FirstOf`: "t<k>" is the transaction of index k). The model visits every transaction (`RLock` sets `scan[t] = Trans`); the code's bound is `lk_Gl.num_tran_indices`, every index of the transaction table, and not the count of transactions in use (`num_trans`), which leaves a holder above it unvisited | thread-local |
| `pdec` | the `fetch_sub` of `lock_free_entry` :13454 for the non2pl entries a section freed (`lock_update_non2pl_list` :6297, `lock_remove_non2pl` :6229), still to come | the model drops them in one step at the section's end; the code drops each right after its grant, inside the section. In that window the section only goes on granting sleepers: a strong one holds its own count (`StrongOwned`), so the counter is not 0, and a weak one conflicts with no fastpath entry |
| `Request` + first half of `lock_fp_try_grant` | `pthread_mutex_lock (hold_mutex)` :4132 | only t holds its own hold_mutex for more than one step, so taking it never waits on a state the model distinguishes |
| `FRead` | `lock_fp_close_count (oid).load ()` :4155 / :4199 | one atomic load, inside hold_mutex |
| `FDecide` | the rest of `lock_fp_try_grant`: search, link or regrant, `pthread_mutex_unlock` | one hold_mutex section; it touches only t's hold list |
| `SCount` | `fp_closes` :4963 and `fetch_add` :4966 | one atomic; `holds_close_count` is the transaction's own |
| `XLock` | `LK_S_EXISTING_HOLDER`'s `pthread_mutex_lock (res_mutex)` for a conversion of a shared entry | lock acquisition |
| `RLock` | `find_or_insert` :4980 (returns with res_mutex held) | lock acquisition |
| `RScan` | one iteration of `lock_fp_transfer_all` :4261 (or `lock_fp_transfer_own` :4242): lock hold_mutex of u, move, unlock | one hold_mutex section under res_mutex; it waits for u to leave `f_read`/`f_dec` |
| `Decide` | `LK_S_NEW_REQUESTER` / `LK_S_EXISTING_HOLDER` up to `pthread_mutex_unlock (res_mutex)` or `LK_S_SUSPENDED` | one res_mutex section |
| `GUnlock` | the end of a res_mutex section that freed non2pl entries | see `pdec` |
| `Wake`, `GiveUp` | `lock_suspend` :2912 returning `LOCK_RESUMED` / anything else | decided under the thread entry mutex (`thread_lock_entry`), which `lock_grant_blocked_holder` :3383 and `lock_grant_blocked_waiter` :3500 take before a grant: no grant follows a give-up |
| `GiveUpClean` | `lock_internal_perform_unlock_object (entry, false, false)` of the waiting entry (`lock_internal_unlock_entry` :5625) | one res_mutex section |
| `End` | the `fp_counted` block at the end of the request :5557-5566 | one atomic, or a write of the transaction's own flag |
| `URead` | `__atomic_load_n (&entry_ptr->is_fastpath)` :5663 | one atomic load, no mutex |
| `UGo` | `lock_fp_release_entry` :4328 | one hold_mutex section |
| `UTLock`, `UTMove` | `lock_fp_self_transfer` :4302 | res_mutex acquisition, then one hold_mutex section and the unlock |
| `URLock` | `lock_internal_unlock_entry` from `pthread_mutex_lock (res_mutex)` to `lock_add_non2pl_lock` :2176 | res_mutex section up to the first atomic |
| `URInc` | the `fetch_add` of `lock_initialize_entry_as_non2pl` :1356 | one atomic |
| `URDec` | the `fetch_sub` of `lock_free_entry` :13454 for the released entry | one atomic; it follows `URInc` in the code (`lock_add_non2pl_lock` precedes `lock_free_entry` in `lock_internal_unlock_entry`) |
| `USettle` | `lock_grant_blocked_holder`, `lock_grant_blocked_waiter`, `pthread_mutex_unlock (res_mutex)` | the rest of the res_mutex section |
| `UFin` | `lock_unlock_all` :10267: `lock_remove_non2pl` per non2pl entry | one res_mutex section |
| `DLock`, `DDec` | `lock_internal_demote_class_lock` :5878: `holder->granted_mode = to_be_lock`, then the `fetch_sub` :5940 | res_mutex section up to the atomic, then the atomic |
| `KStart` … `KDec` | `lock_fp_enter_class_res` :4388 and `lock_fp_leave_class_res` :4411, called by `lock_class_has_other_writer` :10645, `lock_class_has_conflicting_holder` :10676 (a strong mode) and, per class, `lock_fp_transfer_every_class` :4426 for `xlock_dump` :12029 | `fetch_add`; `find_or_insert`; one hold_mutex section per transaction; the read and the unlock; `fetch_sub` |
| `EnvRaise`, `EnvDrop` | the same counter raised and dropped for another class of the partition | atomics |
| `SettleOne`, `Settle` | `lock_grant_blocked_holder` :3383, `lock_grant_blocked_waiter` :3500 (unchanged code) | inside the caller's res_mutex section |

Callers of the protocol entry points (code-index `callers`): `lock_internal_perform_lock_object` has 18 call sites in
10 functions, all `Request`; it is the only function that grants a class lock (`lock_hand_row_to_owner` grants rows).
`lock_internal_perform_unlock_object` has 13 call sites: with `(false, true)` an early release (`URead (t, "non2pl")`),
with `(false, false)` a plain one or the give-up cleanup, with `(true, false)` the commit paths
(`lock_unlock_all_hold_list`, `lock_remove_all_class_locks` at 2PC prepare). `lock_internal_demote_class_lock` has 7
call sites in 4 functions (`lock_demote_class_lock`, `lock_demote_read_class_lock_for_checksumdb`, `lock_demote_all_shared_class_locks`
four times, `lock_end_escalated_class_lock`): `DLock` when the new mode is weak; a lowering to a strong mode keeps the flag.

Not a step of the model, with the code fact that makes it safe:

- `lock_internal_demote_class_lock` of a fastpath entry (a weak mode lowered to a weaker one, `xlocator_demote_class_lock`): :5888 moves the entry into the holder list first (`UTLock`, `UTMove`), then lowers a weak mode there.
- A demotion of an entry whose `blocked_mode` is set keeps `holds_close_count` (:5937): the model demotes only from `idle`.
- An escalation (`lock_escalate_if_needed`) is a strong `Request` by a transaction that has an entry, then `DLock` at the statement's end (`lock_end_escalated_class_lock`).
- 2PC: `lock_unlock_all_shared_get_all_exclusive` writes a fastpath entry's key from `key_oid`; the restart re-requests it through `Request`.

## Fault table

| Fault | Where | Modeled |
|---|---|---|
| error return (no lock entry) | `lock_get_new_entry` in `lock_fp_try_grant`, `LK_S_NEW_REQUESTER`, `LK_S_FIND_RESOURCE` | `FDecide`'s second branch (the request goes to the shared table), `Decide`'s `"error"` branch |
| interrupt / query cancel | `lock_suspend` returning `LOCK_RESUMED_INTERRUPT` | `GiveUp` then `GiveUpClean` (one action for timeout, victim and interrupt: all three leave through `lock_internal_perform_unlock_object (entry, false, false)`) |
| lock timeout, deadlock victim | every unconditional request that waits | `GiveUp`/`GiveUpClean`; a conditional request: `Decide`'s `"timeout"` branch |
| conditional latch failure | not applicable: no page is fixed in the mapped code | — |
| OOM | the entry allocation above; `lock_add_non2pl_lock`'s allocation failure leaves no non2pl entry, which is the state of a `"plain"` release | `URead (t, "plain")` |
| crash / `kill -9` | not applicable: the lock table is volatile; a 2PC prepared transaction's locks are re-requested through `lock_internal_perform_lock_object` (`lock_reacquire_crash_locks`), the modeled request | — |
| spurious wakeup | `lock_suspend` loops on its own state (unchanged code): a sleeper leaves only granted (`Wake`) or given up | — |
| concurrent DML | other transactions' requests and releases are the model's processes | `TranStep` |
| vacuum | not applicable: no version is read | — |
| checkpoint, page flush | not applicable: no page | — |
| HA log apply | not applicable: the applier's locks are requests like any other | — |
| nested statement | not applicable: no snapshot is read | — |
| another class of the same hash partition | `lk_Fp_close_count` has 1024 partitions | `EnvRaise`, `EnvDrop` |
| a request that starts over | `lock_join_existing_wait_train` → `LK_S_FIND_RESOURCE` | `Decide`'s last branch (once per request) |

Environment assumptions: none of the claims is a liveness claim, so no fairness is assumed.

## Mutants

Every mutant runs on `Trans = {t1, t2}`, `MaxOps = 2`. `PoC` marks the behavior of `poc/u1-class-lock-fastpath` b086f17aee.

| Mutant | Removes | Claim | Expected |
|---|---|---|---|
| `h1_no_transfer_existing_holder` (PoC) | the transfer when the strong requester's own entry is already in the holder list | C1 | violation Compatible |
| `no_counter_check` | the read of the counter before a fastpath grant | C1 | violation Compatible |
| `read_outside_mutex` | the counter read inside hold_mutex (read first, lock after) | C1 | violation Compatible |
| `demote_dec_first` | the order "lower the mode, then drop the count" | C1 | violation Compatible |
| `scan_no_hold_mutex` | hold_mutex of the scanned transaction in the transfer | C2 | violation AllShared |
| `h2_double_count_retry` (PoC) | the once-per-request guard of the raise | C3 | violation CntExact |
| `no_drop_on_failure` | the drop of the count when the request is not granted | C3 | violation CntExact |
| `demote_no_settle` | the grants after a demotion | C4 | violation NoGrantableSleeper |
| `non2pl_not_counted` (PoC) | the count of a class non2pl entry | C5 | violation Non2plSeen |
| `free_before_non2pl` | the order "add the non2pl entry, then free the released one" | C5 | violation Non2plSeen |
| `res_inside_hold` | the release of hold_mutex before res_mutex is taken | C6 | deadlock |
| `h3_reader_no_transfer` (PoC) | the transfer before a read of the holder list | C7 | violation ReaderSeesAll |
| `reader_no_count` | the count raised over the read | C7 | violation ReaderSeesAll |
| `always_slow` | the fastpath grant itself (the work the change saves) | C8 | violation FastIsFast |
| `release_no_recheck` | the re-check of `is_fastpath` under hold_mutex at the release | C9 | violation CommitReleasesAll |

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-fast-and-shared` | a fastpath entry and a holder-list entry of two transactions at once |
| `witness-moved` | a transfer moved an entry |
| `witness-strong-after-move` | a strong lock granted after a transfer |
| `witness-reopened` | a fastpath grant after a count was dropped |
| `witness-incon` | a non2pl entry marked inconsistent |
| `witness-timed-out` | a request ended by a timeout |
| `witness-woken` | a sleeper granted and woken |
| `witness-all-done` | every transaction finished with nothing held, the reader included |

## Dead expressions

Dead in every pass cfg:

- ClassLockFp.tla:313, ClassLockFp.tla:314, ClassLockFp.tla:315 — `SCount`'s branch for a request on the old path. A request reaches `SCount` only when it raises the counter, and one that raises is never on the old path (`fp_closes` excludes the shortcut, lock_manager.c:4970; IndInv `CountShape`). Fired only by the mutant `h1_no_transfer_existing_holder`.
- ClassLockFp.tla:449 — `End` for a request that raised nothing: such a request goes straight to `idle` (`EndPc`), a reduction of the model.
- ClassLockFp.tla:479, ClassLockFp.tla:480 — `UGo` when the unlocked read saw no fastpath entry: `URead` sends that release straight to `ur_lock` (IndInv `FpWhere`: `u_go` implies `rf`).
- ClassLockFp.tla:566, ClassLockFp.tla:567, ClassLockFp.tla:568, ClassLockFp.tla:578, ClassLockFp.tla:579 — the wrong order of the mutant `demote_dec_first`.

Dead in some pass cfgs and fired by another (the cfg's `uncovered-ok` lines name the action and the cfg that fires it):

- ClassLockFp.tla:298, ClassLockFp.tla:323, ClassLockFp.tla:324, ClassLockFp.tla:325, ClassLockFp.tla:365, ClassLockFp.tla:366, ClassLockFp.tla:367, ClassLockFp.tla:383, ClassLockFp.tla:384 — a request covered by, or converting, the transaction's shared entry (`XLock`, the holder branches of `Decide`): needs two requests of one transaction, fired by `ClassLockFp.two`.
- ClassLockFp.tla:406, ClassLockFp.tla:407, ClassLockFp.tla:408, ClassLockFp.tla:409, ClassLockFp.tla:410, ClassLockFp.tla:507, ClassLockFp.tla:549, ClassLockFp.tla:550, ClassLockFp.tla:551, ClassLockFp.tla:552, ClassLockFp.tla:553 — a non2pl entry and the drop of its count (`GUnlock`, `URLock`, `UFin`): needs a grant and an early release, fired by `ClassLockFp.two`.
- ClassLockFp.tla:470, ClassLockFp.tla:471, ClassLockFp.tla:487, ClassLockFp.tla:488, ClassLockFp.tla:495, ClassLockFp.tla:496, ClassLockFp.tla:497, ClassLockFp.tla:498, ClassLockFp.tla:499 — the early release of a fastpath entry (`UTLock`, `UTMove`): fired by `ClassLockFp.two`.
- ClassLockFp.tla:563, ClassLockFp.tla:564, ClassLockFp.tla:569, ClassLockFp.tla:570, ClassLockFp.tla:571, ClassLockFp.tla:572, ClassLockFp.tla:580, ClassLockFp.tla:581, ClassLockFp.tla:582, ClassLockFp.tla:583, ClassLockFp.tla:584, ClassLockFp.tla:585 — a demotion (`DLock`, `DDec`): fired by `ClassLockFp.two`.
- ClassLockFp.tla:591, ClassLockFp.tla:592, ClassLockFp.tla:593, ClassLockFp.tla:594, ClassLockFp.tla:599, ClassLockFp.tla:600, ClassLockFp.tla:601, ClassLockFp.tla:607, ClassLockFp.tla:608, ClassLockFp.tla:612, ClassLockFp.tla:614, ClassLockFp.tla:615, ClassLockFp.tla:616, ClassLockFp.tla:617, ClassLockFp.tla:618, ClassLockFp.tla:619, ClassLockFp.tla:625, ClassLockFp.tla:626, ClassLockFp.tla:627, ClassLockFp.tla:632, ClassLockFp.tla:633, ClassLockFp.tla:634 — the reader (`KStart` … `KDec`): fired by `ClassLockFp.reader` and `ClassLockFp.scale-3-reader`.
- ClassLockFp.tla:640, ClassLockFp.tla:641, ClassLockFp.tla:645, ClassLockFp.tla:646 — the other class of the partition (`EnvRaise`, `EnvDrop`): fired by `ClassLockFp.env`.

## Bounds

- `ClassLockFp.cfg`: 3 transactions, 1 operation each. `ClassLockFp.two`: 2 transactions, 2 operations each
  (conversions, demotion, early release). `ClassLockFp.reader`: 2 transactions with a reader of the holder list.
  `ClassLockFp.env`: 2 transactions with another class of the partition. `ClassLockFp.scale-3-reader`: 3 transactions
  with the reader.
- IndInv's inductiveness is checked by Apalache for 3 transactions and every value of `MaxOps`, `EnvOps`, `RdRuns`.
- One class and one counter partition: classes of other partitions share nothing with this one but hold_mutex,
  whose sections are single steps here.
- One thread of a transaction in the lock manager at a time: `lock_group` (`lock_group.hpp`) admits one owner; a
  guest enters only while the owner sleeps in `lock_suspend`, and the owner waits for it to leave
  (`lock_group::wait_for_guest`). A guest's request that finds the owner's blocked entry is the model's request that
  starts over (`Decide`'s last branch).
- Modes: IS and IX stand for the weak modes (SCH_S behaves as IS against X), S and X for the strong ones; SIX is
  taken as X. The order of the holder list (the upgrader positioning rule) is not modeled: a blocked holder is
  grantable when its mode is compatible with every other holder's granted mode.
- Not covered: the cost of `lock_fp_transfer_all` (a hold_mutex pair per transaction slot, paid by strong requests
  and holder-list readers) — measured on the perf servers, not modeled.

## Trace validation

Instrumented build: scratch worktree `cas-fold-v2-fp684-instr` = the port's head plus
`tools/fold-v2/harness/fp684/trace/instr.py` (94 added lines, none removed), optdebug, `libcubrid.so.11.5`
6f55bfa6c22f. One event per step, written inside the step (under the mutex of the step, or right after its atomic),
`seq` from one `std::atomic<UINT64>`. `tools/fold-v2/harness/fp684/trace/record.sh` runs the JDBC scenarios of
`Fp684Trace.java` (3 connections, `cubrid lockdb` as the reader) through a DIRECT_HANDOFF broker;
`split.py` writes one log per class, with SCH_S folded to IS and SIX, SCH_M, BU to X.

| Run (`traces/`) | Events | What it covers | cfg |
|---|---|---|---|
| `fp_t1.log` | 100 | fastpath grants and regrants, lockdb moving them, DDL waiting behind a reader, a reader queued behind the waiting DDL, wake-ups, the count given to the entry and dropped at its release | `witness-trace-t1` |
| `fp_t2.log` | 80 | a DDL's lock timeout (`Sleep`, `Resume ok=0`, `Clean`), the fastpath reopened after it, a deadlock victim | `witness-trace-t2` |
| `fp_t3.log` | 41 | an escalation: the strong request of a fastpath holder, then the lowering and its count dropped (`Demote`, `DemoteDrop`) | `witness-trace-t3` |
| `fp_p.log` | 36 | fastpath grants and releases only | `witness-trace-p` |
| `fp_c.log` | 30 | the foreign key check's read of the holder list (`RdIn`, `Move`, `RdRead`, `RdOut`) | `witness-trace-c` |
| `fp_new.log` | 40 | a class name not yet committed: wait, early release (`N2Add`), the next request freeing the non2pl entry (`N2Free`, `FreeDrop`) | `witness-trace-new` |
| `fp_t1-move-dropped.log` | 99 | `fp_t1.log` with the reader's first `Move` removed | `reject-move-dropped` (refused) |
| `fp_t1-fast-under-count.log` | 100 | `fp_t1.log` with the weak request that met the raised counter turned into a fastpath grant | `reject-fast-under-count` (refused) |

A log ends where a fourth transaction arrives (the model has at most 3): 12 events were cut from each of
`fp_t1`, `fp_t2`, `fp_t3`, `fp_p` (the connection that takes the final lockdb listing).

Each class shares its counter partition with the virtual class of its catalog directory OID (the same page, slot
− 32768); the run's requests on those are IS and IX only (31 and 3), so nothing else raised the counter.

`Ret` and the `Unlock` of a blocked entry are observations (the state must match, no step is taken); `N2Free` is one
when the grant section's own step already freed the entry.

Actions no recorded run reaches:

- `UTLock`, `UTMove` (the early release of a fastpath entry): the callers are the consistency checks
  (`xboot_checkdb_table`, `locator_check_by_class_oid`, `catalog_check_consistency`). The recorded run's
  `cubrid checkdb -C <db> fp_t2` stopped at the name format (rc 1); a separate probe with `dba.<table>` (rc 0, 79
  events) released every class lock at its commit (8 `Unlock k=commit`, none `k=non2pl`), so no early release of a
  fastpath entry happened. Covered by TLC only.
- `UFin`'s removal of a non2pl entry at commit: in the recorded run the next request of the same transaction
  freed it first. Covered by TLC only.
- `Decide`'s start-over branch (a guest thread of a parallel query meeting its owner's blocked class entry), the
  allocation failures, `EnvRaise`/`EnvDrop` (no strong request on a class of the same partition). Covered by TLC only.

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

The fork's `unit_tests/tla_paths/CBRD-27430-fp684/` holds one path per witness, mutant, trace witness and reject cfg
(31 paths, 62 ctest items with the `_mc` variants), driven by `unit_tests/tla_paths/test_class_lock_fp_paths.cpp`
on an in-process server (database `lfppathsdb`): t1, t2, ... are actor threads with transactions in the order of
their names, k is the reader. A step ends at a `LOCK_FP_STEP` site of `lock_manager.c` (compiled only under
`CUBRID_UNIT_TEST_ENABLED`, and only for the driven class):

| Model step | Site |
|---|---|
| `Request`, `FLock` | `lockfp.locked`, after `pthread_mutex_lock (hold_mutex)` in `lock_fp_try_grant` |
| `FRead` | `lockfp.read`, after the load in `lock_fp_reads_zero`; a request the code reads no count for (strong, a regrant of the held mode, an entry in the holder list) takes no step there |
| `FDecide` | `lockfp.refused` before `lock_fp_try_grant` returns false; a fastpath grant returns to the driver |
| `SCount`, `RLock`, `XLock` | `lockfp.raised`, `lockfp.res`, `lockfp.xres` |
| `RScan`, `KScan` | `lockfp.scanned` after the hold list of a driven transaction (the choice `lockfp.scan`); the last, empty `RScan` takes no step |
| `Decide`, `Wake` | `lockfp.ret` (a counted request) or the return; `sleep` is the thread in `lock_suspend`; a retry is `lockfp.retry` |
| `GiveUp`, `GiveUpClean` | `lock_force_thread_timeout_lock` by the driver, then `lockfp.uread` of the cleanup, then the return |
| `URead`, `UGo`, `URLock`, `URInc`, `URDec` | `lockfp.uread`, `lockfp.ugone`, `lockfp.unlinked`, `lockfp.n2counted` (after the new non2pl entry is linked), `lockfp.freed` (a freed entry's count dropped) |
| `DLock`, `DDec` | `lockfp.lowered`, `lockfp.ddone` |
| `KStart`, `KLock`, `KRead` | `lockfp.kraised`, `lockfp.kres`, `lockfp.kread` |

What the model leaves open is planted through choices: `lockfp.fp_no_entry` and `lockfp.no_entry` (no lock entry
could be allocated, `FDecide`'s and `Decide`'s error branches) and `lockfp.retry` (another thread of the transaction
waited on the resource: `Decide`'s start-over). The witness and mutant cfgs run under `ACTION_CONSTRAINT Followable`:
the model lets `FDecide` send a regrant of a held fastpath entry to the resource, which the code cannot (no
allocation, so nothing fails). The scan order is in `RScan` and `KScan` themselves (TLA-PATHS P24: TLC reports a
violation reached by a step the action constraint refuses); the six recorded runs are still accepted with it.

`res_inside_hold` expects a deadlock: its path is left when, with no site parking the actors, every request returns
or waits in `lock_suspend`. `tools/tla/mutant-paths`: `RESULT: OK`, 15 of 15 killed (`release_no_recheck` by
`lock_unlock_all`'s own check of an entry the release left).

## Result

2026-12-16, with the path tests (scan in index order, `Followable`, `TranNames` typed for Apalache):
`tools/tla/tla-check --workers 12 docs/tla/CBRD-27430-fp684`: `RESULT: OK`, 37 cfgs passed, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-fp684-20261215-231517-3148326`.

| cfg | Distinct states | Depth |
|---|---|---|
| `ClassLockFp` | 5,187,412 | 72 |
| `ClassLockFp.two` | 2,843,074 | 75 |
| `ClassLockFp.reader` | 1,850,294 | 70 |
| `ClassLockFp.env` | 807,178 | 65 |
| `ClassLockFp.scale-3-reader` | 42,251,872 | 80 |
| 15 mutant cfgs (`ACTION_CONSTRAINT Followable`) | each ends in its expected violation or deadlock (111 to 71,246 states) | 6 to 19 |
| 8 witness cfgs (`ACTION_CONSTRAINT Followable`) | each reaches its outcome (2,348 to 559,931 states) | 10 to 20 |
| `ClassLockFp.apalache-indinv` | pass, 2766 s | — |
| 6 `ClassLockFpTrace.witness-trace-*` | accepted | 56 to 204 |
| 2 `ClassLockFpTrace.reject-*` | refused | 45, 67 |

Spec sha256: `ClassLockFp.tla` 92d84772a85940afaf6881c7fed14e179d558ab023babf72db2d6192ac4be5af (the trace modules are
unchanged). Engine: fork `cas-fold-v2-fp684` 268a7fee2e on `cas-fold-v2` 3c1cdf1ace (1284854774 the fastpath, the same
patch as f36ddbc682; 447e8b7706 the path tests; 268a7fee2e code style).

2026-12-08 `tools/tla/tla-check docs/tla/CBRD-27430-fp684`: `RESULT: OK`, 37 cfgs passed, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-fp684-20261207-235957-985494`.

| cfg | Distinct states | Depth |
|---|---|---|
| `ClassLockFp` (3 transactions, 1 operation each) | 5,924,484 | 72 |
| `ClassLockFp.two` (2 transactions, 2 operations each) | 2,959,688 | 75 |
| `ClassLockFp.reader` | 2,047,062 | 70 |
| `ClassLockFp.env` | 834,915 | 65 |
| `ClassLockFp.scale-3-reader` | 57,751,272 | 80 |
| 15 mutant cfgs | each ends in its expected violation or deadlock (110 to 65,341 states) | 7 to 19 |
| 8 witness cfgs | each reaches its outcome | 9 to 21 |
| `ClassLockFp.apalache-indinv` (IndInv, 18 conjuncts, 3 transactions, every `MaxOps`, `EnvOps`, `RdRuns`) | pass, 1627 s | — |
| 6 `ClassLockFpTrace.witness-trace-*` | accepted | 56 to 204 |
| 2 `ClassLockFpTrace.reject-*` | refused | 47, 67 |

TLAPS: not requested (cubrid-tla P48).

Counterexamples of the correct variant: one, a model error in the claim, not a hole. The first form of C2 said
"while anything waits"; TLC showed a weak waiter that had timed out (its entry still queued until its cleanup takes
res_mutex) beside a new fastpath grant. A weak waiter conflicts with no fastpath entry, the deadlock detector draws
no edge to one, and `lock_grant_blocked_waiter` skips nothing because of it, so C2 is stated for strong modes held or
waited for.

Spec sha256 (`summary.txt`): `ClassLockFp.tla` f8557de54d2e5b14dc7fcf78ce1d29dbb821c4fc6ece34a822c2fcaaf0db6a92,
`ClassLockFpTrace.tla` 133cbab638bba3967d40cd2f0c2dff684be1e8e5f1fc31408dbef95edca81ef5,
`ClassLockFpTraceData.tla` 0baad333067063c734d60cdf38ac63c16d1d05f078f4ba8f018402d4e7c612be.

Engine: fork `xmilex-git/cubrid` branch `cas-fold-v2-fp684` f36ddbc682 (on `cas-fold-v2` 2702fd0e00). The traces ran on
the optdebug build of that sha plus the instrumentation, `libcubrid.so.11.5` 6f55bfa6c22f.

Rebased 2026-12-08 onto `cas-fold-v2` f40f72bd8e as cfb31c8fce (fork branch `wip/cas-fold-v2-fp684`): the same patch
(`git patch-id` dd993ee0a8d1 before and after; f40f72bd8e does not touch `lock_manager.c` or `lock_manager.h`), so the
map's coordinates and the recorded traces stand.
