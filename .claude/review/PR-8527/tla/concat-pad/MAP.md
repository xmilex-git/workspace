# ConcatPad — PR 8527 (CBRD-28108) FLOAT/DOUBLE -> CHAR(n) pad and qstr_concatenate allocation, head eac51e65a

Code: PR head `eac51e65ac497fa2407546b2c4fe3acf4e44f88d` (merge-base develop `8e6c51784`):
`src/object/object_domain_convert.cpp` (`tp_value_convert_float_to_char`, `tp_value_convert_double_to_char`,
`tp_make_char_conversion`, the removed `tp_ftoa_char` / `tp_dtoa_char`), `src/query/string_opfunc.c`
(`qstr_concatenate`, its one caller `db_string_concatenate`). One value, one thread: no shared state.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | A FLOAT/DOUBLE cast to CHAR(n) is the value a NUMERIC cast gets: n characters, padded with the codeset's pad character; a number longer than n is DOMAIN_OVERFLOW | equivalence | JIRA Expected Result ("NUMERIC 이나 INT 를 CAST 한 값과 같은 결과"); JIRA 수정 1; PR body Implementation 1 |
| C2 | `qstr_concatenate` writes no byte past what it allocated, for any fixed operand padded or not and any pad size | safety | JIRA 수정 2 ("공백을 채우지 않은 CHAR 를 만드는 다른 경로 ... 넘치지 않는다"); PR body Implementation 3, 4 (EUC-KR) |
| C3 | The result's recorded size is the bytes written | safety | JIRA 수정 2 table (수정 후 할당 = 쓰는 양 = 11); Actual Result ('1.5 ' with size 4) |
| C4 | The fix counts no string again (`intl_char_size` over the operands, removed by CBRD-24850) | safety (cost ghost `scans`) | JIRA ("CBRD-24850 이 개선한 성능 ... 회귀되지 않는 것도 이 이슈의 범위"); PR body Implementation 3 |

A1 (environment): another producer may hand `qstr_concatenate` a fixed string that lacks pad characters (PR body:
B-tree separator keys). The model lets `src = "env"` produce any valid fixed string; `witness-unpaddedfromenv`
shows it reaches Concat, `mutant-no-missing-pad` shows C2 depends on the allocation fix for it.

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `Convert` (`FloatConv`) | `tp_value_convert_{float,double}_to_char`: `tp_?toa_buffer`, the precision check, `tp_make_char_conversion` -> `db_char_string_coerce` | one value, local buffers |
| `NumericConv`, `Padded` | `tp_make_char_conversion` (the NUMERIC and MONETARY converters use it) | |
| `Convert` (`src = "env"`) | A1 | |
| `Concat` (`CatOf`) | `qstr_concatenate`: `sN_logical_length`, `missing_pad_size`, `*result_size`, `db_private_alloc (*result_size + 1)`, the two memcpy and two `qstr_pad_string`, both branches | one call, one thread |
| `Logical`, `Missing` | `QSTR_IS_PADDED_LENGTH`; `QSTR_VALUE_PRECISION` gives a floating-precision value its length (`db_string_concatenate`) | |
| `BaseSize` | merge-base `if (sN_size == 0) sN_size = sN_logical_length` | |
| `out.scans` | `intl_char_size` calls of the fixed branch (copy_length, cat_length) | |

Functions of the diff: `tp_value_convert_float_to_char`, `tp_value_convert_double_to_char` (`Convert`),
`tp_ftoa_char` / `tp_dtoa_char` (removed, `base-conv` mutant), `qstr_concatenate` (`Concat`). Callers of
`qstr_concatenate`: `db_string_concatenate` only (code-index, 1 site). Truncation (`*result_length > QSTR_MAX_PRECISION`)
is not modeled: `*result_size > string_max_size_bytes` (default 1 MB) returns `ER_QPROC_STRING_SIZE_TOO_BIG` first.

## Fault model

| Fault | Modeled as |
|---|---|
| error return | `tp_?toa_buffer` OOM -> DOMAIN_ERROR, `db_char_string_coerce` failure -> DOMAIN_INCOMPATIBLE: not modeled, both leave no value; `db_private_alloc` failure in `qstr_concatenate` goes to `mem_error` before any write |
| overflow | `NumericConv` / `FloatConv` overflow arm (`witness-overflow`) |
| unpadded fixed operand | A1, `src = "env"` |
| multibyte codeset | `ps` in {1, 2} (EUC-KR pad 2 bytes), non-pad characters of 1 or 2 bytes |
| interrupt, lock, latch, crash, spurious wakeup, DML, vacuum, checkpoint, HA, nested statement, concurrency | not applicable: no page, lock or shared state in the changed code |

