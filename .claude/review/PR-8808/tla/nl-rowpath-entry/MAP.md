# NlRowpathEntry — TLA+ Verification Map (PR #8808 / CBRD-28032, commits 7411eee0db and bba079b443 (keys with more OIDs than one OID buffer))

The entry of a join scan (`qexec_execute_scan`) goes to its row path by a state kept in the XASL node
(`xasl->nl_state`) instead of looking at its batch on every visit. The model is `NlBatchRowpath` (the same PR at
`bcf9cd63ed`, directory `../nl-batch-rowpath`) plus the state of the scan L1 of the chain Root -> L1 -> L2. Both
modules also have the outer-row class "big" (an inner key with more OIDs than one OID buffer) of the change after
7411eee0db: the copy of `NlBatchRowpath.tla` in this directory is the module of `../nl-batch-rowpath` with that
class added (`.git_ignored_dir/scratch/job28032/tla/big.py`), so the refinement C2 compares the two entries on the
same batch behavior.

## Claim and sources

| ID | Claim | Kind | Invariant / property | Source |
|---|---|---|---|---|
| C1 | While the entry of a scan takes its outer rows by the state (a run, or a scan that never holds a row), the scan holds no row and the batch below holds none, replays none and passes none on; a new execution of a cached plan starts with the state off | safety | `RowPathSafe` | comment of `QEXEC_NL_ROW_PATH_*` and of `qexec_nl_row_path_begin ()` (`src/query/query_executor.c:13396-13408`, `13740-13764`); commit message of 7411eee0db |
| C2 | With the state, every step is a step of the model before the change (`NlBatchRowpath`): the batch gets back the rows left of the run, `plain` and whether an outer row is inside the row path, so results, order, errors and the batch's back-off are the same | equivalence | `AbsSpec` (refinement PROPERTY, mapping `skip1 <- AbsSkip`, `passing1 <- AbsPassing`) | grill decision Q6 of 2026-11-28 ("A moves only where the hold decision is made; results and trace line-identical"); comment of `qexec_nl_row_path_end ()` (`13653-13682`) |
| C3 | The entry takes the rows of the following scan at once only for a held row that is being joined and whose rows are coming up, never while the following scan passes held rows on | safety | `HeldSafe` | comment of `QEXEC_NL_ROW_PATH_HELD_ROW` (`13402-13403`) and of `qexec_execute_scan ()` (`15260-15274`) |

| C4 | An outer row whose inner key has more OIDs than one OID buffer is not held by a batch that holds no row: its row path goes on from the OIDs just read, the index is read once for it, and the batch backs off as one that held the row alone did. Behind held rows it is held and closes the batch | safety (work not redone) | `NoWastedIdleHold` (the counter `wastedIdleHolds` also counts a "big" row held on an empty batch), witnesses `big-pass`, `big-held-behind` | user decision of 2026-11-29 on the index objects read twice ("응고쳐"); comment of `qexec_nl_batch_add ()` and of `scan_index_nl_batch_keep_first ()` |

The claims C1..C5 of `NlBatchRowpath` (rows once and in order, error order, `plain`, the swapped slot, idle rows,
the held-row entry) are conjuncts of this model's `IndInv` too, read over `AbsSkip` / `AbsPassing`; their mutants
are in `../nl-batch-rowpath`.

Speed is not a claim of the model: it is measured (instructions a visit, wall time on a perf server).

## Refinement map (`src/query/query_executor.c` at bba079b443)

