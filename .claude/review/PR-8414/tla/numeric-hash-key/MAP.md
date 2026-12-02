# NumericHashKey — PR 8414 (CBRD-27798) hash of a NUMERIC key pair, head e604c3c69

Code: PR head `e604c3c69c35775d59ec819a93689938928016a0` (merge-base develop `98b892cf4`):
`src/parser/xasl_generation.c` (`pt_hash_key_domain`, `pt_decide_hash_list_keys`), `src/query/query_hash_scan.c`
(`qdata_hash_scan_has_float_numeric_key`, `qdata_hash_scan_key_float_numeric`,
`qdata_hash_scan_float_numeric_value`, `qdata_hash_scan_float_numeric_set_digits`), `src/query/scan_manager.c`
(`scan_open_list_scan`, `scan_build_hash_list_scan`, `scan_hash_probe_next`), `src/query/query_hash_join.c`
(`hjoin_fetch_key`), `src/query/stream_to_xasl.c` (`stx_build_hashjoin_proc`),
`src/optimizer/rewriter/query_rewrite_select.c` (the removed CONNECT BY guard), and the unchanged
`mht_get_hash_number` / `float_numeric_normalize_for_hash`. The decisions are in the plan and in the scan's own
`hash_list_scan`; a hash reads one value. No state is shared between threads (parallel hash join workers each call
`hjoin_fetch_key` on their own key).

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A hash list scan hashes two NUMERIC key values that compare equal alike, whatever their scale and form (fixed or floating), so it returns the rows `NO_HASH_LIST_SCAN` returns | equivalence | JIRA CBRD-27798 Expected Result; JIRA comment 2026-11-11 items 1-2; PR body TO-BE |
| C2 | A scan without a floating NUMERIC key pair hashes by `qdata_hash_scan_key` as before: no value goes through the normalized hash | safety (cost ghost `norm`) | JIRA comment 2026-11-11 item 4 and 성능 기준; PR body ("부동 키가 없는 스캔은 develop 과 같은 `qdata_hash_scan_key ()`") |
| C3 | A hash join hashes a floating key read as it is from the digits the value has, so a value of a negative scale that came with a fixed NUMERIC's precision meets its equal | equivalence | PR body Purpose ("해시 조인도 음수 scale 의 부동 키에서"), AS-IS last row; JIRA comment "함께 확인" |
| C4 | Every NUMERIC key pair is hashed: two fixed NUMERICs past 38 digits together and a CONNECT BY NUMERIC PRIOR pair use the hash list scan | safety | JIRA comment item 3; PR body Implementation and 스펙 변화 |

A1 (environment): a key of a fixed NUMERIC domain holds fixed values of that scale (PR body: UNION ALL, CASE,
recursive CTE and NVL shapes checked). A2 (environment): a hash join reads a floating key through the list column's
floating domain, so its values are floating (`mutant-env-hj-fixed-value` shows C3 needs it; PR body "찾지 못했습니다").

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `DecideStep`, `Decide`, `Common` (hls) | `pt_decide_hash_list_keys` -> `pt_hash_key_domain` -> `domain_resolve_hash_key`; two NUMERICs whose common domain is floating get `*common = NULL` (no conversion); else `pt_set_operand_conversion` rewrites the regu's domain to the common one | client side, one plan |
| `Decide` (hj) | `domain_decide_hash_join_key`, unpacked by `stx_build_hashjoin_proc` (`converters`, `float_numeric_as_is`) | |
| `OpenStep`, `FloatKey` | `scan_open_list_scan`: `hlsid.float_numeric_key = qdata_hash_scan_has_float_numeric_key (build, probe)` over the regu domains; `stx_build_hashjoin_proc` sets `float_numeric_as_is` per input | the scan's own field, written once before the build |
| `Build`, `Probe`, `SideHash` (hls) | `scan_build_hash_list_scan`, `scan_hash_probe_next`: `qdata_hash_scan_key_float_numeric` when the flag is set, else `qdata_hash_scan_key` | one value, one thread |
| `FloatKeyHash`, `AsFloat`, `SetDigits` | `qdata_hash_scan_float_numeric_value`: copy, `FIXED_TO_FLOAT_NUMERIC`, `qdata_hash_scan_float_numeric_set_digits`, `mht_get_hash_number` | |
| `Mht`, `Strip` | `mht_get_hash_number` NUMERIC case, `float_numeric_normalize_for_hash` (unchanged) | |
| `SideHash` (hj), `KeyValue` | `hjoin_fetch_key`: a converted key (`DB_HJOIN_NUMERIC_PRECISION_DEFERRED` for a fixed value of a negative scale), a key read as it is, then the new loop over floating keys when `float_numeric_as_is`; `qdata_hash_scan_key` at `hjoin_build`, `hjoin_inner_probe`, `hjoin_outer_probe`, `hjoin_split_qlist` and the parallel tasks | |
| `Finished` | the next row | |
| `ValsOf` float domain, hls: fixed values | `PRIOR` key of CONNECT BY (the removed `qo_hq_fixed_numeric_key` comment: "its values keep the form of its operand") | |

