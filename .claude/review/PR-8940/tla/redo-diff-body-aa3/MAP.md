# RedoDiffBody (aa3) — heap update redo XORed body to body, no flag (PR #8940, CBRD-28349, round 7)

Engine PR CUBRID/cubrid#8940, head `aa3126f3ab` (merge-base `9506a1b8e2`), one commit on round 6's
`cf5fdeec8e`. Derived from round 6's model (`../redo-diff-body-cf5/`). `log_diff` now takes the
recovery index: for `RVHF_UPDATE` / `RVHF_UPDATE_NOTIFY_VACUUM` whose undo image is a home record
(`REC_HOME`, `REC_NEWHOME`) it keeps the redo's record type and header and XORs the bodies from
their first bytes, whatever the two header lengths; when the redo image is not a home record it
returns false and the writer logs the record without a diff; every other record is XORed from
byte 0 as before. `LOG_DIFF_BODY_ALIGNED_LEN_FLAG`, `LOG_ZIP_LEN_MAX` and `log_diff_recdes_body`
are gone, and so is any marker of the format: the readers (recovery, serial or parallel redo; HA
applylogdb; CDC and flashback) call the same `log_diff` with the record's rcvindex and undo image.
The log is the state the writer and the readers share.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | Every reader (recovery, HA, CDC) rebuilds the exact redo image the writer was given. | equivalence | JIRA AC3 "장애 뒤 복구, HA 복제, 이전 버전 읽기의 결과가 바뀌지 않음"; PR "같은 호출을 결과에 한 번 더 적용하면 원래 redo가 나오므로, 쓰기와 읽기에 같은 함수를 씁니다" |
| C2a | The head XORs body to body exactly the heap updates (RVHF_UPDATE, RVHF_UPDATE_NOTIFY_VACUUM) whose two images are home records. | safety | PR 규칙 bullet 1 |
| C2b | Every other record is stored as develop stores it. | equivalence | PR 규칙 bullet 2 "그 밖에는 지금처럼 0번 바이트부터 XOR합니다"; "로그 레코드 구조체, 레코드 타입, rcvindex, 압축 길이 형식은 바꾸지 않았습니다" |
| C2c | A heap update from a home undo to a redo that is not a home record is logged without a diff, so in a diff record whose undo is a home record the redo is one too. | safety | PR "undo가 홈 레코드인데 redo가 홈 레코드가 아니면 ... log_diff가 거절하고, 쓰는 쪽은 diff 없이 압축만 합니다" |
| C3 | An eligible update (header length changes) whose body keeps its length stores no more nonzero units than the body-to-body XOR. | safety (cost) | JIRA AC1 |
| C6 | In an update whose header length changes, every body unit kept at the same distance from the body start is stored as zero. | safety (cost) | JIRA AC2 (amended 2026-12-10), first sentence |
| (mixed versions) | A log one build wrote, recovered or read by another build. | — | Out of scope, not modeled: CUBRID upgrades in lockstep and the change is not released (user decision via orchestrator, 2026-12-11); the PR's 호환성 says the same. The model has one build; `Old(x)` is only develop's writer as the size and format reference (C2b, known limits). |
| (growth) | An update stores no more than develop. | — | Out of AC2 (second sentence); `witness-known-limit-growth` (P4) and `witness-known-limit-same-header-growth` (P3: the redo header of a same-header update is no longer XORed, PR Remarks "+8바이트") |

One model byte stands for one 8-byte word of the image; nonzero units stand for the LZ4 size. The
stored size counts the redo header units an encoding leaves raw as nonzero (`NZH`, `NZL`, `NZR`),
review session judgment (P41) kept from round 2.

## Refinement map (model -> code, head aa3126f3ab)

