# ScanKeyVals — PR 8641 (CBRD-28203), head 792ba31e2

Code: PR head `792ba31e246f1086b51f712d80790978bd0d9887` (merge-base develop `3f11aeb26`), `src/query/scan_manager.c`:
`scan_get_index_oidset` (first open at `curr_keyno == -1`, the end-of-keys clear, `exit_on_error`),
`eliminate_duplicated_keys` / `merge_key_ranges` (through `check_key_vals`), `scan_clear_index_key_vals` (new),
`scan_reset_scan_block` (non-grouped `S_INDX_SCAN`), `scan_end_scan`, `scan_switch_index_partition`,
`scan_next_index_scan` (`S_GO_BACKWARD`), `scan_start_scan`; `src/query/query_executor.c` (`qexec_init_next_partition`,
the MIN/MAX-only branch that sets `S_GO_BACKWARD`). State-shaped: one `INDX_SCAN_ID`, single owner (the thread running
the scan), so one step per call.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | No pass of the scan leaves a key buffer for the next pass to overwrite (the leak) | safety | JIRA Expected Result ("해제되지 않은 메모리가 남지 않음"), PR Purpose |
| C2 | When the scan ends every key buffer it made is freed | safety | JIRA Expected Result |
| C3 | No clear frees a slot the scan did not make (no double free; a pass read to its end clears nothing again) | safety | PR Implementation ("이중 해제 없음") |
| C4 | The shapes the PR lists (semi, anti, HASH partition inner, covering, NL + LIMIT, correlated subquery, MIN/MAX) leak nothing | safety | PR Remarks table |

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `Open` | `scan_get_index_oidset` at `curr_keyno == -1`: `db_make_null` of every key, `scan_regu_key_to_index_key` (a multi-column key owns a midxkey buffer), `check_key_vals` (a dropped key cleared, the tail nulled), `curr_keyno = 0` | single owner, one call |
| `Advance` | a key range read to `BTREE_END_OF_SCAN`, `curr_keyno++` | one call |
| `EndKeys` | `curr_keyno == key_cnt` at `end:`: every key cleared, `curr_keyno++` | same call |
| `Error` | `exit_on_error`: `curr_keyno = key_cnt`, then `end:` | same call |
| `Reset` | `scan_reset_scan_block` non-grouped: `scan_clear_index_key_vals` (head) then `curr_keyno = -1` | one call |
| `Switch` | `scan_switch_index_partition` when started: `scan_clear_index_key_vals` | one call |
| `End` | `scan_end_scan` `S_INDX_SCAN`: `scan_clear_index_key_vals` | one call |
| `Start` | `scan_start_scan` after `scan_end_scan` (`qexec_init_next_partition`, the next execution): `curr_keyno = -1` | one call |
| `GoBackward` | the MIN/MAX-only scan after its first row sets `S_GO_BACKWARD`; `scan_next_index_scan` sets `curr_keyno = -1` and reads again, nothing cleared; a covered scan has `key_limit_upper = 1` (`scan_open_index_scan`), which ends the keys at the first key | one call |

Functions of the diff: `scan_clear_index_key_vals` (`Reset`, `Switch`, `End`), `scan_reset_scan_block` (`Reset`),
`scan_switch_index_partition` (`Switch`), `scan_end_scan` (`End`). Callers of `scan_reset_scan_block`:
`qexec_next_scan_block_iterations`, `qexec_open_row_partition`, `qexec_reset_sa_inner_scan_block`,
`qexec_init_next_partition` (all `Reset`). Every other `curr_keyno = -1` site: `scan_open_index_scan` (fresh scan,
`Init`), `scan_start_scan` (`Start`), `scan_switch_index_partition` after the clear (`Switch`), `scan_next_index_scan`
`S_GO_BACKWARD` (`GoBackward`), the ISS helpers `scan_get_next_iss_value` / `scan_restore_range_details` (index skip
scan: one key range, rebuilt per skip value; fault table).

## Fault model

| Fault | Modeled as |
|---|---|
| error return | `Error` (`exit_on_error` -> end-of-keys clear) |
| interrupt / query cancel | the scan ends through `End` (`qexec_clear_xasl`) |
| OOM in key making | `exit_on_error` path (`Error`) |
| lock timeout, latch, crash, DML, vacuum, checkpoint, HA, nested statement | not applicable: the key values are private to the scan's owner thread |
| early stop of a pass (semi/anti first match, LIMIT, a block with rows) | `Reset` / `End` at any `curr_keyno` |
| index skip scan | not modeled: one key range per skip value (`scan_get_next_iss_value` resets `curr_keyno` after it read the range) |

## Properties

