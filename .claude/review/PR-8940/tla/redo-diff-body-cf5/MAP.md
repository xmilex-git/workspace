# RedoDiffBody (cf5) — heap update redo XORed body to body (PR #8940, CBRD-28349, round 6)

Engine PR CUBRID/cubrid#8940, head `cf5fdeec8e` (merge-base `9506a1b8e2`); its tree equals round 1's
`9f22d395f8` (`compare 9f22d395f8...cf5fdeec8e`: no file). Derived from round 2's model
(`../redo-diff-body/`, head `bd0b9feeb2`) by removing the word-count selector: the writer XORs the
redo image of a heap update with the undo image body to body whenever the two record headers
differ in length (`log_diff_can_align_recdes_body`), and marks the redo length with
`LOG_DIFF_BODY_ALIGNED_LEN_FLAG` (0x40000000); every reader of a diff undoredo record picks the
inverse by that flag. The log is the state the writer and the readers share: recovery (a later
process, serial or parallel redo), HA applylogdb (another process on the slave) and CDC/flashback
(a server thread) read records the writing transaction appended.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | Every reader (recovery, HA, CDC) rebuilds the exact redo image the writer was given, for records of the new binary and for records the old binary wrote before an upgrade (mixed-format log). | equivalence | JIRA AC3 "장애 뒤 복구, HA 복제, 이전 버전 읽기의 결과가 바뀌지 않음"; PR "같은 함수를 한 번 더 적용하면 원래 redo가 나옵니다", "이 PR 이전에 쓰인 로그에는 플래그가 없으므로 지금처럼 log_diff로 읽습니다", "새 바이너리는 이전 로그를 그대로 읽습니다" |
| C2a | The new binary aligns exactly the updates whose rcvindex is RVHF_UPDATE or RVHF_UPDATE_NOTIFY_VACUUM, whose two images are home records (REC_HOME, REC_NEWHOME) and whose headers differ in length. | safety | PR "쓰는 쪽" bullet 1 at `cf5fdeec8e` ("... 두 헤더 길이가 다를 때만 적용합니다"); "헤더 길이가 다르면 헤더만 빼고 본문끼리 XOR합니다" |
| C2b | A record the new binary does not align is stored byte for byte as the old binary stores it (same redo bytes, same length flags). | equivalence | PR "헤더 길이가 같으면 지금과 같은 log_diff를 씁니다. 이 경우 로그 내용은 바뀌지 않습니다"; "로그 레코드 구조체와 레코드 타입, rcvindex는 바꾸지 않았습니다" |
| C3 | An eligible update whose body keeps its length stores no more nonzero redo bytes than the body-to-body XOR, so the body bytes it did not change are zero (work the change saves; base mutant redoes it). | safety (cost) | JIRA AC1 "vacuum이 정리한 행에서 100바이트 컬럼 하나를 같은 길이로 update할 때 행당 로그가 줄어듦"; JIRA Implementation 1 |
| C4 | An old binary never reads a record of the new binary in the modeled behaviors (the binary only moves old -> new); a downgrade is checked at runtime, not modeled. | environment | PR "이전 바이너리는 새 플래그를 모릅니다 ... LOG FATAL ERROR로 기동을 거부" |
| C6 | In an update whose header length changes, the header shift is gone: every body unit the update kept at the same distance from the body start is stored as zero, so the redo no longer stays the whole record. | safety (cost) | JIRA AC2 as amended 2026-12-10, first sentence: "레코드 헤더 길이가 달라지는 update(vacuum 뒤 8 → 24바이트, insert 뒤 16 → 24바이트)에서 헤더 밀림이 제거되어 redo가 레코드 전체로 남지 않음" |
| (C5, dropped) | An update stores no more redo than the old binary stored for the same images. | — | JIRA AC2 before 2026-12-10 "가변 길이 컬럼의 길이가 바뀌는 update에서 행당 로그가 늘지 않음"; the amended AC2's second sentence puts it out of scope ("가변 길이 컬럼의 길이 변화로 생기는 밀림은 이 이슈의 범위가 아님"), and the PR body lists the growth as a known limit ("알려진 한계: 헤더 증가와 컬럼 감소가 상쇄되는 경우"). Kept as `witness-known-limit-growth` (the head breaks it on `P4`), not as a claim. The source changed by the issue author, not by the review. |