| Model | Code | One step because |
|---|---|---|
| `Write` (`Enc`, `Al`, `Diffed`, `IsDiff`, `Stored` are its outputs) | `log_append.cpp: prior_lsa_gen_undoredo_record_from_crumbs`: copies the crumbs, `is_diffed = log_diff (rcvindex, ...)`, `log_zip` twice, `is_diff = is_redo_zip && is_diffed`, `MAKE_ZIP_LEN` | runs on the writer thread's private buffers before the node enters the prior list under `prior_lsa_mutex` |
| `HomeUpd`, `DiffOK`, `DiffImg` | `log_compress.c: log_diff` (rcvindex test, `log_recdes_image_body_offset` of undo, then of redo; `return false` when the redo has none) | pure function, in place on the redo buffer |
| `BodyOff`, `TrueOff` | `log_recdes_image_body_offset` (length, `REC_HOME`/`REC_NEWHOME`, `OR_HEADER_SIZE` of an aligned copy) | pure function |
| `x.zip` | `is_redo_zip` (both lengths reach `log_Zip_min_size_to_compress`, LZ4 shrank the redo) | pure function |
| `Flush` | `logpb_flush_*`, one record per step | not touched by the PR |
| `Crash` | `kill -9`: prior list and unflushed log buffer lost | process death |
| `Read("rcv", i)` | `log_recovery_redo.hpp: log_rv_get_log_rec_redo_data<LOG_REC_UNDOREDO>` passes `record_info.m_logrec.data.rcvindex` -> `log_recovery.c: log_rv_get_unzip_and_diff_redo_log_data` -> `log_diff` | serial redo and every parallel redo task decode into their own `log_rv_redo_context` buffers; any order |
| `Read("ha", i)` | `log_applier.c: la_get_log_data` / `la_get_next_update_log` keep `diff_rcvindex = undoredo->data.rcvindex` -> `la_get_zipped_data` -> `log_diff` | applylogdb is one thread |
| `Read("cdc", i)` | `log_manager.c: cdc_get_recdes`, RVHF_UPDATE_NOTIFY_VACUUM and RVHF_UPDATE branches -> `log_diff (rcvindex, ...)` | the CDC or flashback thread decodes into its own buffer |
| `UndoRead` | `la_get_zipped_data`: the unzipped undo when `is_undo_zip` | |
| `Restart`, `Done`; `bad`, `seen`, `ooo`, `lost`, `upgraded` | recovery ends, run ends; ghosts | |

Callers (code-index at head): `log_diff` 6 sites in 4 functions (writer, `la_get_zipped_data` x2,
`cdc_get_recdes` x2, `log_rv_get_unzip_and_diff_redo_log_data`); `log_rv_get_unzip_and_diff_redo_log_data`
7 sites, only the undoredo one passes undo and rcvindex (`log_rv_redo_record` passes
`RV_NOT_DEFINED` with no undo). Every reader of a diff record (`LOG_IS_DIFF_UNDOREDO_TYPE`:
`log_recovery_redo.hpp:474`, `log_manager.c` CDC x2, `log_applier.c` x2) is one of these.

## Properties

| Name | Kind | Claim |
|---|---|---|
| `TypeOK` | invariant | — |
| `NoBadRcv`, `NoBadHa`, `NoBadCdc` | invariant | C1 |
| `AlignedIffHomeUpdate` | invariant | C2a |
| `FormatUnchanged` | invariant | C2b |
| `RefusedIsRaw` | invariant | C2c |
| `Shrinks` | invariant | C3 |
| `NoHeaderShift` | invariant | C6 |
| `OneBinary` | invariant | environment (one build, lockstep upgrade) |
| `NoGrowth`, `NoGrowthSameHeader` | witnesses only (expected violated) | known limits |
| `IndInv` | inductive invariant | C1, C2a, C2b, C2c, C3, C6 |

## Fault model

| Fault | Modeled as |
|---|---|
| error return | `log_diff` returns false (C2c): `DiffOK`; the writer logs the raw redo |
| interrupt, lock timeout, deadlock, latch failure, spurious wakeup, nested statement | not applicable: none in the mapped code |
| OOM | not modeled: `log_zip` / `log_unzip` failures unchanged by the PR |
| crash / kill -9 | `Crash` at any point while up; volatile records lost; recovery reads every durable record |
| concurrent DML | `Write` interleaves with every reader |
| vacuum | header classes vacuum produces (8 bytes) are image inputs |
| checkpoint, page flush | `Flush` one record at a time; any-order recovery |
| HA log apply | `Read("ha", i)` at any time |
| upgrade or downgrade across this change | out of scope (lockstep upgrade, unreleased change): not modeled |
| data of 2^30 bytes or more | not applicable any more: the PR removed the bit-30 flag; `GET_ZIP_LEN` strips bit 31 only, as develop |

## Pairs

