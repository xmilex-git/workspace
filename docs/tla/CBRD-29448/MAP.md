# PxCancel — one cancel of a transaction reaches every thread of its parallel sections (CBRD-29448, PR 9574)

`KILL QUERY` sets one flag, `tdes->interrupt`. Before the change the first look cleared it, and the other parallel
workers ran on. Now no look clears it while a parallel section is open; the opener clears it as the last section closes.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | While a section is open, every look of a thread of it after the cancel finds the cancel. | JIRA CBRD-29448 Expected Result; `lock_group::keep_interrupt ()` comment |
| C2 | A cancel that ended a statement is not found again after it (its cleanup, the next statement). | PR body, Implementation 2; `lock_group::section_end ()` comment |
| C3 | A cancel is not lost: a statement that goes on after its section (LIMIT, EXISTS) finds it at its next look. | the same comment, "the interrupt is still to stop the statement" |
| C4 | The error of a worker that failed by itself stays the error of the statement. | PR body, Remarks; `query_executor::run_jobs ()` step 6 |
| C5 | The opener ends. | JIRA Expected Result |
| C6 | After the own error of an inner section is answered, no lock request is refused for it. | `lock_group::clear_interrupt ()` comment |

## Refinement map (model -> code, head of PR 9574)

| Model | Code | One step because |
|---|---|---|
| `O_open`, `N_open` | `worker_manager::try_reserve_workers ()`: `lock_group_section_begin ()`, then the tasks | the count goes up before any task is pushed |
| `W_look`, `I_look` | `logtb_is_interrupted_tdes ()` with `clear`: the read of `tdes->interrupt`, `lock_group::keep_interrupt ()` | the read and the store of `m_interrupted` are one step here. In the code `N_clear` can come between them; then the mark stays, but its finder is stopped by the interrupt, so the outer statement ends |
| `W_look`, error branch | a worker's own error; `execute_job_internal ()` / `task_manager::handle_error ()` raise the interrupt, a scan does not | |
| `N_join`, `O_join` | `worker_manager::wait_workers ()` | |
| `N_close`, `O_close` | `worker_manager::release_workers ()`: `lock_group::section_end ()` | `m_mutex`; the opener's error is its own (`er_errid ()`) |
| `O_take` | the opener takes a worker's error: `parallel_scan::manager::next ()`, `parallel_scan_merge_multi ()`, `hjoin_px_exchange_finish ()`, `hjoin_p2_px_finish ()`, the `main_error_context` of the sorts, `leader_errors` of the GROUP BY merge, `task_manager::handle_error ()`, `heap_get_capacity_parallel ()`, `btree_capacity_run_workers ()` | the workers are joined, or publish it under a mutex before they are |
| `O_close`, `jobs` branch | `run_jobs ()` step 6 and `task_manager::clear_interrupt ()`: `lock_group_clear_interrupt ()` | the opener is alone: its workers are joined |
| `N_clear` | the three places that clear the interrupt while an outer section can be open: `task_manager::clear_interrupt ()` (a merge join), `query_executor::run_jobs ()` step 6, and `qexec_execute_query ()` at the end of a statement. The last two run below an outer section when a function that the opener of a parallel scan calls runs a statement | the inner section's workers are joined; the first error decides. For an own error the mark `m_interrupted` goes with the flag, both under `m_mutex` (`lock_group::clear_interrupt ()`) |
| `N_report` | `execute_job_internal ()`: the error to the list, the interrupt raised for the siblings. A scan does not raise it | |
| `O_wait`, `ended` | `scan_end_parallel_*_scan ()` before the workers are done: `JOB_ENDED` | |
| `O_look` | the next look of the opener with no section open: it clears | single thread |
| `U_cancel` | `xlogtb_kill_or_interrupt_tran ()`, `xlogtb_set_interrupt ()` | environment, no fairness |
| `ranOn`, `lost`, `stale`, `live`, `fresh` | ghosts | |

`Nest` stands for every thread that opens a section below another one: a job of the outer section, or the opener of a scan through a
function. A worker of a scan opens none: `process_xasl_node_recursive_force_cannot_parallel ()` gives a correlated subquery
`parallelism` 1, and `compute_parallel_degree ()` answers 0 for it. A PARALLEL_ENABLE function runs no SQL.

Not modeled:
- `keep_interrupt ()` of the lock waits (it sets the same `m_interrupted`), and `abort_deferred`: then the flag stays for the opener as on
  develop.
- A cancel between the own error of an inner section and its `N_clear`. The flag has one bit, so it goes with that error (`live` ends
  in `N_clear`), as on develop. The error ends the statement, unless a handler of the function takes it.
- `~query_executor ()`: it clears for a code `ERROR_INTERRUPTED_*` only, the case `innerErr = "real"` of `N_clear`.

## Properties

