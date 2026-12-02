# OncePerExec — PR 8623 (CBRD-28120), head 99cb66aa94 (r2; r1 reviewed ab85c1240)

Code: PR head `99cb66aa94` (merge-base develop `ed394047b5`; the PR's own change since r1 is `b02c917b5`: `expr_slot_clone`), `src/query/expr_compile.c`
(`expr_compile_generic`, `expr_generic_operand_fixed`, `expr_k_generic`, `expr_prog_enter_execution`,
`expr_prog_prepare`, `expr_scan_pred_share_build`, `expr_prog_dump`, `expr_image_get_prog`), `src/query/regu_var.hpp`
(`fetch_opcode_caches`, moved), `src/query/fetch.c` (`fetch_arith_caches`, the interpreter's FETCH_ALL_CONST rule the
PR mirrors), `src/object/object_primitive.c` (`pr_clone_value`). State-shaped: one EXPR_PROG of one XASL clone, run by
one thread at a time (a parallel worker draws its own clone, px_scan `task::clone_xasl`).

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | Every row reads the value the interpreter gives the node (results and errors unchanged) | equivalence | PR Remarks "스펙 변화: 결과·오류는 그대로" |
| C2 | A once step of an execution with an identity computes its body at most once per execution (cost) | safety (ghost counter, P83) | JIRA Expected Result (host-variable LIKE as fast as the literal), PR Purpose |
| C3 | No row reads its right operand as unfetched by a skip mark another row or execution left (CONCAT's `?` rule) | safety | PR Implementation (the mark cleared on the hit path) |

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `Init` (`once`) | `expr_compile_generic`: `!tried && !width_bucket && arith->pred == NULL && fetch_opcode_caches (opcode)`, every operand a cell, `expr_generic_operand_fixed` of each cell -> `step->out = (DB_VALUE *) 1` | compile, one thread |
| `Row` (check) | the '?' check step before the generic step: a NULL left operand marks the right operand unfetched (`step->skip`) | per row, one thread |
| `Row` (hit) | `expr_k_generic`: `skip` read, `step->skip = 0`, `out != NULL && once_exec != 0 && once_exec == n_executions` -> return | one call |
| `Row` (compute) | the body (`step->fn`), error -> `ER_FAILED`; a slot step: `pr_clear_value (out)`, `expr_slot_clone (arithptr->value, out)` (fails -> `ER_FAILED`, nothing kept), then `once_exec = n_executions`; otherwise `*out_cell = arithptr->value` | one call |
| `Row` (`n'`) | `expr_prog_prepare`: an execution without an identity (`exec_stamp_valid` false) enters again on every row (`n_executions++`) | one call |
| `NextExec` | `expr_prog_reset` at the end of an execution (slot values released), the next execution's `expr_prog_enter_execution` (`n_executions++`) | between executions |

Functions of the diff: `expr_k_generic` (`Row`), `expr_compile_generic` and `expr_generic_operand_fixed` (`once`),
`expr_scan_pred_share_build` (a generic slot is not shared: not modeled, no consumer reads it; its effect is the page
batch staying on, checked by the PR's trace), `expr_prog_dump` / `expr_image_get_prog` (printing, the image reader's
check: fault table), `fetch_opcode_caches` (moved unchanged: the `caches` input).

## Fault model

| Fault | Modeled as |
|---|---|
| error return of the body | `fails` in `Row`: the statement stops, nothing kept (`once_exec` set only after a copy) |
| OOM in the copy into the slot | `Oom` (on in every cfg): `expr_slot_clone` returns `ER_FAILED`, `once_exec` stays; the statement stops, or under the page batch the chunk goes to the row path with the error cleared (`expr_batch_run`) and the step computes again (`failed' \in BOOLEAN`). r1's `pr_clone_value` (error dropped, NULL kept) is `mutant-clone-drops-error` |
| OOM in `expr_k_relabel`'s copy (COLLATE node) | a per-row step with no execution state: the row fails instead of passing NULL; not modeled |
| interrupt / query cancel | the execution ends (`NextExec`) |
| concurrency, lock, latch, crash, DML, vacuum, checkpoint, HA | not applicable: a program is private to the thread running its clone |
| nested statement (SP SQL) | a nested statement runs another clone's programs; the outer program's stamp is unchanged (not modeled) |
| execution without an identity | `valid = FALSE`: every row enters again, the step computes on every row |

## Properties

`SameAnswer` (C1), `OncePerExecution` (C2), `NoStaleSkip` (C3), `IndInv`.

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base: a generic step never computes once | `OncePerExecution` | C2 |
| `mutant-row-once` | the fixed-operand check dropped | `SameAnswer` | C1 |
| `mutant-no-exec-check` | `once_exec` not compared with `n_executions` | `SameAnswer` | C1 |
| `mutant-no-clear-on-hit` | the skip mark cleared only on the compute path | `NoStaleSkip` | C3 |
| `mutant-clone-drops-error` | r1 head `ab85c1240`: `pr_clone_value` drops the failed copy, NULL kept with `once_exec` set (r1 H1) | `SameAnswer` | C1 |

## Witnesses

`witness-hit` (a once step returns at once on a later row), `witness-copy-fail` (the head reaches the failed copy).

## Dead expressions

None reported by the final run.

## Bounds

E = 2 executions, R = 2 rows (scale E = 3, R = 3); operand fixed or per row, operator caching or not, try step or not,
identity or not, the execution whose left operand is NULL (none, 1, 2; scale up to 3). Apalache: `CInit` two shapes,
one step.

## Trace validation

Instrumented build: `99cb66aa94` + `TLATRACE` (scratch worktree `pr8623-tla`, additions only, script
`.git_ignored_dir/scratch/batch1124/tla/instr8623.py`): `Decide`, `Owned` in `expr_compile_generic`; `Exec` in
`expr_prog_enter_execution`; `Hit`, `Once`, `Row`, `Fail` (`copy=1` for `expr_slot_clone`) in `expr_k_generic`; an
env-gated fault `CUBRID_TLA_CLONE_FAIL_AT=n` fails the n-th `expr_slot_clone` of a non-NULL value with
`ER_OUT_OF_VIRTUAL_MEMORY`. optdebug (`libcubridsa.so` ac8a2cf3), SA mode (`csql -S`), 30-row table.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-like` | `payload LIKE ?` executed three times: 145 events | accepted |
| `witness-trace-concat` | `LIKE CONCAT (?, '%')` with NULL then a value: 218 events | accepted |
| `witness-trace-escape` | `LIKE ? ESCAPE ?`: 49 events | accepted |
| `witness-trace-coalesce` | `COALESCE (note, ?) = ?`: no slot, a Row per row | accepted |
| `witness-trace-subq` | correlated scalar subquery `concat (?, '-') \|\| b.payload`: 617 events | accepted |
| `witness-trace-copyfail` | the first copy fails (`Fail copy=1`); the page batch hands the chunk to the row path, which computes the step again (`Once`, same execution); count 10, no error: 91 events | accepted |
| `reject-recompute` | a Hit logged as a second Once in the same execution | refused |
| `reject-stale-hit` | the Once of execution 2 dropped, so a Hit reads execution 1's slot | refused |
| `reject-no-slot` | a qualifying Decide without its Owned | refused |
| `reject-hit-after-copy-fail` | the recompute after the failed copy dropped: a Hit reads the slot the failed copy left | refused |

## Counterexamples

- r1 H1 (`pr_clone_value` drops the failed copy) is fixed by `b02c917b5`; it is now `mutant-clone-drops-error`.
- None on the head.

## Findings

None. r1's H1 is fixed (`b02c917b5`) and kept as a mutant.

## Result

- 2026-11-24 (r2), `tools/tla/tla-check .claude/review/PR-8623/tla/once-per-exec` -> `RESULT: OK` (20 cfgs: main and
  scale with the copy fault on, 5 mutants rejected, 2 witnesses, 6 trace runs accepted, 4 corrupted runs refused,
  Apalache IndInv). Run dir `.git_ignored_dir/scratch/tla/once-per-exec-20261124-135122-1709816`.
- spec sha256: `OncePerExec.tla` 3335b44981e22ec3; `OncePerExecTrace.tla` b14dc94e7fcb3c2e; `OncePerExecTraceData.tla` 149332d8bcc32629.
- Engine: `99cb66aa94` + TLATRACE, optdebug, SA. TLAPS 요청 없음.
- r1 (2026-11-20, `ab85c1240`): `RESULT: OK`, 17 cfgs, H1 as a witness.