One model byte stands for one 8-byte word of the image, the unit `log_diff_count_words` counts
(the record header of 8/16/24/32 bytes is 1..4 model bytes), and nonzero units stand for the LZ4
size: the XOR turns unchanged words into zeros and LZ4 compresses runs of zeros away. Which bytes
of a word differ is below the model; the size against develop is measured at runtime (the log
append position per row, review reports r5 and r6).

The stored size (`Stored`) counts every redo header unit (type, flags, header) an encoding leaves
un-XORed as nonzero, whatever code the model gives it: all of them for a body-to-body XOR (`NZH`),
those past the end of the undo image for `log_diff` (`NZL`). The first real word of a record holds
the record type, the representation id and the MVCC flags, a header word is never zero, and the
code counts these units as left "whatever they hold". Review session judgment (P41), round 2 (kept): with plain
nonzero units `Shrinks` (C3) failed only on `P8`, where the redo's raw type and flag were coded 0;
no real header has a zero word.

## Refinement map (model -> code, head cf5fdeec8e)

| Model | Code | One step because |
|---|---|---|
| `Write` (computes nothing; `Enc`, `Al`, `Zipped`, `B30` are its outputs) | `log_append.cpp: prior_lsa_gen_undoredo_record_from_crumbs`: copies the crumbs into `log_append_get_data_ptr`, `log_diff_can_align_recdes_body` / `log_diff_recdes_body` or `log_diff`, `log_zip` twice, `MAKE_DIFF_BODY_ALIGNED_ZIP_LEN` | runs on the writer thread's private buffers (`log_append_get_zip_undo/redo (thread_p)`, `log_append_get_data_ptr (thread_p)`) before the node enters the prior list under `prior_lsa_mutex`; nothing another thread reads is touched until the node is linked |
| `Al(x)` | `rcvindex == RVHF_UPDATE \|\| RVHF_UPDATE_NOTIFY_VACUUM` and `log_diff_can_align_recdes_body` (both offsets valid and different) | pure function of the two images |
| `BodyOff` | `log_compress.c: log_recdes_image_body_offset` (length, `REC_HOME`/`REC_NEWHOME`, `OR_HEADER_SIZE` of an aligned copy) | pure function |
| `BodyDiff`, `LogDiff` | `log_diff_recdes_body`, `log_diff` | pure functions, in place on the redo buffer |
| `Zipped(x)` | `is_redo_zip = log_zip (...)` with `log_zip`'s `data_length <= LOG_ZIP_LEN_MAX` | pure function |
| `B30`, `FlagRead`, `LenOK` | `MAKE_ZIP_LEN`, `MAKE_DIFF_BODY_ALIGNED_ZIP_LEN`, `DIFF_BODY_ALIGNED_CHECK`, `GET_ZIP_LEN` in `log_compress.h` | macros |
| `Flush` | `logpb_flush_*` writes the prior list to log pages; one record per step | the PR does not touch it; durability order is the LSA order |
| `Crash` | `kill -9`: the prior list and the unflushed log buffer are lost; the model resets the lost slots of `log` to `NoRec`, since nothing of a lost record survives | process death |
| `Read("rcv", i)` | `log_recovery_redo.hpp: log_rv_get_log_rec_redo_data<LOG_REC_UNDOREDO>` -> `log_rv_get_unzip_log_data` (undo) -> `log_recovery.c: log_rv_get_unzip_and_diff_redo_log_data` (`DIFF_BODY_ALIGNED_CHECK (rcv->length)` with the raw rlength from `log_rv_get_log_rec_redo_length`) | the serial redo and every parallel redo task decode into their own `log_rv_redo_context` buffers (`m_undo_zip`, `m_redo_zip`); records are independent, so any order |
| `Read("ha", i)` | `log_applier.c: la_get_log_data` / `la_get_next_update_log` -> `la_get_undoredo_diff` -> `la_get_zipped_data` (`DIFF_BODY_ALIGNED_CHECK (temp_length)`) | applylogdb is one thread; `la_Info.undo_unzip_ptr` / `redo_unzip_ptr` are its own |
| `Read("cdc", i)` | `log_manager.c: cdc_get_recdes` RVHF_UPDATE_NOTIFY_VACUUM and RVHF_UPDATE branches (`cdc_get_undo_record` -> `log_get_undo_record_from_data` rebuilds the logged undo image byte for byte) | the CDC or flashback thread decodes into `log_append_get_zip_redo (thread_p)` |
| `UndoRead` | `la_get_zipped_data`: `undo_data = undo_unzip_data->log_data` when `is_undo_zip` | the line the PR moved out of the zip branch |
| `Upgrade` | the server restarts on the new binary before recovery (`Mutant = "downgrade"` also lets it go back to the old binary) | environment |
| `Restart`, `Done` | recovery ends; the run ends | |
| `bad`, `seen`, `ooo`, `lost`, `upgraded` | ghosts | |