## Properties

`NoOverrun` (C2), `SizeExact` (C3), `PadEquiv` (C1), `NoRecount` (C4), `IndInv` (those, `TypeOK` and the stage
conjuncts `StageInit`, `StageConv`, `StageB`, `StageCast`).

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base: unpadded cast, allocation of the bytes received | `NoOverrun` | C2 |
| `mutant-merge-base-pad` | merge-base | `PadEquiv` | C1 |
| `mutant-no-missing-pad` | head conversion, merge-base allocation | `NoOverrun` (A1 operand) | C2 |
| `mutant-base-conv` | merge-base conversion, head allocation | `PadEquiv` | C1 |
| `mutant-pad-as-one` | missing pad counted 1 byte a character | `NoOverrun` (ps = 2) | C2 |
| `mutant-no-overflow-check` | the precision check removed | `PadEquiv` | C1 |
| `mutant-pad-as-two` | missing pad reserved at 2 bytes whatever the codeset | `SizeExact` (ps = 1: unwritten bytes in the value) | C3 |
| `mutant-recount` | the operands counted again | `NoRecount` | C4 |

## Witnesses

`witness-unpaddedfromenv` (A1 operand reaches Concat), `witness-euckrpad` (ps = 2 with missing pads),
`witness-overflow`, `witness-varbranch` (one operand variable).

## Dead expressions

None: the mutant arms of `FloatConv` and `CatOf` are single expressions whose guards are evaluated in every cfg.

## Bounds

Main: MaxLen = 3 (precision, characters, digits 0..3), ps in {1, 2}, non-pad character width {1, 2}. Scale:
MaxLen = 4. Apalache: `CInit` (MaxLen = 3), one step from any IndInv state. Not modeled: truncation at
`QSTR_MAX_PRECISION` (fault table), BIT strings (`qstr_bit_concatenate`, unchanged).

## Trace validation

Instrumented build: `eac51e65a` + `TLATRACE` (scratch worktree `pr8527-tla`, additions only: a trace helper in
`object_domain_convert.cpp`, events after `tp_?toa_buffer` and at the end of both converters, after the last
`qstr_pad_string` of both `qstr_concatenate` branches), optdebug, `libcubrid.so.11.5` sha256 `37a8b1fbe7a46668...`,
`csql -S` on a utf8 DB.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-conv` | 27 events: DOUBLE/FLOAT cast to CHAR(10), CHAR(24), CHAR(5), CHAR(3) concatenated with `'|'`, `CONCAT`, a NUMERIC cast, a `charset euckr` cast (17 bytes, ps = 2), CHAR(2) overflow (st 2), a VARCHAR cast with a CHAR cast (variable branch) | accepted |
| `reject-small-alloc` | first concat's allocation set to the merge-base 4 bytes | refused |
| `reject-unpadded-conv` | first conversion logged as the merge-base value (3 characters, 3 bytes) | refused |
| `reject-no-overflow` | the CHAR(2) cast logged as compatible | refused |
| `reject-euckr-pad-as-one` | the euckr cast's 17 bytes logged as 10 | refused |

Not reached by a run: an unpadded fixed operand (A1) — no SQL path was found that hands one to
`qstr_concatenate` on the head (the PR body says the same); the model covers it.

## Counterexamples

None from the correct variant.

## Findings

None from the model.

## Result

- 2026-11-17, `tools/tla/tla-check .claude/review/PR-8527/tla/concat-pad` -> `RESULT: OK` (20 cfgs), run dir
  `.git_ignored_dir/scratch/tla/concat-pad-20261117-181212-3619358`.
- main 41,796 generated / 28,188 distinct, depth 3; scale (MaxLen 4) 192,720 / 129,360; Apalache IndInv inductive at
  MaxLen = 3; 8 mutants rejected; 4 witnesses reached.
- Trace: 1 run (27 events) accepted, 4 corrupted runs refused, on eac51e65a + TLATRACE, optdebug SA.
- spec sha256: `ConcatPad.tla` 6e04cad4...2244fba, `ConcatPadTrace.tla` d4b7ab2e...91d242817.
- TLAPS 요청 없음.