| Model state / action | Code | One step because |
|---|---|---|
| `rp1`, `rpLeft1`, `rpIn1` | `xasl->nl_state` of L1: `QEXEC_NL_ROW_PATH_OFF` / in a run (`>= QEXEC_NL_ROW_PATH_RUN_END`, rows left `QEXEC_NL_ROW_PATH_ROWS_LEFT`, `QEXEC_NL_ROW_PATH_IN_ROW`) / `QEXEC_NL_ROW_PATH_HELD_ROW`; "thru" is a run of a scan with `!own->on \|\| own->pass` (`QEXEC_NL_ROW_PATH_MAX_ROWS` rows) | written only by the thread that executes the scan (a parallel worker has its own XASL clone) |
| `skip1`, `plain1`, `passing1` during a run | `own->skip`, `own->plain`, `own->passing`: not touched while the state is on (stale); `AbsSkip`, `AbsPassing` are what they stand for | same thread |
| `slot1 = "row_plain"` | `next_scan_fnc[-1] = qexec_execute_scan_row_plain` + `xasl->nl_state = QEXEC_NL_ROW_PATH_ALWAYS` (`qexec_execute_scan_outer_body`, L14981-14982) | same thread |
| `RpBegin` | `qexec_nl_row_path_begin` (L13749-13762) with `qexec_nl_row_path_holds_none` (L13713-13735), called at the two exits of `qexec_execute_scan_by_batch` that follow the row path (L15130, L15137) | the call returns to the outer between the model's steps; the guard is evaluated in one call |
| `L1NextOuterRowPath` (new row) | `qexec_execute_scan` L15213-15217 (`state - 1`), then `qexec_execute_scan_row_body` | one call of the entry |
| `L1NextOuterRowPath` (run is through) | `qexec_execute_scan` L15234-15239: `qexec_nl_row_path_end` (L13658-13680), then `qexec_execute_scan_by_batch` leaves the run (`own->plain = false`, L15063-15073) in the same call | one call of the entry |
| `L1NextOuterRowPath` (error row) | the row path returns `S_ERROR` with the state in a row: L15248-15254, no `qexec_nl_batch_error_ahead` | one call of the entry |
| `L1NextOuterByBatch` | `qexec_execute_scan_by_batch` (L15040-15139), the entry before the change | as in `NlBatchRowpath` |
| `L2DirectEnd` / `L2ReplayAdvance` with `RpRows` (row end) | `qexec_execute_scan` L15248-15254 (`state - 1` after the row path returned not `S_SUCCESS`) | one call |
| `L2BatchAdd`, `endNow` | `qexec_nl_batch_add` L14228-14232: `n_rows` becomes 1, `qexec_nl_row_path_end_above` (L13691-13705) | inside the call of the scan that holds the row, before it returns |
| `L2BatchAdd` after `endNow` | `qexec_execute_scan` L15255-15258 -> `qexec_execute_scan_row_path_ended` (L15150-15164) -> `qexec_execute_scan_outer_end` (L14919-14942) | the same call of L1's entry that handed the row down |
| `L2BatchAdd`, `rpStill` (mutant only) | `qexec_execute_scan` L15249-15254 taken with a batch below holding a row: the `assert (qexec_nl_row_path_holds_none (xasl))` | — |
| `L2EmitNext`, `rp1' = "held"` | `qexec_execute_scan_by_batch` L15099-15108 | one call |
| `L2DirectEnd` / `L2ReplayAdvance`, `"held"` to `"off"` | `qexec_execute_scan` L15220-15233 (`S_END` or an error from the following scan, or `next_scan_on` false) -> `qexec_execute_scan_held_row_ended` (L15175-15188) | one call |
| `RootEnd` / `L1EndBatch` / error-ahead branch of `L1NextOuterByBatch` (`passes_on`) | `qexec_nl_batch_passes_on` L13770-13780: `assert (!QEXEC_NL_ROW_PATH_IN_RUN (...))`, `qexec_nl_row_path_end (batch->outer)` | one call |
| `ResetExecState` (`rp1' = "off"`) | `qexec_nl_batch_free` L13983, from `qexec_clear_xasl` (L2833) and `qexec_execute_mainblock_internal` (L26678) | end of an execution |
| `L1NextOuterByBatch`, `k = "big"` on an empty batch | `qexec_nl_batch_add`: `scan_index_nl_batch_collect` not complete, `batch->n_rows == 0`, not a semi or anti join: `scan_index_nl_batch_keep_first`, `qexec_nl_batch_drop_rows` (the key hash the test noted), `backoff` doubled, `skip = backoff`, `row_target` reset, `S_DOESNT_EXIST`; `qexec_execute_scan_join` sets `passing` | one call of the scan's entry; the collect comes before the row is counted and before `qexec_nl_row_path_end_above`, so no state above is touched |
| `L1NextOuterByBatch`, `k = "big"` behind held rows | `qexec_nl_batch_add`, the last `else` of the collect's outcome: `closed = true` (`qexec_nl_batch_is_full` doubles `row_target`), the row is the batch's last | one call |
| all other actions | as in `../nl-batch-rowpath/MAP.md` | — |

Callers of the entry points: `qexec_nl_row_path_end` — `qexec_nl_row_path_end_above` (L13697),
`qexec_nl_batch_passes_on` (L13777), `qexec_execute_scan` (L15237), `qexec_sq_batch_arm` (L15551);
`qexec_nl_row_path_begin` — `qexec_execute_scan_by_batch` (L15130, L15137); writers of `xasl->nl_state` — L13665,
L13679, L13760, L13983, L14982, L15106, L15216, L15229, L15232, L15252, and `stx_map_stream_to_xasl` /
`stx_build_xasl_node` (`src/query/stream_to_xasl.c:294`, `2968`: 0).

