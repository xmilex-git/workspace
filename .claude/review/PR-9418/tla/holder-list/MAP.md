# holder-list: the holder list of a lock resource at PR 9418 (CBRD-29239), head d7f4b8f78

Two modules. `LockHolders` is one `LK_RES` with its lists, its totals and the threads that wait on it. `HolderLook` is two
threads of one transaction between the look into the hold list and the resource mutex. `LockHoldersInd` holds the initial
predicate of the inductive check, `LockHoldersTrace` the trace validation.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | No two transactions hold modes that conflict (safety). | JIRA 29239 section 1, "기대"; PR Purpose 1 |
| C2 | The total mode after an unlock is the one that the full walk gives (equivalence). | PR Implementation "놓기", "debug 빌드는 지름길의 답을 ... 비교"; the assert after the total in `lock_internal_unlock_entry ()` |
| C3 | A conversion that skips the walk gets the answer of the walk (equivalence). | PR Implementation "변환"; the comment on `lock_is_weak_mode ()` |
| C4 | `holder_prev` agrees with the list, and `lock_is_linked_holder ()` tells a holder from any other entry (safety). | PR Implementation "`LK_ENTRY.holder_prev`"; the header comment of `lk_entry` |
| C5 | No request stays asleep at the head of its list without a conflict: the stricter grant loses no wakeup (safety form). | JIRA Specification Changes "잠금의 승인·대기 결과와 오류 코드가 그대로" |
| C6 | An acquisition that trusts the look makes no second holder entry of its transaction (safety). | PR Implementation "얻기"; the comment before the shortcut in `lock_internal_perform_lock_object ()` |
| C7 | A wait that ends takes out its own entry, not another one of its transaction (safety). | the comment on `is_holder` in `lock_internal_unlock_entry ()` |

## Refinement map (model -> src/transaction/lock_manager.c at d7f4b8f78)

| Model | Code | One step because |
|---|---|---|
| `Compat`, `Conv` | `lock_Comp`, `lock_Conv` (`lock_table.c`) | constants |
| `FoldFrom` | `lock_fold_holder_modes ()` | called with `res_mutex` held |
| `LinkAt`, `Unlink`, `IsLinked` | `lock_link_holder_after ()`, `lock_unlink_holder ()`, `lock_is_linked_holder ()` | `res_mutex` |
| `Position` | `lock_position_holder_entry ()` | `res_mutex` |
| `GrantNew`, `BlockNew` | `lock_internal_perform_lock_object ()`: first holder of a resource, `LK_S_NEW_REQUESTER` granted, or queued up to the sleep | `res_mutex` until the thread entry mutex of the sleeper is held |
| `Convert`, `BlockConvert` | the same function, `LK_S_EXISTING_HOLDER` | the same |
| `Wake` | `lock_resume ()` with a state other than `LOCK_RESUMED`; `lock_suspend_internal ()` for an interrupt | thread entry mutex. A grant pass reads the wait of a thread one time, under the same mutex, so the wake is before or after the whole pass |
| `CleanHolder`, `CleanWaiter`, `Release` | `lock_internal_unlock_entry ()` with `TotalAfter` for the total | `res_mutex` from the list check to the end of the grants |
| `Demote` | `lock_internal_demote_class_lock ()` | `res_mutex` |
| `GrantHolders` | `lock_grant_blocked_holder ()` | inside the steps above |
| `GrantWaiters`, `GrantPartial` | `lock_grant_blocked_waiter ()`, `lock_grant_blocked_waiter_partial ()` | inside the steps above |
| `Release` for a row | `lock_remove_row_holder ()`: `lock_unlink_holder ()` of the only holder; `lock_hand_row_to_owner ()` sets the total itself | `res_mutex` |
| `HolderLook!Enter`, `Leave` | `logtb_exec_begin ()`, `lock_group::enter ()`, `exit ()`, `wait_for_guest ()` | one CAS, or `m_mutex` |
| `HolderLook!Look` | `lock_find_class_entry ()` | `hold_mutex` |
| `HolderLook!Res` | the shortcut or `lock_find_my_holder_entry ()`, then the grant or the queue | `res_mutex` |
| `HolderLook!OtherEnds` | the grant of a sleeper by another thread | `res_mutex` |
| `HolderLook!StepOut`, `StepBack` | `lock_suspend_internal ()`, `LOCK_RESUMED_ABORTED_FIRST` | the token and `m_mutex` |
| `HolderLook!Clean` | `lock_internal_unlock_entry ()`, which entry it takes | `res_mutex` |

