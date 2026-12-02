# NlBatchRowpath — TLA+ Verification Map (PR #8808 / CBRD-28032)

## Claim

PR #8808 (`bcf9cd63ed6d473d19f0eaf0094f27ec7308c657`, `src/query/query_executor.c`, `src/query/scan_manager.c`, `src/query/scan_manager.h`) specializes the nested-loop batch join row path without changing join semantics:

| ID | Claim | Invariants | Code source (`src/query/query_executor.c`) |
|---|---|---|---|
| C1 | Every non-error outer row is joined once in exact nested-loop order; a value error never fires before held rows below are drained | `AllReturned`, `NoExtra`, `InOrder`, `ErrorOrder` | L13741-13771, L14766-14960, L14966-15155 |
| C2 | `own->plain` is never TRUE while `below->drain` or `below->outer_ended` is TRUE, while L1 holds rows/replays, or on a non-batching/passing scan | `PlainSafe` | L13630-13636, L13645-13666, L13741-13771, L14832-14842, L14890-14959, L15000-15016, L15794-15810 |
| C3 | `next_scan_fnc[-1]` is replaced with `qexec_execute_scan_row_plain` only when L1 never holds and L2 never holds | `SlotSafe` | L13572-13602, L14752-14756, L14786-14797, L15840-15875 |
| C4 | Idle outer rows (NULL join key / memoize hit) are never held on an empty batch; warm/sparse batches reset `row_target` to `FirstRows` | `NoWastedIdleHold`, `WarmTargetReset` | L14022-14037, L15101-15122 |
| C5 | Held-row `next_scan_on` entry fast path clears `next_scan_on` on `S_END`; cached-plan restarts reset `slot1` and `nl_batch` cleanly | `HeldFastSafe` | L14920-14947, L13835-13883, L15840-15875 |

## Refinement Map (`bcf9cd63ed6d473d19f0eaf0094f27ec7308c657`)

| Model state / action | Engine code (`src/query/query_executor.c`) |
|---|---|
| `on1, pass1, on2, span2` | `qexec_nl_batch_arm` (L13535-13602): `batch->on`, `batch->pass`, `batch->span` |
| `slot1` (`"scan"` / `"row_plain"`) | `func_vector[1]` / `next_scan_fnc[-1]` replaced at `qexec_execute_scan_outer_body` (L14787-14796) |
| `plain1, passing1, replaying1, rowOpen1` | `L1->nl_batch->{plain, passing, replaying, row_open}` |
| `nextScanOn1` | `L1->next_scan_on` |
| `b1, n1, i1, cur1` | `L1->nl_batch->{rows, n_rows, next_row}`, active outer row in `L1->val_list` |
| `skip1, backoff1, idle1, rowTarget1` | `L1->nl_batch->{skip, backoff, idle, row_target}` |
| `batchHinted1, batchChecked1, batchOids1` | `L1->nl_batch->{hinted, checked, n_oids}` |
| `b2, n2, i2, replaying2, drain2, flush2, outerEnded2, aheadErr2` | `L2->nl_batch->{rows, n_rows, next_row, replaying, drain, flush, outer_ended, ahead_error != NULL}` |
| `L1NextOuter` (slot / plain / through / skip / idle / hold / errRow) | `qexec_execute_scan_row_plain` (L14752), `qexec_execute_scan` (L14890-14959), `qexec_execute_scan_outer_body` (L14786-14845), `qexec_nl_batch_add` (L14022-14130), `qexec_nl_batch_error_ahead` (L13741-13771) |
| `L1FlushForError` | `qexec_next_root_row` / `qexec_nl_batch_error_ahead` flushing held rows at L1 before raising error |
| `L1OpenHeldRow` | `qexec_execute_scan_join` (L15134-15140): `qexec_nl_batch_open_row`, `batch->row_open = true` |
| `L1EndBatch` | `qexec_execute_scan_join` (L15101-15133) + `qexec_execute_scan_batch` (L14995-15017) |
| `L2DirectStart` / `L2EmitNext` / `L2DirectEnd` | `qexec_execute_scan_row_body` (L14212-14221, L14710-14721) + `qexec_execute_scan` held fast-path (L14926-14943) |
| `L2BatchAdd` / `L2ReplayAdvance` | `qexec_execute_scan_join` (L15050-15154) + `qexec_execute_scan_outer_body` (L14798-14843) |
| `RootEnd` | `qexec_next_root_row` (L15794-15810) + `qexec_nl_batch_drain_below` (L13645-13666) |
| `EarlyStop` / `Restart` | LIMIT/abort early exit + `qexec_nl_batch_free` (L13835-13883) + fresh `func_vector` in `qexec_execute_mainblock_internal` (L15840-15875) |

## Fault Table