Callers of the entry points (code-index at head): `log_diff` 5 sites, all changed by the PR
(`prior_lsa_gen_undoredo_record_from_crumbs`, `la_get_zipped_data`, `cdc_get_recdes` x2,
`log_rv_get_unzip_and_diff_redo_log_data`); `log_rv_get_unzip_and_diff_redo_log_data` 7 sites
(`log_rv_redo_record`, `log_rv_get_log_rec_redo_data` x6, only the undoredo one passes undo);
every other reader of a stored length uses `GET_ZIP_LEN` (13 sites: `log_recovery.c` analysis and
skip, `log_manager.c` dump and undo readers, `vacuum.c`, `log_applier.c`), which strips both flags.

## Properties

| Name | Kind | Claim |
|---|---|---|
| `TypeOK` | invariant | — |
| `NoBadRcv`, `NoBadHa`, `NoBadCdc` | invariant | C1 |
| `AlignedIffEligible` | invariant | C2a |
| `FormatUnchanged` | invariant | C2b |
| `Shrinks` | invariant | C3 |
| `NoHeaderShift` | invariant | C6 |
| `NoDowngradeRead` | invariant | C4 |
| `NoGrowth` | witness only (`witness-known-limit-growth`, expected violated) | former C5, out of scope |
| `IndInv` | inductive invariant | C1, C2a, C2b, C3, C4, C6 |

## Fault model

| Fault | Modeled as |
|---|---|
| error return | not applicable: `log_diff_recdes_body` returns false only on an image it cannot place, which the writer excluded with `log_diff_can_align_recdes_body` on the same bytes; `BodyDiff` returns the redo unchanged there |
| interrupt / query cancel | not applicable: no loop checks an interrupt between the XOR and the append |
| lock timeout, deadlock | not applicable: no lock is requested in the mapped code |
| conditional latch failure | not applicable: no page latch in the mapped code |
| OOM | not modeled: `log_zip` / `log_unzip` failures existed before the PR and lead to the raw path or `logpb_fatal_error`, unchanged |
| crash / kill -9 | `Crash` at any point while the server is up; volatile records lost; recovery reads every durable record |
| spurious wakeup | not applicable |
| concurrent DML | `Write` interleaves with every reader at any point |
| vacuum | the header length classes vacuum produces (8 bytes) are image inputs (`P1`, `P4`, the canonical pairs) |
| checkpoint, page flush | `Flush` one record at a time; a checkpoint only moves the redo start, which the any-order recovery read covers |
| HA log apply | `Read("ha", i)` at any time on durable records, the slave on the master's binary |
| nested statement | not applicable |
| upgrade (old binary wrote the log) | `Init` may start on the old binary; `Upgrade` before recovery |
| downgrade (old binary reads a new log) | not modeled: the old binary's reaction depends on LZ4 on an over-long input; checked at runtime |
| data of 2^30 bytes or more | `HugeData = TRUE` cfgs only; assumption A1 below |