Not modeled: `count` (a request for a mode already held changes no list), non2pl entries (another list), rows handed over
(`lock_hand_row_to_owner ()`, one holder), the exporter of a snapshot (`lock_holder_is_snapshot_exporter ()` tests the
granted modes of every holder itself).

Assumption A1 (`HolderLook!Res`): two requests of one transaction that run side by side do not ask for one class in modes
that a lock of another transaction tells apart. System threads take SCH_S or a conditional lock; a guest is refused for the
class its owner waits for (`lock_group::enter ()`), and reaches it only as the virtual class of a directory OID.

## Properties

`NoConflict` C1. `ShortcutsAgree` C2, C3. `TotalExactWhenWeak` C2. `PrevOK`, `LinkedOK` C4. `NoLostGrant`, `HeadSettled` C5.
`OneHolderEntry` C6. `OwnEntryOut`, `NoOrphan` C7. `OneEntry`, `StateOK`, `BlockedFirst`, `UpgradeOK` form the shape of the
lists. `IndInv` joins them for the modes without BU.

## Fault model

| Fault | Modeled as |
|---|---|
| lock timeout, deadlock victim, interrupt | `Wake`, at any time of a wait; the thread cleans up any time later |
| a victim that lets its siblings finish | `HolderLook!StepOut` |
| conditional or zero-wait request | changes no list: no step |
| OOM of an entry | returns before it changes a list: no step |
| error return, spurious wakeup | none in the mapped code: the sleep ends only through `lock_resume ()` or an interrupt |
| crash, checkpoint, flush, vacuum, HA apply, DML, nested statement | not applicable: the lock table is in memory and reads no page or snapshot |

No fairness: every claim is a safety property. C5 says that a sleeper at the head conflicts with a lock still held.

## Mutants

| cfg | Change | Violates | Kills |
|---|---|---|---|
| `mutant-suffix-only` | the merge-base e38b91f48: only the holders behind the blocked one count | `NoConflict` | C1 |
| `mutant-conv-new-weak-only` | the shortcut does not look at the total | `NoConflict` | C1, C3 |
| `mutant-conv-any-total` | the shortcut for every mode that the total admits | `ShortcutsAgree` | C3 |
| `mutant-keep-equal` | the total stays when an equal holder leaves | `ShortcutsAgree` | C2 |
| `mutant-stop-at-first` | the total is the mode of the first holder | `ShortcutsAgree` | C2 |
| `mutant-link-no-next-prev`, `mutant-unlink-no-next-prev` | the next entry keeps its old `holder_prev` | `PrevOK` | C4 |
| `mutant-no-regrant` | the cleanup of a conversion grants no one | `NoLostGrant` | C5 |
| `HolderLook.mutant-trust-system`, `mutant-trust-gated` | the shortcut also for the system transaction, or in a parallel section | `OneHolderEntry` | C6 |
| `HolderLook.mutant-unlock-by-tran` | the merge-base: the entry is found by its transaction | `OwnEntryOut` | C7 |

`equal-stays-as-left` passes: `left_mode = NA_LOCK` for an entry that stays decides nothing. `left_mode` is what the entry had
in the total. If that is weaker than a weak total, another holder makes the total; if it is equal, the walk runs anyway.

## Witnesses

`witness-passed-over`: a woken conversion in front of a sleeping one that conflicts with its granted mode. `witness-two-blocked`:
two blocked conversions. `HolderLook.witness-granted-between`: a class granted between the look and the mutex of a sibling, in a
parallel section; `solo-no-grant-between` shows that it cannot happen outside one. `HolderLook.witness-beside`: the wait of a
victim beside a holder entry of its transaction.

## Counterexamples