| Name | Kind | Claim |
|---|---|---|
| `EveryLookStops` | invariant | C1 |
| `NoStaleCancel` | invariant | C2 |
| `NoLostCancel` | invariant | C3 |
| `RealErrorStays` | invariant | C4 |
| `NoRefusalWithoutInterrupt` | invariant | C6 |
| `Finishes` | liveness, WF of every thread but the user | C5 |
| `IndInv` | inductive, Apalache (`apalache-indinv`, 3 workers, 2 inner) | C1-C4, C6 |

## Fault model and environment assumptions

| Fault | Modeled |
|---|---|
| error return of a worker | the `real` branch of `W_look` |
| interrupt | `U_cancel`, at any time, at most `MaxCancel` times |
| cancel between two statements | `fresh`: the opener's next look takes it. With no further look the next request clears it: `cas.c` `db_set_interrupt (0)` before each request, `csql.c` `csql_execute_statements ()`; the same as for a serial statement |
| query timeout | not applicable: a passed deadline is never cleared |
| lock timeout, latch failure, OOM | the same as an error of the worker |
| crash, vacuum, checkpoint, HA, DML | not applicable: the state is in memory and lives as long as the statement |

## Mutants

| cfg | Change | Kills |
|---|---|---|
| `mutant-develop` | the first look clears the flag (develop 60f8fbe6a6) | C1 |
| `mutant-clears-before-join` | the section closes before its workers end | C1 |
| `mutant-inner-clears` | every close clears, not only the last | C1 |
| `mutant-nested-clears` | the clear of an inner section also takes a cancel (712565946e; `outer-scan` ran on after `KILL QUERY` on that build) | C1 |
| `mutant-mark-stays` | the clear of an own error leaves `m_interrupted` set (0823fcacd9; the next statement of the function failed with ER_INTERRUPTED on that build) | C6 |
| `mutant-closes-first` | the opener closes the section before it takes the error of a worker (`parallel_scan_merge_multi ()` of 07d9927c44: the next statement of the transaction was cancelled in 23 of 23 runs) | C2 |
| `mutant-never-clears` | no close clears | C2 |
| `mutant-always-clears` | the last close clears a cancel that no look found | C3 |
| `mutant-clears-unanswered` | the last close clears also when the opener has no error | C3 |
| `mutant-cancel-hides-error` | the opener reports the interrupt of a stopped sibling before the error of the worker that failed | C4 |
| `mutant-no-done-on-cancel` | a worker that the cancel stopped does not say that it is done | C5 |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-all-stopped` | every worker of both sections stopped by the cancel |
| `witness-early-answered` | the scan ended early and the cancel still ended the statement |
| `witness-late-cancel` | a cancel after the last section, all workers done |

## Traces

Instrumented release build of cfd570ee4e, `traces/fold.sh` names the threads and keeps the first `Found` of each worker. A worker finds the
flag again in its cleanup, as after a query timeout.

| cfg | Run |
|---|---|
| `witness-trace-scan` | a parallel scan with a correlated subquery, `KILL QUERY` |
| `witness-trace-jobs` | two scalar subqueries, 7 workers, `KILL QUERY` |
| `witness-trace-early` | a scalar subquery with LIMIT, `KILL QUERY` |
| `witness-trace-error` | a division by zero in one worker, no cancel |
| `reject-no-cancel`, `reject-not-cleared`, `reject-close-before-join` | the scan run with one event dropped, changed or moved |
| `reject-develop` | the scan run against the rule of develop |

No run of these reached the nested section (`N_*`), an early end that a worker's look met (`ended`), and a cancel after the
section. A UNION ALL of two GROUP BYs opens three sections at once, two of them by the opener itself; the model has one for the
opener, so its run is not in the list. Its log shows what the model says: no close but the last clears the flag.

## Bounds

TLC: 2 workers (one of them nested), 2 inner workers, 2 looks each, 2 cancels; scale: 4 workers, 3 cancels. Liveness: the smaller bound.

`scale-3` needs 30 to 45 minutes (2704 s on 2026-12-27); its cfg has a limit of 3600 s.

## Result

2026-12-27, engine head d7ef8a38a4 (PR 9574): `tools/tla/tla-check --final docs/tla/CBRD-29448` printed `RESULT: OK`, run dir
`.git_ignored_dir/scratch/tla/CBRD-29448-20261227-130849-3284676`.

- `PxCancel`: 1,285,091 states generated, 364,874 distinct, depth 29. `scale-3`: 380,064,970 and 75,324,069, depth 38.
- `apalache-indinv`: the invariant is inductive for one step from each state that satisfies it.
- The eleven mutants are rejected, the three witnesses are reached, four recorded runs are accepted and four changed ones are rejected.
- Two gaps that the review of the PR found, both on heads that the earlier model passed:
  - The model had `kept`, but no property said what it does while it holds: it refuses locks. `NoRefusalWithoutInterrupt` and
    `mutant-mark-stays` close it.
  - "Take the error of the worker" and "close the section" were one step, so a caller with the other order could not be written. `O_take`
    and `mutant-closes-first` close it.
- Gap found earlier: the first model did not have the three clears at the end of a nested statement and passed, while the build of
  712565946e lost a cancel there. `N_clear` and `mutant-nested-clears` close it. No recorded run covers `N_clear`; the repeated cancels of
  the statement `outer-scan` do (20 of 20 on 07d9927c44).
- TLAPS: not requested. The recorded runs are of an instrumented release build of cfd570ee4e.

```text
00e491f6ae06a600529173c0143ccf2515d54d472c5406c53ae98110bd2e1e3f  PxCancel.tla
f6d9108de7a7660be4c686eb8b842e00f09c0d9ec42a4a48976bae4217a59c22  PxCancelTrace.tla
1a09f71f199a19e7598509c69d95205d390e4bd105d75865e232e1501129fff0  PxCancelTraceData.tla
6bc6417e5e09f57b3b7a50bf8c404c9ba31ac5992361153fa89159db02dbff35  PxCancel.apalache-indinv.cfg
2dece9d37f3d79ef3433ef58498043c2206c3b5b241f5d70747b49b93652d94e  PxCancel.cfg
a5f71553651a8d8e095ecd91c11682a391c183e0b002e5cc2fa5cf6aea3c3e73  PxCancel.live-finish.cfg
7249d38f82b7777c1a70e8c8db272c595d1f9c140a0d0f41a8b63136299436d3  PxCancel.mutant-always-clears.cfg
9b0946839d7631a0ed07e5812e05eceb94f2ada3fffa2c2f31dd175ca40e58fb  PxCancel.mutant-cancel-hides-error.cfg
21bdd570756965fbacd0e2f88e6284cf187a8b16364ef2498eaedfb0d8cea3e1  PxCancel.mutant-clears-before-join.cfg
940d54e76419d60433bfd210ba2340cc07e0a418377e6e3671486c7d85a65882  PxCancel.mutant-clears-unanswered.cfg
de73ac0aae1e2f4f630f923ce40ab4ce4e8d7f7668b456380682d4dde2b2a122  PxCancel.mutant-closes-first.cfg
d1fa243f6e5c285a255b9d026d780067bc0e68e6229003db8d7c68d220beb0cf  PxCancel.mutant-develop.cfg
fb20ccd078c0b2337f273a6fa02ca51b9b907c1e030a7524b2322161e79a6ec7  PxCancel.mutant-inner-clears.cfg
85534ae899f1d8ff20a37fac8e5b1728ed62859848da03de7da0aa9bdb109916  PxCancel.mutant-mark-stays.cfg
987b8aeba0e9210d48a61520ea7893aa5acc23fb1e0fc5b82e7698500f919989  PxCancel.mutant-nested-clears.cfg
9b979ba537702e9378f584d43f61664a79885ebb25f022e3aeceba027f034e59  PxCancel.mutant-never-clears.cfg
3efb0a56f61aeba04367d19275ba5beae2ac40885595ea7df88071fa22565299  PxCancel.mutant-no-done-on-cancel.cfg
cf01ee3391f6a5c39b1308d229fb9eb121b50e93368538576942fcf9521f96c2  PxCancel.scale-3.cfg
5af8d2654d82b489a03c0045409c24f9ae1d21e119892ceba1f10b8761055a51  PxCancel.witness-all-stopped.cfg
b2f41f7f966d1f5e9e6c1ad9d4170c17005115b37498bca6ae190c1110d0ff6d  PxCancel.witness-early-answered.cfg
936287eafd16b4ccb01296b0b632dce64a00839e2933ac521c3ded6fc78d705b  PxCancel.witness-late-cancel.cfg
7bae5e1ab3a838ba5d4a5b115c4399a2ae764828f8acffb5b4397f2eeab8305d  PxCancelTrace.reject-close-before-join.cfg
1600a05ed0ad01ed5f02e41816cd01b4f6b887ab39cf98dc6c77868a14ffba48  PxCancelTrace.reject-develop.cfg
d6ee68be1fd3c98dd175fb39015497d0a13750fcb64eed01c5b202632cd47212  PxCancelTrace.reject-no-cancel.cfg
c41d32dc46fda6ce67774b3f4fbb819ed9cea7f809d959fd61b93cbc97aaec4d  PxCancelTrace.reject-not-cleared.cfg
250c30bc72fff276a4504f7e48865e32857c41155e7156a483bf8658c20bd101  PxCancelTrace.witness-trace-early.cfg
79b4aacb698cc1ff6977f174b7371c04f17439dd6f98149d8ec6decc45f9f04c  PxCancelTrace.witness-trace-error.cfg
d714367667f3dc11e88c420e7c05c6d3731dc84ab8e43dbb197e06d67829f860  PxCancelTrace.witness-trace-jobs.cfg
eeb58cbf23754a32228ab191ced222dfc941c99c875193537b3ff4c87b466c58  PxCancelTrace.witness-trace-scan.cfg
```