Assumption A1: no undo or redo data of one log record reaches 2^30 bytes. Under it the PR's
`LOG_ZIP_LEN_MAX` never fires and `GET_ZIP_LEN` stripping bit 30 never changes a length. Without
it (`witness-huge-raw-ha`) the HA reader's unconditional `GET_ZIP_LEN` on a raw rlength misreads
the length; develop's `GET_ZIP_LEN` stripped only bit 31.

## Pairs

`SmallPairs` P1..P11 (spec comments): every decision class (eligible same body, one byte, header
shrink, NEWHOME, empty body, equal header length, relocation, home -> relocation, header longer
than the image, too short for the flags) and P4, the front of the body shrinking by the header
growth. `table-all-pairs` checks every pair of 119 images (C1, C2a, C2b, C3) with one record; `Next`
tests `nw < MaxRecs` before it enumerates the pairs, or TLC enumerates all 14,161 pairs in
every state to find `Write` disabled (the first record run timed out at 3,600 s with 1.13 M
distinct states).
`CanonPairs` (one pair per class of type and flag) serve the trace.

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-base-writer` | the new binary writes like develop (`log_diff` only) | `Shrinks` | C3 (fail-before of the JIRA defect) |
| `mutant-base-writer-shift` | the same | `NoHeaderShift` | C6 (fail-before of the amended AC2) |
| `mutant-no-hdr-len-check` | `log_diff_can_align_recdes_body` without the different-lengths test (aligns updates that keep the header length) | `AlignedIffEligible` | C2a ("헤더 길이가 다를 때만") |
| `mutant-rcv-ignores-flag` | recovery reads the flag but uses `log_diff` | `NoBadRcv` | C1 |
| `mutant-ha-ignores-flag` | HA uses `log_diff` | `NoBadHa` | C1 |
| `mutant-cdc-ignores-flag` | CDC uses `log_diff` | `NoBadCdc` | C1 |
| `mutant-ha-undo-stale` | `la_get_zipped_data` keeps the zipped undo bytes when `is_undo_zip` | `NoBadHa` | C1 |
| `mutant-xor-header` | the redo header is XORed with the undo bytes too (all pairs, kept from round 2) | `NoBadRcv` | C1 (why the header stays as it is) |
| `mutant-no-type-check` | `REC_HOME`/`REC_NEWHOME` check removed (all pairs, kept from round 2) | `AlignedIffEligible` | C2a |
| `mutant-no-rcv-check` | aligned for any rcvindex | `AlignedIffEligible` | C2a |
| `mutant-no-zip-len-max` | `log_zip` without `LOG_ZIP_LEN_MAX` (with `HugeData`) | `NoBadRcv` | C1 under not-A1 |
| `mutant-downgrade` | the server restarts on the old binary after the new one wrote | `NoDowngradeRead` | C4 (the old binary then reads a new record) |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-aligned-read-by-all` | one aligned record decoded by recovery, HA and CDC |
| `witness-mixed-recovered` | after an upgrade, recovery decodes an old-format and an aligned record |
| `witness-out-of-order` | recovery decodes a later record before an earlier one (parallel redo) |
| `witness-crash-lost` | a crash drops a volatile record |
| `witness-smaller` | a record smaller than develop's |
| `witness-known-limit-growth` | an aligned record storing more units than develop's (`P4`: the front of the body shrinks by the header growth; the PR's known limit, out of the amended AC2) |
| `witness-huge-raw-ha` | with data of 2^30 bytes or more, HA misreads a raw length (assumption A1 needed) |

## Known limit (out of scope)

`witness-known-limit-growth` reaches `P4`: the header grows by one unit and the first body unit
shrinks by one, so `log_diff` lines up every later unit while the body-to-body XOR shifts them.
At runtime this is the PR body's "알려진 한계" and review rounds 1-5's shapes (release, 2,000 rows,
per row develop -> cf5fdeec8e: `f9 = substr(f9, 1, 84)` 1,313 -> 2,130, W1 776 -> 865, Z1 471 -> 656;
`r5-evidence/cf5-out`). The amended AC2 excludes it, so it is no finding against AC2 (review r6).