`SmallPairs` P1..P14 (spec comments): P1..P11 from round 6, P12 home -> an image shorter than its
header (refused), P13 newhome -> another type (refused), P14 a long non-home undo (kills
`mutant-no-type-check` on C2b; at runtime a non-home heap update image is an OID or a short
forward record below `log_Zip_min_size_to_compress`, so no run reaches it). `AllImgs` now has
types 0..3 (`table-all-pairs`, MaxRecs 1). `CanonPairs` serve the trace.

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-base-writer` | the head writes like develop (from byte 0), readers are the head's | `NoBadRcv` | C1 (writer and readers must agree without a flag) |
| `mutant-base-writer-shift` | the same | `NoHeaderShift` | C6 (fail-before of the JIRA defect) |
| `mutant-base-writer-shrinks` | the same | `Shrinks` | C3 (fail-before of JIRA AC1) |
| `mutant-no-rcv-check` | the writer passes RVHF_UPDATE for every record | `NoBadRcv` | C1 (readers pass the real index) |
| `mutant-no-rcv-check-format` | the same | `FormatUnchanged` | C2b |
| `mutant-no-type-check` | `REC_HOME`/`REC_NEWHOME` test removed | `FormatUnchanged` | C2b (P14) |
| `mutant-no-len-check` | the image-length test removed | `AlignedIffHomeUpdate` | C2a |
| `mutant-xor-header` | the redo header XORed too | `NoBadRcv` | C1 |
| `mutant-no-refuse` | `log_diff` XORs from byte 0 instead of refusing a non-home redo | `RefusedIsRaw` | C2c |
| `mutant-no-diffed-guard` | the writer ignores `is_diffed` | `RefusedIsRaw` | C2c |
| `mutant-rcv-no-rcvindex` | recovery passes `RV_NOT_DEFINED` | `NoBadRcv` | C1 |
| `mutant-ha-no-rcvindex` | HA passes `RV_NOT_DEFINED` | `NoBadHa` | C1 |
| `mutant-cdc-no-rcvindex` | CDC passes `RV_NOT_DEFINED` | `NoBadCdc` | C1 |
| `mutant-ha-undo-stale` | `la_get_zipped_data` keeps the zipped undo bytes | `NoBadHa` | C1 |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-aligned-read-by-all` | one body-XORed record decoded by recovery, HA and CDC |
| `witness-same-header-aligned-read` | a same-header update (new in this head) body-XORed and decoded by recovery and CDC |
| `witness-refused-read` | a refused record (home -> not home) read raw by recovery and HA |
| `witness-out-of-order` | recovery decodes a later record first (parallel redo) |
| `witness-crash-lost` | a crash drops a volatile record |
| `witness-smaller` | a record smaller than develop's |
| `witness-known-limit-growth` | P4 stores more than develop (out of AC2) |
| `witness-known-limit-same-header-growth` | P3 stores more than develop by its raw header units |

## Trace validation

Instrumented build: worktree `~/dev/cubrid-worktree/PR-8940-tla` at `aa3126f3ab` plus the review's
patch (`.claude/review/PR-8940/r7-evidence/tla-instrumentation-aa3.patch`), optdebug install
`~/optdebug/CUBRID-PR8940-tla` (`libcubrid.so` sha256 `768d4298`). Events go to `$CUBRID_TLA_TRACE`
(set only for `cub_server`), `seq` = `CLOCK_MONOTONIC` ns.

| Event | Emitted in | Fields |
|---|---|---|
| `W` | `prior_lsa_gen_undoredo_record_from_crumbs`, after `is_diff` is set | rcvindex class, type and header class of undo and redo, `al` (body XOR taken), `df` (`is_diff`), `zip`, `uzip`, FNV-30 hash of the undo (`idu`) and the original redo (`rh`), nonzero bytes stored (`nz`) and by develop's XOR (`nzo`) |
| `R p=rcv` | `log_rv_get_unzip_and_diff_redo_log_data`, around `log_diff` | rcvindex class passed (`rc`), `idu`, `al` (body XOR taken), hash of the decoded redo (`dh`) |
| `R p=cdc` | `cdc_get_recdes`, both branches | same |
| `R p=ha` | `la_get_zipped_data`, both branches | same (no run: needs a two-node HA) |

