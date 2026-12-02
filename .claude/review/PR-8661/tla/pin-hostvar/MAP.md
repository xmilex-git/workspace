# PinHostvar — PR 8661 (CBRD-28165), head 7ef968e660

Code: PR head `7ef968e66093854f0e8b14f72652b318fd881886` (merge-base develop `de4bb116e5`), `src/query/expr_compile.c`
(`expr_pin_hostvar_safe`, `expr_scan_pred_build`, `expr_pred_pin_hostvar`, `expr_pred_has_pin_hostvar`,
`expr_pred_pin_hostvars`, `expr_pred_pin_reset`, `expr_scan_side_value`, `expr_scan_pred_reset`,
`expr_scan_pred_prepare`, `expr_image_put_pred`, `expr_image_get_pred`, `expr_image_same_pred`),
`src/query/query_executor.c` (`qexec_clear_pred`: the final clear calls `expr_scan_pred_reset`),
`src/query/query_manager.c` (`query_id = ++tran_entry_p->query_id_generator`: query ids are counted per transaction),
`src/query/parallel/px_scan/px_scan_task.cpp` (`task::finalize`: a worker clears its clone with `is_final = true`).
State-shaped: one pinned leaf of one XASL clone, run by one thread per execution; the clone goes back to the pool and
another session may draw it with the same query id.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | Every row compares with the execution's bound value converted by the term's converter, as the interpreter does per row (results unchanged) | equivalence | PR Purpose "결과는 같습니다", Remarks |
| C2 | No execution reads a value another execution converted, another session's with the same query id included | safety (in SameAnswer) | PR Implementation (`expr_scan_pred_reset`, query id per transaction index) |
| C3 | An execution with a query id converts the bound value once (cost) | safety (ghost counter, P83) | JIRA Expected Result (as fast as a DOUBLE literal), PR Purpose |
| C4 | A pinned conversion never fails at execution (the `assert (false)` branch of `expr_pred_pin_hostvar`) | safety | PR Implementation (`expr_pin_hostvar_safe`) |

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `Start` | `qexec_execute_query` with a clone from `xcache_find_xasl_id_for_execute`; `vd->xasl_state->query_id` from `qmgr_allocate_query_entry` | per execution, one thread |
| `PinNext` (keep) | `expr_pred_pin_hostvar`: `pin_stamp_valid && pin_stamp == stamp` -> return | one call, one thread |
| `PinNext` (convert) | `expr_pred_pin_hostvar`: `pr_clear_value`, `fetch_peek_dbval` of `fetch_rhs`, `tp_value_convert (compare->conv[1], compare->target[1], ...)` unless NULL, `pin_stamp = stamp`, `pin_stamp_valid = (stamp != 0)` | one call |
| `OpenScan` batch | `expr_scan_pred_prepare` -> `expr_pred_pin_hostvars` before `eb_load_leaf_constants` loads `k_value` (`pinned_rhs`), at each scan open (`expr_batch_plan_reset_scan`) | one call per open |
| `Row` row path | `expr_scan_side_value`: `rhs_pin_hostvar` -> `expr_pred_pin_hostvar`, then the leaf compares `pinned_rhs` | one call per row |
| `Row` batch | the kernel compares the loaded constant; a chunk the batch hands back (`eb_fallback`) runs the row path | per chunk |
| `End` | `qexec_clear_xasl (is_final = true)` -> `qexec_clear_pred` -> `expr_scan_pred_reset` -> `expr_pred_pin_reset`: `pin_stamp_valid = false`, value NULL (success and error alike; a worker in `task::finalize`) | between executions |
| `Mutant = "unsafe-pair"` | `expr_pin_hostvar_safe` (DOUBLE <- SMALLINT/INTEGER/BIGINT/FLOAT/NUMERIC/MONETARY, BIGINT <- SMALLINT/INTEGER, INTEGER <- SMALLINT) | build |

Functions of the diff without an action: `expr_pred_has_pin_hostvar` (the root's `pin_hostvar_any` cache: decides
whether `expr_scan_pred_prepare` walks the tree, part of `OpenScan`), `expr_image_put_pred`/`expr_image_get_pred`/
`expr_image_same_pred` (the generated image carries flag 2 with no value; the server rebuilds the leaf with NULL,
checked by the debug comparison: fault table), comments in `expr_compile.h`.

## Fault model

| Fault | Modeled as |
|---|---|
| execution error / interrupt | `End`: the final clear runs on the error path too (`qexec_execute_query` `query_error:` -> `qexec_clear_xasl (..., true, ...)`) |
| conversion failure | `Bad` value under `unsafe-pair` only: the head admits no pair whose conversion fails |
| execution without a query id | `Qids` holds 0: the pin is not valid, the value converted on every use |
| another session drawing the clone with the same query id | `Start` chooses any query id, the last one's included (`witness-reuse`) |
| correlated subquery reopening the scan | `O = 2` opens per execution, the non-final clear keeps the pin (`witness-batch-reopen`) |
| parallel workers | each worker runs its own clone (`task::clone_xasl`) and clears it final: one model instance per clone |
| OOM | `tp_value_convert` of a number allocates nothing: not applicable |
| lock, latch, crash, DML, vacuum, HA, nested statement | not applicable: the leaf's state is private to the clone's thread |
| image unpack mismatch (flag 2 on a leaf whose right side is not a host variable) | `expr_image_get_pred` sets `r->failed`: not modeled |