`NoLeak` (C1, C4), `NoneOwnedAtEnd` (C2), `NoBadFree` (C3), `TailClear`, `IndInv`.

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base: `scan_reset_scan_block` clears no key | `NoLeak` | C1, C4 |
| `mutant-clear-current-only` | the reset clears only the key it stopped on | `NoLeak` | C1 |
| `mutant-no-lower-check` | the clear runs at `curr_keyno == -1` (a scan that never opened) | `NoBadFree` | C3 |
| `mutant-no-dedup-clear` | `check_key_vals` drops a key without clearing it | `NoLeak` | C1 (the PR's dedup claim) |
| `mutant-end-no-clear` | `scan_end_scan` without the clear | `NoneOwnedAtEnd` | C2 |

The upper half of the guard (`curr_keyno < key_cnt`) has no mutant: after `EndKeys` every value is already cleared
(`pr_clear_value` resets `need_clear`), so a second clear frees nothing; the guard only skips a loop of no-ops.

## Witnesses

`witness-stopped` (a pass reset before its last key), `witness-ended` (the scan ends).

## Dead expressions

- `ScanKeyVals.tla:105`, `ScanKeyVals.tla:107`, `ScanKeyVals.tla:108`: the `merge-base` and `clear-current-only`
  branches of `Reset`; mutant-only.
- `ScanKeyVals.tla:140`, `ScanKeyVals.tla:141`, `ScanKeyVals.tla:142`: `GoBackward` in the cfgs with `MinMax = FALSE`
  (the NL join shapes the PR fixes); it fires in `minmax-covered`, `minmax-noncovered` and `fix-clear-at-open`.

## Bounds

K = 3 key ranges, P = 4 passes (scale: K = 4, P = 5); owned subsets of every size; key_cnt after dedup 1..K.
Apalache: `CInit` K = 3, P = 4, one step from any IndInv state.

## Trace validation

Instrumented build: `792ba31e2` + `TLATRACE` (scratch worktree `pr8641-tla`, additions only, script
`.git_ignored_dir/scratch/batch1120/tla/instr8641.py` plus the id edit): `Make`, `Opened`, `EndKeys` in
`scan_get_index_oidset`, `Clear` in `scan_clear_index_key_vals`, `Reset` / `End` / `Switch` at their calls, each with
the scan id. optdebug, `libcubridsa.so` sha256 `7d9149b2d8d29958...` (after the incremental id edit the install was
rebuilt; `libcubrid.so` `d2e96aa7...` before it). SA mode (`csql -S`), one query per run, the TC's tables with
`x.id <= 40` (20 for the partition run). Logs split per scan id.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-semi-k3` | issue query 1 (IN, three key ranges), inner scan: 190 events | accepted |
| `witness-trace-exists-k3` / `-anti-k3` | EXISTS / NOT EXISTS, `a in (...)`: 136 events each | accepted |
| `witness-trace-part-k3` | EXISTS on the HASH partitioned inner: 274 events (End, Start per partition) | accepted |
| `witness-trace-limit-k3` | NL inner join stopped by LIMIT 5 | accepted |
| `witness-trace-minmax-k3` | covered MIN/MAX over `b in (1, 2, 3)` (GoBackward after EndKeys) | accepted |
| `witness-trace-semi-k1` / `-limit-k1` | the outer pk scans (one key) | accepted |
| `reject-leak` | the Make after a stopped pass reports the old buffers still owned (the merge-base run) | refused |
| `reject-unowned-clear` | a stopped pass's Clear reports nothing owned | refused |
| `reject-drop` | Opened reports an owned key above key_cnt | refused |

## Counterexamples

- H1 (hole, runtime-confirmed, pre-existing): `minmax-noncovered` fails `NoLeak`. A MIN/MAX-only scan the index does
  not cover has no `key_limit_upper = 1`, so its first call stops on the first key with rows; the executor then sets
  `S_GO_BACKWARD` and `scan_next_index_scan` sets `curr_keyno = -1` without clearing the keys, and the next open
  overwrites them. Runtime (CS optdebug, CTP container, fresh server): `select min(y.b), max(y.b) from k14y y where
  y.b in (1, 2, 3) and y.d >= 0` on the TC's tables aborts the server on the resource tracker with 12 values tracked at
  `object_primitive.c:9798` (`pr_midxkey_add_elements` midxkey buffers), on the head `792ba31e2` and on the merge-base
  `3f11aeb26` alike. The PR does not change this path; its body lists MIN/MAX among the shapes with no leak (C4).
  Candidate fix `fix-clear-at-open` (the first open clears the keys it is about to overwrite, so every caller that
  resets `curr_keyno` is covered) passes.
- Model errors during modeling: `End` was terminal while `qexec_init_next_partition` restarts the scan (`Start`
  added); the MIN/MAX backward read was missing (`GoBackward` added). Both found by trace divergence.

## Findings

H1 against claim C4 (the PR body's MIN/MAX row): pre-existing on develop, not a regression of this PR.

## Result

- 2026-11-20, `tools/tla/tla-check .claude/review/PR-8641/tla/scan-key-vals` -> `RESULT: FAILED (1)`: the code cfg
  `minmax-noncovered` fails `NoLeak` (H1, a hole confirmed at runtime on the head and the merge-base, cubrid-tla P9);
  every other cfg passes (23: main, scale, 5 mutants rejected, 2 witnesses, `minmax-covered`, the candidate fix,
  8 trace runs accepted, 3 corrupted runs refused, Apalache IndInv). Run dir `.git_ignored_dir/scratch/tla/scan-key-vals-20261120-162007-3693585`.
- spec sha256: `ScanKeyVals.tla` 79b299392b7aebad; `ScanKeyValsTrace.tla` 9c95b1d51d59f04c; `ScanKeyValsTraceData.tla` 7425e33a598a53c3.
- TLAPS 요청 없음.