| Fault class | Modeled? | Handling / Justification |
|---|---|---|
| Thread / scan interleaving (2-level NL chain L1 -> L2, span and non-span) | Yes | Full synchronous 2-level state machine (`on1/pass1/on2/span2`) |
| Parallel worker (`qexec_execute_scan_ptr`) | Abstracted | Workers clone `XASL_NODE` and own private `m_scan_func_ptr` and `nl_batch`; no cross-worker shared mutable batch state |
| Value error / deferred error (`qexec_nl_batch_error_ahead`) | Yes | `errRow \in 0..N0`, `aheadErr2`, `L1FlushForError`, `ErrorOrder` |
| Early stop (`LIMIT` / `ROWNUM` / interrupt) | Yes | `EarlyStop` at any `phase = "run"` state followed by `Restart` |
| Cached plan re-execution | Yes | `MaxExec = 2`, `Restart` resets `slot1` and all batch fields (`ResetExecState`) |
| OOM / allocation failure (`realloc` in `scan_index_nl_batch_collect` / `qexec_nl_batch_add`) | Static + runtime | Non-value error (`!qexec_is_value_error`), immediately propagates `S_ERROR` without mutating `*oids`/`*alloc` or deferring |
| Buffer pool cold vs warm / page eviction | Yes | Per-row nondeterministic `kind0[r] \in {"idle", "warm", "cold"}` |
| MVCC lock / `FOR UPDATE` / visibility change mid-scan | Static | `scan_ok` / `qexec_nl_batch_arm` gates out `for_update` and `mvcc_select_lock_needed`; `batch->pass` is strictly a subset of `!scan_index_nl_batch_ok()` |
| Subquery batch (`sq != NULL`) | Static / scoped | `qexec_execute_scan` L14905 routes `sq != NULL` or `!sq_armed` to `qexec_execute_scan_batch`; `slot1 = "row_plain"` requires `dptr_list == NULL || (sq_armed && sq == NULL)`; modeled in prior PR #8627 `BatchMemoCode` |
| Signal / user interrupt | Yes | Covered by `EarlyStop` (`!qexec_is_value_error` -> immediate stop + `qexec_nl_batch_free`) |
| Crash / restart recovery | N/A | Read-only query execution state in session memory; no persistent on-disk format |
| Vacuum / concurrent DML | N/A | Batch holds copied `DB_VALUE` outer rows and reads heap via snapshot-checked OIDs in the row path; no cross-statement persistence |

## Mutants

| Mutant cfg | Claim killed | Expected violation | Fault injected |
|---|---|---|---|
| `NlBatchRowpath.mutant-plain-skip-error-defer.cfg` | C1 | `ErrorOrder` | Skips `qexec_nl_batch_error_ahead` when `plain1 = TRUE` |
| `NlBatchRowpath.mutant-no-passes-on.cfg` | C2 | `PlainSafe` | Omits `qexec_nl_batch_passes_on` clearing `plain1` |
| `NlBatchRowpath.mutant-slot-when-below.cfg` | C3 | `SlotSafe` | Replaces `slot1` with `"row_plain"` even when `on2 = TRUE` |
| `NlBatchRowpath.mutant-hold-idle.cfg` | C4 | `NoWastedIdleHold` | Holds `idle` row when `n1 = 0` |
| `NlBatchRowpath.mutant-grow-target-warm.cfg` | C4 | `WarmTargetReset` | Skips `rowTarget1` reset on warm/sparse batch |
| `NlBatchRowpath.mutant-no-clear-nextscan.cfg` | C5 | `HeldFastSafe` | Omits clearing `nextScanOn1` on held fast-path `S_END` |
| `NlBatchRowpath.mutant-keep-on-restart.cfg` | C5 | `HeldFastSafe` | Preserves stale batch/slot state across cached plan re-execution |

## Witnesses

- `NlBatchRowpath.witness-plain-run.cfg` (`NotPlainRun`)
- `NlBatchRowpath.witness-plain-drain.cfg` (`NotPlainDrain`)
- `NlBatchRowpath.witness-plain-nonspan.cfg` (`NotPlainNonSpan`)
- `NlBatchRowpath.witness-plain-err-defer.cfg` (`NotPlainErrDefer`)
- `NlBatchRowpath.witness-slot-plain.cfg` (`NotSlotPlain`)
- `NlBatchRowpath.witness-idle-backoff.cfg` (`NotIdleBackoff`)
- `NlBatchRowpath.witness-held-fast.cfg` (`NotHeldFast`)
- `NlBatchRowpath.witness-second-exec.cfg` (`NotSecondExec`)

## Trace validation

Recorded on an add-only instrumented optdebug build (`git diff | grep -E '^-[^-]'` empty, `cubrid-tla` P78) of exact PR #8808 HEAD `bcf9cd63ed6d473d19f0eaf0094f27ec7308c657` (`libcubrid.so.11.5` sha256 `95c9e77f4f0139d8244dc6793ac205faf93ca26b15b7d621859d0af743f66db0`), CS mode on claimed port `1709` (`data_buffer_size=512M`):