The end of the state in `qexec_nl_batch_passes_on` is never reached with the state on in this model (TLC: the
branch of `RootEnd` that sets `rpBug` by `RpRows` stays FALSE; `HeldSafe` holds with no end of "held" there): a held
row's state is ended by the `S_END` of the same call chain before the scan can set `drain` or `outer_ended` on the
batch below, and a run is ended when that batch took its first row. The call is the release-build fallback of the
assert beside it.

## Fault table

| Fault class | Modeled? | Handling / justification |
|---|---|---|
| Value error of an outer row (`S_ERROR` from the row path) | Yes | `errRow`; in a run the error goes up at once (`L1NextOuterRowPath`), which is right only with nothing held below: `RowPathSafe`, `ErrorOrder`; witness `err-in-run` |
| Early stop (LIMIT, interrupt, any other error) | Yes | `EarlyStop` at any state, then `Restart` |
| Cached plan executed again | Yes | `MaxExec = 2`; `ResetExecState` resets the state; mutant `keep-rp-on-restart` |
| OOM in `qexec_nl_batch_add` | Static | the row is counted (`n_rows++`) and the state above ended before the copy's error is looked at (L14227-14238): an error leaves the state off |
| Parallel workers (`qexec_execute_scan_ptr`) | Abstracted | each worker runs its own XASL clone with its own `nl_state` and `nl_batch` (`stx_build_xasl_node` sets 0; `qexec_nl_batch_free` in `qexec_clear_xasl`) |
| Correlated subquery batch (`qexec_sq_batch_arm`) | Static | L15548-15556 end the state of every scan above and set `no_row_path`, which `qexec_nl_row_path_begin` tests first: those scans never leave `"off"`. Runtime: the subquery set of the smoke (`sqthru`, 171 lines) equal to the head |
| Chains of three scans or more (the walks of `qexec_nl_row_path_end_above` and `qexec_nl_row_path_holds_none` over batches that stay open across their outers' rows) | Trace + runtime | the model has two scans below the root; the two walks are checked on recorded runs of a three-scan chain by `NlRowpathEntryTrace` (`EndsAbove`, `HoldsNone` over 12 levels), and by the assert at L15251 over CTP sql (17,923 cases) and medium (975) on the optdebug build |
| Where the inner index stands for a "big" row (the OID buffer, the place inside the key, the key values) | Outside the model | the model has rows and batches, no index. On an empty batch the scan is left one OID before its buffer's first (`S_ON`, `curr_oidno = -1`), a state of the scan's own step, and the next rewind is a whole one. Behind held rows the index stays inside the key (`nl_keep_index`) while the rows ahead are joined from their OIDs after `scan_index_nl_batch_rewind`, which touches neither the key values nor the B-tree scan; guards: a read of the index while it is kept is an assert and an error (`scan_get_index_oidset`), the last row's rewind checks that the index did not move and reads it again otherwise, `qexec_nl_batch_drop_rows` ends the keeping, `scan_open_index_scan` starts with it off. Runtime: the big-key set of the smoke (163 statements twice, SA and CS, release, optdebug and optdebug with the system malloc checked) equal to the build before #8627, and `readkeys` of the inner scan in the traces |
| Lock timeout, deadlock, latch failure, crash, vacuum, concurrent DML, HA apply, nested statement | N/A | the state is private memory of one execution of one thread; it reads no page, lock or snapshot |

## Mutants

| Mutant cfg | Claim killed | Expected violation | Fault injected |
|---|---|---|---|
| `NlRowpathEntry.mutant-no-end-above.cfg` | C1 | `RowPathSafe` | `qexec_nl_batch_add` does not end the state of the scans above when the batch takes its first row |
| `NlRowpathEntry.mutant-begin-ignores-below.cfg` | C1 | `RowPathSafe` | `qexec_nl_row_path_begin` without the `n_rows` test of `qexec_nl_row_path_holds_none` |
| `NlRowpathEntry.mutant-keep-rp-on-restart.cfg` | C1 | `RowPathSafe` | `qexec_nl_batch_free` does not reset `xasl->nl_state` |
| `NlRowpathEntry.mutant-end-stale-skip.cfg` | C2 | refinement (`AbsSpec`) | `qexec_nl_row_path_end` leaves `own->skip` as it was when the run began |
| `NlRowpathEntry.mutant-held-on-unheld.cfg` | C3 | `HeldSafe` | `QEXEC_NL_ROW_PATH_HELD_ROW` set for a row that is not a held row being joined |
| `NlRowpathEntry.mutant-hold-big.cfg` | C4 | `NoWastedIdleHold` | a row whose key has more OIDs than one buffer held by an empty batch, as before the change (the index is read twice for it) |

## Witnesses

`witness-run` (`NotRpRun`), `witness-run-two` (`NotRpRunTwo`), `witness-run-end` (`NotRpRunEnd`: a run through by
its count), `witness-end-above` (`NotRpEndAbove`), `witness-end-above-run` (`NotRpEndAboveRun`: a run with rows left
and an outer row inside over a batching L2), `witness-thru` (`NotRpThru`), `witness-held` (`NotRpHeld`),
`witness-err-in-run` (`NotRpErrInRun`), `witness-second-exec` (`NotRpSecondExec`), `witness-big-pass`
(`NotBigPass`: a "big" row passing an empty batch with the back-off set), `witness-big-held-behind`
(`NotBigHeldBehind`: a "big" row held last by a batch of two rows or more, being replayed).

## Trace validation

Recorded on an add-only instrumented optdebug build of the change (scratch worktree
`CBRD-28032-rowpath-instr`: 7411eee0db, the change's diff, and 68 added lines over it; `libcubrid.so.11.5` sha256
`e172be3d8e68b307...`, `libcubridsa.so.11.5` `a3156cc5a66435a1...`), CS mode on the port of claim `rp28032`
(`data_buffer_size=512M`), one server start per run, the same statement executed two or three times in one session
(`.git_ignored_dir/scratch/job28032/tla/rec/`: `load.sql`, `q_*.sql`, `record.sh`, `instr.py`). A negative
`state=` of a `BatchFree` line is rewritten to `state=0 negstate=<n>` before `tools/tla/trace2tla` (the data module
does not extend Integers).

- Accepted (`NlRowpathEntryTrace.tla`, one state per scan of the chain, 12 levels):
  - `witness-trace-warm` (`RunWarm`, 679 events): two scans, three executions; 6 `RpBegin`, 290 `RpNew`,
    296 `RpRowEnd`, 3 `RpEnd reason=run_end`, a `BatchFree` with a run on.
  - `witness-trace-chain` (`RunChain`, 1,309 events): three scans, two executions; runs on both lower scans,
    `RpEnd reason=above` with rows left and an outer row inside (`left=29 inrow=1 skip=29`), 3 `RpEndedMidRow`,
    91 `HeldSet` / `HeldEnd`.
  - `witness-trace-thru` (`RunThru`, 635 events): the middle scan never holds a row (covering index, `pass=1`) over
    a batching scan: `RpBegin thru=1`, ended by the first row the scan below holds, 4 `RpEndedMidRow`.
  - `witness-trace-always` (`RunAlways`, 3 events): a scan that never holds a row with no batch below: `Always`.
  - `witness-trace-big` (`RunBig`, 926 events): joins whose inner keys have 20,000 and 16,000 OIDs, as the first
    outer rows, behind held rows, in the second scan of a three-scan chain and in its third: 4 `BigPass` (2 at
    level 1, 2 at level 2, each with `nrows=0` and no state touched), 88 `BatchHold`, 13 `RpBegin`.
- Refused corrupted runs (`seq` renumbered):
  - `reject-no-end-above` (`BadNoEndAbove`): the `RpEnd reason=above` before a batch's first row dropped; refused at
    the `BatchHold`.
  - `reject-stale-skip` (`BadStaleSkip`): `skip` of an `RpEnd` one more than the rows left of the run.
  - `reject-begin-below` (`BadBeginBelow`): an `RpBegin` of the scan above right after the first row of the batch
    below.
  - `reject-big-held` (`BadBigHeld`): a `BigPass` right after a batch's first row (a row passed by a batch that
    holds one).