## Properties

`SameAnswer` (C1, C2), `OncePerExecution` (C3), `NoConvFail` (C4), `IndInv`.

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base `de4bb116e5`: the leaf interpreted, the value converted on every row | `OncePerExecution` | C3 |
| `mutant-no-reset` | `expr_scan_pred_reset` leaves the pin: another session's execution with the same query id reads the old value | `SameAnswer` | C2 |
| `mutant-stamp-ignored` | the stamp comparison dropped, with the reset gone too (P74: the reset alone keeps the answer across executions, the stamp alone when query ids differ) | `SameAnswer` | C2 |
| `mutant-no-prepare` | the batch loads its constant without `expr_scan_pred_prepare`'s pin | `SameAnswer` | C1 |
| `mutant-unsafe-pair` | `expr_pin_hostvar_safe` admits a conversion that can fail | `NoConvFail` | C4 |

## Witnesses

`witness-reuse` (an execution draws the clone with the query id its pin was stamped with), `witness-batch-reopen` (a
batch scan reopened in one execution loads its constant without converting again).

## Dead expressions

Mutant-only branches: `PinHostvar.tla:98` and `PinHostvar.tla:99` (`no-prepare`), `PinHostvar.tla:114`,
`PinHostvar.tla:115` and `PinHostvar.tla:116` (`merge-base`), `PinHostvar.tla:136` (`no-reset`, `stamp-ignored`).

## Bounds

E = 2 executions, O = 2 scan opens, R = 2 rows, query ids {0, 1, 2}, bound values {NULL, 1, 2}; scale E = O = R = 3,
query ids {0..3}, values {NULL, 1, 2, 3}. Apalache: `CInit` at the main bounds, one step from any IndInv state.

## Trace validation

Instrumented build: `7ef968e660` + `TLATRACE` (scratch worktree `pr8661-tla`, additions only, script
`.git_ignored_dir/scratch/batch1124/tla/instr8661.py`): `Mark` in `expr_scan_pred_build`; `Hit`, `Conv` in
`expr_pred_pin_hostvar`; `Reset` in `expr_pred_pin_reset`; `Use` in `expr_scan_side_value`; `Prepare` in
`expr_scan_pred_prepare`. optdebug (`libcubridsa.so` of `~/optdebug/CUBRID-pr8661-tla`), SA mode (`csql -S`), auto-
parameterized literals.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-twoexec` | `d < 24`, `d < 10`, `d < 24` on 20,000 rows (page batch): one Conv per execution, a Hit per chunk; 4800 / 2000 / 4800 | accepted |
| `witness-trace-numeric` | `d > 0.03 and bi >= 100` (NUMERIC literal into DOUBLE, INTEGER into BIGINT) | accepted |
| `witness-trace-corr` | correlated scalar subquery `t.d < 30 and t.k = a.x` over 3 outer rows: one Conv, Hits on every reopen; 200 each | accepted |
| `witness-trace-update` | `UPDATE ... WHERE d < 3` then `d < 5` on 400 rows (a locking scan: the row path, `Use` then `Hit` per row) | accepted |
| `reject-conv-twice` | a Hit logged as a second Conv of the same leaf and query id | refused |
| `reject-stale-hit` | the second execution's Conv dropped: its Hits read the first execution's value | refused |
| `reject-hit-after-reset` | the second execution carries the first one's query id and its Conv is dropped: a Hit after the Reset | refused |

Not reached by a run: a NULL bind (an auto-parameterized literal is never NULL, and a `?` the parser types to the
column is not pinned), an execution without a query id. Both are in the model (`Vals` holds NULL, `Qids` holds 0).

## Counterexamples

None on the head.

## Findings

None.

## Result

- 2026-11-24, `tools/tla/tla-check .claude/review/PR-8661/tla/pin-hostvar` -> `RESULT: OK` (17 cfgs: main, scale, 5
  mutants rejected, 2 witnesses, 4 trace runs accepted, 3 corrupted runs refused, Apalache IndInv). Run dir
  `.git_ignored_dir/scratch/tla/pin-hostvar-20261124-135011-1707710`.
- spec sha256: `PinHostvar.tla` 74e45c40e6ff8563; `PinHostvarTrace.tla` 1d75e32e0f112bf3; `PinHostvarTraceData.tla` 3d9583f60c374835.
- Engine: `7ef968e660` + TLATRACE, optdebug, SA. TLAPS 요청 없음.