- Accepted witnesses (`NlBatchRowpathTrace.tla`):
  - `NlBatchRowpathTrace.witness-trace-slot-plain.cfg` (`RunSlotPlain`, 40 events): `Arm(on=1, pass=1)` -> `SlotPlain` -> 37x `RowPlainCall` -> `BatchFree`.
  - `NlBatchRowpathTrace.witness-trace-memo-idle.cfg` (`RunMemoIdle`, 96 events): `BatchHold` -> `BatchReplay` -> `BatchEnd` (warm reset `target=8`, `backoff=64`) -> `PlainArm` -> 63x `PlainStep` -> `PlainExit` -> 8x `IdlePass` (`idle=1..7`, then `idle=0 skip=128 backoff=128 target=8`) -> `PlainArm(skip=128)` -> 10x `PlainStep` -> `BatchFree`.
  - `NlBatchRowpathTrace.witness-trace-held-fast.cfg` (`RunHeldFast`, 15 events): 2-level `span=1` chain (`Arm` L1 & L2, `BatchHold`, `BatchReplay`, `BatchEnd`, `PassesOn(drain=1)`, `BatchFree`).
  - `NlBatchRowpathTrace.witness-trace-err-defer.cfg` (`RunErrDefer`, 794 events): 2-level `span=1` chain exercising `HeldFastHit` (650), `HeldFastEnd` (46), `PlainArm` (2), `PlainStep` (66), `PlainExit` (1), `PassesOn(was_plain=1, drain=1)`, `ErrorAhead(below_rows=1)`, and drain `BatchReplay`/`BatchEnd`/`BatchFree`.
- Rejected corrupted runs (re-numbered `seq` per P85):
  - `NlBatchRowpathTrace.reject-slot-below.cfg` (`BadSlotBelow`): `SlotPlain` attempted on a batching scan (`pass=0`).
  - `NlBatchRowpathTrace.reject-no-passes-on.cfg` (`BadNoPassesOn`): `PassesOn` dropped before `ErrorAhead` while `plain[1] = TRUE`.
  - `NlBatchRowpathTrace.reject-warm-target.cfg` (`BadWarmTarget`): warm `BatchEnd` fails to reset `target` from `16` to `8`.

## Dead expressions

All lines flagged by TLC `-coverage` under `Mutant = "none"` are mutant-only fault-injection branches or `N0 = 4` horizon effects:

- `NlBatchRowpath.tla:229`, `NlBatchRowpath.tla:230`: `plainSkipBug` fault branch in `L2EmitNext`, reachable only under `mutant-no-passes-on`.
- `NlBatchRowpath.tla:296`, `NlBatchRowpath.tla:297`, `NlBatchRowpath.tla:298`: `slotBug` fault branch in `L2BatchAdd`, reachable only under `mutant-slot-when-below`.
- `NlBatchRowpath.tla:331`, `NlBatchRowpath.tla:332`: `plainSkipBug` fault branch in `L2ReplayAdvance` (`i2 < n2`), reachable only under `mutant-no-passes-on`.
- `NlBatchRowpath.tla:345`, `NlBatchRowpath.tla:346`: `plainSkipBug` fault branch in `L2ReplayAdvance` (end of batch), reachable only under `mutant-no-passes-on`.
- `NlBatchRowpath.tla:445`, `NlBatchRowpath.tla:446`: `plain1` exit when `skip1 = 0` in `L1NextOuter`; unreached at `N0 = 4` (`FirstRows=2 + FirstBackoff=2 = 4`), covered by `scale-1` (`N0 = 5`) and live traces `RunMemoIdle` / `RunErrDefer`.
- `NlBatchRowpath.tla:566`, `NlBatchRowpath.tla:567`: `slotBug` fault branch in `RootEnd`, reachable only under `mutant-slot-when-below`.
- `NlBatchRowpath.tla:595`, `NlBatchRowpath.tla:596`, `NlBatchRowpath.tla:597`: `keep_on_restart` fault branch in `Restart`, reachable only under `mutant-keep-on-restart`.

## Result record

- Run command: `tools/tla/tla-check /home/cubrid/dev/workspace/.claude/review/PR-8808/tla/nl-batch-rowpath`
- Run dir: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/nl-batch-rowpath-20261128-012919-3045047`
- Toolchain: `/nix/store/mcnrlar201f0kiwhaz2d8pfxhbl6h3zb-tla-tools` (TLC 2.18, Apalache 0.62.4)
- Spec sha256:
  - `NlBatchRowpath.tla`: `c8db7e4854b6ed2e977a2cf373266c0875fd94e7e6c5c640b5abe4054b780099`
  - `NlBatchRowpathTrace.tla`: `c8cd50f4cc253699264e053fc660a43f16c97358eac2a808c924c0850411d4f9`
  - `NlBatchRowpathTraceData.tla`: `c2eb6cde14ca85f6d2628e2570f41088c271bea0de915fc40e336fee04601ce2`
- Summary: 25/25 cfgs PASS — `NlBatchRowpath` (238,696 / 170,960 distinct states, depth 50, 12s), `scale-1` (1,041,580 / 745,652 distinct states, depth 60, 49s), `apalache-indinv` (PASS, 34s), 7/7 mutants PASS, 8/8 witnesses PASS, 4/4 live trace witnesses PASS (40 + 96 + 15 + 794 events), 3/3 corrupted trace rejects PASS.
- Final line: `RESULT: OK`