Probe `r7-evidence/smoke/trace_run.sh` (5 rows of 10 `VARCHAR(200)`; insert, two updates 16 -> 24 and
24 -> 24, vacuum, update 8 -> 24, vacuum, `f9 = substr(f9, 1, 84)`, `cubrid flashback` over both,
vacuum, two committed updates, two uncommitted updates in flight, `kill -9`, restart). Run1: flashback
10 statements, recovered rows equal, W 45 (44 body-XORed: 3 of 8 -> 8, 15 of 8 -> 24, 6 of 16 -> 24,
20 of 24 -> 24; 1 RVHF_UPDATE whose undo is not a home record, XORed from byte 0 as develop), R rcv 10,
R cdc 10, all body-XORed.

| cfg | Run | Expectation |
|---|---|---|
| `witness-trace-run1` | `traces/run1.log` | accepted |
| `reject-dh` | run1, first body-XORed recovery read's `dh` + 1 | refused |
| `reject-al` | run1, first CDC read's `al` flipped | refused |
| `reject-rc` | run1, first recovery read's `rc` flipped | refused |
| `reject-sel` | run1, first body-XORed `W` logged as from byte 0 | refused |
| `reject-df` | run1, first body-XORed `W` logged as not a diff record | refused |
| `reject-order` | run1, first CDC read moved before its `W` | refused |

Not reached by a run: `R p=ha`, a refused
record (no home -> non-home update of a long record in the probe), `Done`.

## Code mutants (P90)

| Code mutant | Run result | Trace | Model |
|---|---|---|---|
| `base_writer` (writer XORs from byte 0, readers the head's) | recovered rows differ in 5 lines, flashback 5 of 10 | `witness-trace-mut-base-writer` (`Mutant = "base_writer"`) accepted, `reject-mut-base-writer` (`"none"`) refused | `mutant-base-writer` `NoBadRcv`, `-shift` `NoHeaderShift`, `-shrinks` `Shrinks` |
| `rcv_no_rcvindex` (recovery passes `RV_NOT_DEFINED`) | recovered rows differ in 5 lines | `witness-trace-mut-rcv-no-rcvindex` accepted, `reject-mut-rcv-no-rcvindex` refused | `mutant-rcv-no-rcvindex` `NoBadRcv` |
| `cdc_no_rcvindex` (CDC passes `RV_NOT_DEFINED`) | `cubrid flashback` prints 0 of 10 statements | `witness-trace-mut-cdc-no-rcvindex` accepted, `reject-mut-cdc-no-rcvindex` refused | `mutant-cdc-no-rcvindex` `NoBadCdc` |
| `no_refuse` | rows equal, flashback 10, events as run1 (the probe has no refused record) | — | `mutant-no-refuse` `RefusedIsRaw` |
| `no_rcv_check`, `no_type_check`, `no_len_check`, `no_diffed_guard`, `ha_*`, `xor_header` | model only | — | see Mutants |

## Dead expressions

None: record run 2 (2026-12-11) lists no dead-expression line for any pass cfg once the mixed-version `Upgrade` left the model.

## Bounds and limits

- TLC: `RedoDiffBody.cfg` SmallPairs (14), MaxRecs 2, MaxCrash 1, one build; `scale-3` core pairs
  (P1, P4), MaxRecs 3, MaxCrash 2; `table-all-pairs` every pair of the images up to 6 units, MaxRecs 1.
- Apalache: `RedoDiffBodyInd.apalache-indinv`, core pairs, MaxRecs 2, MaxCrash over every natural.
- LZ4 abstracted as "zip accepted or not"; size as nonzero units; size against develop is runtime.

## Result

중단(head 교체). Record run 2 (2026-12-11, run dir `.git_ignored_dir/scratch/tla/redo-diff-body-aa3-20261211-153732-938590`): TLC 38 cfgs PASS (main 6,505,188 / 1,533,929 d15; scale-3 26,927,240 / 4,176,885 d23; table-all-pairs 7,471,772 / 2,947,037 d9; every mutant, witness and trace cfg as expected), `RedoDiffBodyInd.apalache-indinv` FAIL on typing (`TyCode` tuple or sequence), RESULT: FAILED (1) (out `.claude/review/PR-8940/r7-evidence/out/tla-record-run2-apafail.out`). The annotation was added; record run 3 was stopped after 38 TLC PASS without the Apalache result when the head moved to `2a4cf4117f` (orchestrator). The model continues as `../redo-diff-body-2a4/`.