| cfg | Class |
|---|---|
| `witness-bu-hidden`: BU granted beside IS | not of this PR. A conversion IS to BU that waits makes the total BU, which hides the IS of another holder from a new BU request. The code (`LK_S_NEW_REQUESTER`, the total of a blocked conversion) is the same at e38b91f48. No run |
| first `IndInv`: a request behind a woken waiter could be granted | the invariant was too strong; the cleanup of that waiter grants it (`HeadSettled`) |
| first `HolderLook`: two holder entries | model error, forbidden by A1 |

## Bounds

Main 3 transactions, IS IX S SCH_M; `scale-all-modes` 7 modes; `scale-4-trans` 4 transactions; `bu` with BU, without C1 and C5.
SYMMETRY on the transactions. `inductive-indinv` by TLC: Apalache has no RECURSIVE operators, which the grant passes are, and
the only constant it would leave open is the set of transactions, which it fixes too. `HolderLook`: 2 threads, 2 requests each,
2 locks of the other transaction.

## Trace validation

Instrumented optdebug builds, added lines only (`git diff | grep -E '^-[^-]'` empty): the head d7f4b8f78 (libcubrid sha256
`d07faea411624b8c...`) and the merge-base e38b91f48 (`5f74897e741c204e...`). Each event carries the lists and the totals as the
step left them, and the model must give the same. `CUBRID_TLA_CLEANUP_DELAY_MS=6000` holds a woken conversion before its cleanup.

| Run | Events | Outcome | cfg |
|---|---|---|---|
| head, repro of JIRA section 1 (T3 ends while T1 is woken and not cleaned up) | 15 | accepted | `LockHoldersTrace.witness-trace-head-repro` |
| head, four sessions: timeouts of waiters and conversions, a grant pass over three requests, an online index | 48 | accepted, all nine actions | `witness-trace-head-cover` |
| merge-base, the same repro | 15 | refused at event 12: the release of T3 grants SCH_M to T2 beside the IS of T1 | `reject-base-repro` |
| merge-base, against `suffix_only` | 15 | accepted, and `NoConflict` fails | `witness-trace-base-repro`, `mutant-base-repro` |
| head-cover without its first timeout; head-repro with the release before the wake | 47, 15 | refused | `reject-no-wake`, `reject-release-before-wake` |
| head-cover, the looks of two transactions | | accepted | `HolderLookTrace.witness-trace-cover-t1`, `-t3` |
| the same with a look that misses a held class | | refused | `HolderLookTrace.reject-lost-entry` |

No run reached: a parallel section with a guest on the class of its owner, two threads of the system transaction on one class, and
a victim that steps out. The debug assert beside the shortcut covers them in the debug suites of CI (run 51269080404).
The other mutants were not run as code: each breaks an assert of the debug build, not a result.

## Result

- 2026-12-24, `RESULT: OK`, 36 cfgs, run dir `.git_ignored_dir/scratch/tla/holder-list-20261224-144803-1390440`.
- Main 14,346 states / 3,450 distinct (with SYMMETRY); `scale-all-modes` 33,780; `scale-4-trans` 36,481; `inductive-indinv` from
  6,909 IndInv states. TLAPS 요청 없음.
- Engine: head d7f4b8f78, merge-base e38b91f48, instrumented optdebug builds.
- sha256 of the files:
  - 85e6a5753fc2c41202cd1676378e14106fa131ef6087f10908641be00dfc5dad  HolderLook.tla
  - 896130d5b6d9990850cdf706f8f1c8e988be52f259c2a47104ca6075f0311f4a  HolderLookTrace.tla
  - 99b0e14e505dab761ea741f81e41261af86faee1290b20c1ddf8bf5149facaaf  HolderLookTraceData.tla
  - dd5468f5303de496cbb9e1b9e2e44486a754fa6261970f11151fc85a7ce50e41  LockHolders.tla
  - 12fab3d431a95e2c64a8ee5e864aa8720f54f57fa1d1b06c9852669c5ed0fe34  LockHoldersInd.tla
  - 9260878a8ad8a54a20afd3aa18ff179d00922b662651574927814344cd29f044  LockHoldersTrace.tla
  - ea73067f6095e6f7274977ad307d909efc8e27c89d7538e4a81e41d989a411cd  LockHoldersTraceData.tla
  - a4c11e3985caddcd649c960abe0f6301088f2269b666eb3093bcd4e14a74d224  MAP.md