- Not in a recorded run: a value error inside a run (model witness `err-in-run` only), `RpEnd reason=passes_on`
  and `reason=sq` (the first is not reachable with the state on, see the refinement map; the second is the
  subquery batch the fault table keeps static).

## Dead expressions

All are branches only a mutant of `NlBatchRowpath` or of this module reaches:

- `NlRowpathEntry.tla:202`: `ResetExecState` keeping the state, mutant `keep-rp-on-restart` only.
- `NlRowpathEntry.tla:262`, `NlRowpathEntry.tla:263`: `plainSkipBug` branch of `L2EmitNext`, mutant `no_passes_on` of
  `NlBatchRowpath` only.
- `NlRowpathEntry.tla:353`, `NlRowpathEntry.tla:354`, `NlRowpathEntry.tla:355`: `slotBug` branch of `L2BatchAdd`,
  mutant `slot_when_below` only.
- `NlRowpathEntry.tla:360`, `NlRowpathEntry.tla:361`, `NlRowpathEntry.tla:362`: `rpStill` branch of `L2BatchAdd`
  (no flush, `rpBug`), reachable only with a state left on over a batch that holds a row: mutants `no-end-above`,
  `begin-ignores-below`.
- `NlRowpathEntry.tla:381`, `NlRowpathEntry.tla:382`: `rpStill` branch of `L2BatchAdd` over a batch that stays open,
  the same two mutants.