## Trace validation

Instrumented build: worktree `~/dev/cubrid-worktree/PR-8940-tla` at `cf5fdeec8e` plus round 1's
patch (`.claude/review/PR-8940/r1-evidence/tla-instrumentation.patch`, 161 added lines, applied
clean: the tree equals `9f22d395f8`), optdebug install `~/optdebug/CUBRID-PR8940-tla`
(`libcubrid.so.11.5` sha256 `92ff2138`). Events go to `$CUBRID_TLA_TRACE` (set only for
`cub_server`), `seq` = `CLOCK_MONOTONIC` ns read in the step:

| Event | Emitted in | Fields |
|---|---|---|
| `W` | `prior_lsa_gen_undoredo_record_from_crumbs`, after `log_zip` of the redo, in the both-lengths-reach-the-minimum branch | rcvindex class, type and header class of undo and redo, `al`, `zip`, `uzip`, FNV-30 hash of the undo (`idu`) and of the original redo (`rh`), nonzero bytes stored (`nz`) and by `log_diff` (`nzo`) |
| `R p=rcv` | `log_rv_get_unzip_and_diff_redo_log_data`, after the diff | `idu`, flag read, hash of the decoded redo (`dh`) |
| `R p=cdc` | `cdc_get_recdes`, both branches, after the diff | same |
| `R p=ha` | `la_get_zipped_data`, after the diff | same (no run: needs a two-node HA) |

The trace spec checks each `W` against the head's decision (`SelOK`: aligned iff the update is
eligible; develop's writer aligns none) and maps it to the canonical pair of its classes.

Probe (`.claude/review/PR-8940/r6-evidence/trace_run.sh`, conf with `supplemental_log=1`,
`auto_restart_server=no`, port claim `pr8940ot`): 5 rows of 10 `VARCHAR(200)` of 100 characters;
insert, two updates (16 -> 24, 24 -> 24), vacuum, update (8 -> 24), vacuum,
`f9 = substr(f9, 1, 84)` (8 -> 24, the known-limit shape), `cubrid flashback` over both, vacuum,
two committed updates, two uncommitted updates in flight, `kill -9`, restart. Run1: flashback 10
statements, recovered rows equal, events W 45 (21 aligned: 15 of 8 -> 24, 6 of 16 -> 24), R rcv 10,
R cdc 10.

| cfg | Run | Expectation | Result |
|---|---|---|---|
| `RedoDiffBodyTrace.witness-trace-run1` | `traces/run1.log` | accepted | accepted |
| `reject-dh` | run1 with the first aligned recovery read's `dh` + 1 | refused | refused |
| `reject-al` | run1 with the first CDC read's flag flipped | refused | refused |
| `reject-order` | run1 with the first CDC read moved before its `W` (new `seq`) | refused | refused |
| `reject-sel` | run1 with the first aligned `W` logged as `log_diff` | refused | refused |

Not reached by a run: `R p=ha` (no HA pair on this host; the model's `Read("ha", i)` and the
HA mutants stand for it; the author ran a two-node HA, PR body), `Upgrade` (round 1 ran it
untraced on the same code: develop 9506a1b8e2 wrote and crashed, the head recovered, rows equal,
`r1-evidence/mixed.out`), `Done`.

## Code mutants (P90)

Each guard ran as an env-gated code mutant (`CUBRID_TLA_MUTANT`) in the instrumented build over
the probe (`r6-evidence/out/run-*.out`).