Functions of the diff: `pt_hash_key_domain` (`Decide`), `qdata_hash_scan_is_float_numeric_key` /
`qdata_hash_scan_has_float_numeric_key` (`FloatKey`), `qdata_hash_scan_float_numeric_set_digits` (`SetDigits`),
`qdata_hash_scan_float_numeric_value` (`FloatKeyHash`), `qdata_hash_scan_key_float_numeric` (`SideHash`),
`scan_open_list_scan` (`OpenStep`), `scan_build_hash_list_scan` / `scan_hash_probe_next` (`Build` / `Probe`),
`hjoin_fetch_key` (`SideHash` hj), `stx_build_hashjoin_proc` (`OpenStep` hj), `qo_hq_is_unsafe_hash_key` (C4: the
guard's removal sends the pair to `Decide`). Callers of `hjoin_fetch_key` (14 sites, 8 functions, code-index): all
hash the key it returns; `hjoin_prehash_append` hashes the written value instead and refuses a floating NUMERIC
column (`hjoin_prehash_value_ok`), and the runtime filter takes integer and date keys only (`hjoin_rtf_type_ok`).

## Fault model

| Fault | Modeled as |
|---|---|
| error return | not modeled: `fetch_peek_dbval` / `hjoin_fetch_key` errors end the scan before a hash; the new code adds no error return |
| stale precision of a floating value | `FloatVals` with `p = FixP` at a negative scale |
| fixed value in a floating key | `ValsOf` (hls); `env-hj-fixed-value` (hj, A2) |
| multi-key scan | not modeled per key: `qdata_hash_scan_key_float_numeric` walks the key lists in step with the values (`val_count` is the lists' length, `check_hash_list_scan`); measured by the two-key runs of the report |
| HASH_FILE / HYBRID method | not modeled: `qdata_hash_scan_key_finish` is applied to both paths alike |
| interrupt, lock, latch, OOM, crash, spurious wakeup, DML, vacuum, checkpoint, HA, nested statement | not applicable: no lock, page or allocation in the changed code (`DB_VALUE floating` is a stack copy; a NUMERIC holds its digits inline) |
| concurrent threads | not applicable: `hlsid` belongs to one scan; a parallel hash join worker hashes its own `key` |

## Properties

`HashAgree` (C1, C3), `PlainCost` (C2), `Hashed` (C4), `IndInv` (those, `TypeOK` and the stage conjuncts).

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base: DOUBLE for a floating pair, no digit count in a hash join | `HashAgree` | C1, C3 |
| `mutant-merge-base-unhashed` | merge-base: two fixed NUMERICs past 38 digits not hashed | `Hashed` | C4 |
| `mutant-no-fixed-to-float` | no `FIXED_TO_FLOAT_NUMERIC` | `HashAgree` | C1 |
| `mutant-no-set-digits` | no `qdata_hash_scan_float_numeric_set_digits` in the scan | `HashAgree` | C1 |
| `mutant-no-two-fixed` | `qdata_hash_scan_is_float_numeric_key` without its two-fixed-scales clause | `HashAgree` | C1 |
| `mutant-probe-plain` | the probe site left on `qdata_hash_scan_key` | `HashAgree` | C1 |
| `mutant-always-float` | every scan on `qdata_hash_scan_key_float_numeric` | `PlainCost` | C2 |
| `mutant-hj-no-digits` | no digit count in `hjoin_fetch_key` | `HashAgree` | C3 |
| `mutant-env-hj-fixed-value` | A2 off | `HashAgree` | C3 |

## Witnesses

`witness-mixed-forms` (a floating key with a fixed and a floating value of two scales), `witness-stale-precision`,
`witness-unfit-fixed-pair`, `witness-hj-as-is-float`, `witness-plain-scan`, `witness-int-converted`.

## Dead expressions

None reported by the main cfg: the mutant arms of `Decide`, `FloatKey`, `FloatKeyHash` and `SideHash` are single
expressions whose guard is evaluated in every cfg; `DblHash` is reached in `mutant-merge-base` only.

## Bounds

Main: coefficients {0, 1, 10, 15, 100, 150, 1000, 1500}, scales -2..2, MaxP = 4 (for 40), FixP = 3 (for 38),
ExactMax = 99 (for 2^53). Scale: 12 coefficients, scales -3..2, MaxP = 5. Apalache: the main constants (`CInit`; the
constants are sets and digit counts, none left open). One key pair, one value per side; signs are left out (a NUMERIC
keeps its sign apart from its digits, and equal values have one sign); `Strip` covers scales up to 2.

## Trace validation

Instrumented build: `e604c3c69` + `TLATRACE` (scratch worktree `pr8414-instr`, additions only), optdebug,
`libcubridsa.so.11.5` sha256 `38f9de2c...21c16381`, `csql -S`. The logs' `h=` values get an `x` prefix (a 32-bit
hash does not fit TLC's integers) and the data module `EXTENDS Integers`.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-hls` | 7 scans, 142 events: NUMERIC(38,2) x NUMERIC, NUMERIC x NUMERIC(38,-5), NUMERIC(38,0) x CAST (NUMERIC(38,-5) AS NUMERIC), NUMERIC(38,0) x NUMERIC(38,2), BIGINT x NUMERIC + 0, NUMERIC(38,2) x NUMERIC(38,2) (plain), BIGINT x NUMERIC(38,0) (plain) | accepted |
| `witness-trace-connect-by` | CONNECT BY PRIOR NUMERIC(38,-5) = NUMERIC(20,0): fixed values in the floating PRIOR key, a NULL key | accepted |
| `witness-trace-hash-join` | 3 hash joins with a floating key read as it is, values of scale -5 with precision 38 | accepted |
| `reject-stale-precision` | CONNECT BY run, the digits of 15e5 left at 38 | refused |
| `reject-equal-values-apart` | hls run, 7.00 given another hash than 7 | refused |
| `reject-open-flag` | hls run, the first scan's flag off | refused |
| `reject-hj-stale-precision` | hash join run, the digits of 15e5 left at 38 | refused |

`Decide` is reached by the traces only through its result (the key domains logged at open). Not reached by a run: a
DOUBLE key (merge-base only).

## Counterexamples

None from the correct variant.

## Findings

None from the model. (The CTP failure of `cbrd_27505` on the head is an answer file the TC PR did not update, C4's
plan change; report Findings.)

## Result

- 2026-11-17, `tools/tla/tla-check .claude/review/PR-8414/tla/numeric-hash-key` -> `RESULT: OK` (25 cfgs).
- main 18,612 generated / 15,510 distinct, depth 5; scale 51,624 / 43,020; Apalache IndInv inductive at the main
  constants; 9 mutants rejected; 6 witnesses reached.
- Trace: 3 runs accepted, 4 corrupted runs refused, on e604c3c69 + TLATRACE, optdebug SA.
- TLAPS 요청 없음.