- `NlRowpathEntry.tla:409`, `NlRowpathEntry.tla:410`, `NlRowpathEntry.tla:423`, `NlRowpathEntry.tla:424`:
  `plainSkipBug` branches of `L2ReplayAdvance`, mutant `no_passes_on` only.
- `NlRowpathEntry.tla:735`, `NlRowpathEntry.tla:736`: `slotBug` branch of `RootEnd`, mutant `slot_when_below` only.
- `NlRowpathEntry.tla:771`, `NlRowpathEntry.tla:772`, `NlRowpathEntry.tla:773`: `keep_on_restart` branch of
  `Restart`, that mutant only.

## Bounds

Main: `N0 = 5`, `M2 = 2`, `FirstRows = 2`, `FirstBackoff = 2`, `MaxBackoff = 4`, `MaxCap1 = 4`, `Cap2 = 2`,
`MaxExec = 2`, `MaxErrors = 1`, every outer row of any of the four classes (idle, warm, cold, big). Scale: `N0 = 6`,
`Cap2 = 3` (`\* timeout: 7200`). A "big" row brings its first OIDs into a batch only as a warm row does (`addOid`,
`addChk`); pages of it named to the OS would end the batch as the cold rows of the model already do
(`backoff = 0`). Apalache (`CInit`): `N0 = 4`, the other constants as
in the main cfg, `MaxExec` and `MaxErrors` any natural number. Two scans below the root; every row of L1 has one
match and every row of L2 has `M2`.

## Result

- Date: 2026-11-29. Run command: `tools/tla/tla-check .claude/review/PR-8808/tla/nl-rowpath-entry`
- Run dir: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/nl-rowpath-entry-20261129-024120-4111001`
- Toolchain: `/nix/store/mcnrlar201f0kiwhaz2d8pfxhbl6h3zb-tla-tools` (TLC 2.18, Apalache 0.62.4); TLAPS 요청 없음.
- Engine: commit bba079b443 (`CBRD-28032-rowpath`; 7411eee0db plus the index kept for an outer row whose inner key
  has more OIDs than one buffer); trace runs on the instrumented optdebug build `libcubrid.so.11.5`
  `e172be3d8e68b307...` (the same source plus the trace lines).
- Spec sha256: `NlRowpathEntry.tla` `a6d7742a4a99c9fad0fa670cb6ee6ed359f34034a9469f344b532ed31cb17327`,
  `NlBatchRowpath.tla` `68a6ddbc705a9d895c471ed0ca92824ebce93b8dcbfc6c965381092f555f7b12`,
  `NlRowpathEntryTrace.tla` `008eeff4486aee4a42c429525381b61a3d18c0da4b2c837c84440d5563c93431`,
  `NlRowpathEntryTraceData.tla` `17455a6308e882378e6fe51d73541725b7f710be498515526e25fe38b55fcf0d`; no module
  was edited after the run started.
- 29/29 cfgs PASS: `NlRowpathEntry` (7,710,796 states / 5,352,572 distinct, depth 62, 483 s, invariants and the
  refinement PROPERTY `AbsSpec`), `scale-1` (44,886,324 / 31,108,616 distinct, depth 72, 2,534 s),
  `apalache-indinv` (43 s), 6/6 mutants (4 by `RowPathSafe` / `HeldSafe`, 1 by `NoWastedIdleHold`, 1 by
  refinement), 11/11 witnesses, 5/5 trace witnesses (679 + 1,309 + 635 + 3 + 926 events), 4/4 corrupted runs
  refused.
- Counterexamples met on the way, all model errors: the end of a run split from the exit of the batch-deciding
  entry (a begin / end loop on a ghost counter, cubrid-tla P87); the end of a run on an error row leaving `plain`
  before the old model raises the error (refinement step, the old model's granularity); one CTI from a state with a
  through scan over a non-batching scan after its first row and the slot not swapped (`SlotSettled` added). The
  2026-11-29 extension (outer-row class `big`) met none: its first whole-directory pass failed only on the
  dead-expression line numbers of this file, which the added lines had shifted.
- Final line: `RESULT: OK`