| Code mutant | Run result | Trace | Model |
|---|---|---|---|
| `base_writer` (develop's writer) | rows equal, flashback 10 | `witness-trace-mut-base-writer` with `Mutant = "base_writer"` accepted, `reject-mut-base-writer` with `"none"` refused | `mutant-base-writer` violates `Shrinks`, `mutant-base-writer-shift` `NoHeaderShift` |
| `rcv_ignores_flag` | rows equal; the aligned recovery decodes give a wrong redo hash (uncommitted records, undo restored the rows) | `witness-trace-mut-rcv-ignores-flag` accepted, `reject-mut-rcv-ignores-flag` refused | `mutant-rcv-ignores-flag` violates `NoBadRcv` |
| `cdc_ignores_flag` | `cubrid flashback` prints 0 of 10 statements (2 CDC reads, then the CDC thread stops) | `witness-trace-mut-cdc-ignores-flag` accepted, `reject-mut-cdc-ignores-flag` refused | `mutant-cdc-ignores-flag` violates `NoBadCdc` |
| `no_rcv_check`, `no_type_check`, `no_hdr_len_check`, `no_len_check` | round 1 on the same code: rows equal (`r1-evidence/mut_runs.out`) | — | `AlignedIffEligible` x3 (`no_len_check` guards an input the heap never logs) |
| `ha_ignores_flag`, `ha_undo_stale`, `no_zip_len_max`, `xor_header` | model only (no HA pair; inputs of 2^30 bytes) | — | `NoBadHa`, `NoBadHa`, `NoBadRcv`, `NoBadRcv` |

## Dead expressions

None: the record run lists no dead-expression line for any pass cfg.

## Bounds and limits

- TLC: `RedoDiffBody.cfg` SmallPairs (11 pairs), MaxRecs 2, MaxCrash 1, both rcvindex classes,
  zip / undo zip / no zip; `scale-3` core pairs (P1, P4), MaxRecs 3, MaxCrash 2;
  `table-all-pairs` every pair of the 119 images up to 6 units, MaxRecs 1 (decision table).
- Apalache: `RedoDiffBodyInd.apalache-indinv` with the log drawn from the core pairs' records,
  MaxRecs 2, MaxCrash over every natural.
- The model abstracts LZ4 as "zip accepted or not" and its size as the count of nonzero units
  (one unit = one 8-byte word) before LZ4; the size against develop is a runtime measurement.
- Not modeled: the downgrade (checked at runtime in round 1 on the same code), log data of 2^30
  bytes or more outside the `HugeData` cfgs (assumption A1), page-level redo idempotence (unchanged by the PR).

## Result

Record run 2026-12-11 (round 6, head `cf5fdeec8e`), `tools/tla/tla-check --workers 8 --heap 12g .claude/review/PR-8940/tla/redo-diff-body-cf5`,
run dir `.git_ignored_dir/scratch/tla/redo-diff-body-cf5-20261211-111833-3249418` (deleted after the run), out `.claude/review/PR-8940/r6-tla-record.out`:

```
RESULT: OK
```

| cfg | states (generated/distinct) | depth |
|---|---|---|
| `RedoDiffBody` (main) | 18,595,688 / 4,459,898 | 16 |
| `scale-3` | 156,350,746 / 24,401,330 | 22 |
| `table-all-pairs` | 18,525,028 / 7,467,146 | 10 |
| 12 mutants | each violated its expected property | — |
| 8 witnesses (incl. `witness-known-limit-growth`) | each reached | — |
| trace: `witness-trace-run1` + 3 `witness-trace-mut-*` | accepted | 102..103 |
| trace: `reject-dh/al/order/sel` + 3 `reject-mut-*` | refused | 9..103 |
| `RedoDiffBodyInd.apalache-indinv` | Apalache pass, 2,801 s | 1 step |

TLAPS: 요청 없음 (P48).

spec sha256 (record run):

```
283650ae6c07dba4cd6cc61408a44b309a875066e7822fdb35ce3ce4ab15481b  RedoDiffBody.tla
1ee268fe30581c6466cebb30926144915ac473989c3281052c502a317ed77ffb  RedoDiffBodyInd.tla
fdb6e785b2d4d1386af67d377c75da5f826b223fb2cef9d4c2fcc4caf6bfd052  RedoDiffBodyTrace.tla
61506bb0f05daacd554c1aa53aa62c2aff3eec2f7571bc89cbea2eceb7f17f4a  RedoDiffBodyTraceData.tla
```
