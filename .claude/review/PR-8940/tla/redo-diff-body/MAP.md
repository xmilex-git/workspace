# RedoDiffBody — heap update redo XORed body to body (PR #8940, CBRD-28349)

Engine PR CUBRID/cubrid#8940, head `bd0b9feeb2` (merge-base `9506a1b8e2`; round 1 reviewed
`9f22d395f8`). The writer XORs the redo image of a heap update with the undo image body to body
when the two record headers differ in length and `log_diff_can_align_recdes_body` counts fewer
8-byte words left that way than by `log_diff` (a tie keeps `log_diff`; round 1 aligned on the
header lengths alone), and marks the redo length with `LOG_DIFF_BODY_ALIGNED_LEN_FLAG` (0x40000000); every
reader of a diff undoredo record picks the inverse by that flag. The log is the state the writer
and the readers share: recovery (a later process, serial or parallel redo), HA applylogdb (another
process on the slave) and CDC/flashback (a server thread) read records the writing transaction
appended.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | Every reader (recovery, HA, CDC) rebuilds the exact redo image the writer was given, for records of the new binary and for records the old binary wrote before an upgrade (mixed-format log). | equivalence | JIRA AC3 "장애 뒤 복구, HA 복제, 이전 버전 읽기의 결과가 바뀌지 않음"; PR "같은 함수를 한 번 더 적용하면 원래 redo가 나옵니다", "이 PR 이전에 쓰인 로그에는 플래그가 없으므로 지금처럼 log_diff로 읽습니다", "새 바이너리는 이전 로그를 그대로 읽습니다" |
| C2a | The new binary aligns exactly the updates whose rcvindex is RVHF_UPDATE or RVHF_UPDATE_NOTIFY_VACUUM, whose two images are home records (REC_HOME, REC_NEWHOME), whose headers differ in length, and for which body to body leaves fewer 8-byte units than `log_diff` (differing units plus the units it does not XOR); a tie keeps `log_diff`. | safety | PR "쓰는 쪽" bullets 1-2 at `bd0b9feeb2` ("0이 덜 남는 쪽", "8바이트 단위의 수를 세고, 본문끼리 맞춘 쪽이 더 적을 때만 ... 같으면 log_diff"); code comment of `log_diff_can_align_recdes_body` |
| C2b | A record the new binary does not align is stored byte for byte as the old binary stores it (same redo bytes, same length flags). | equivalence | PR "헤더 길이가 같으면 지금과 같은 log_diff를 씁니다. 이 경우 로그 내용은 바뀌지 않습니다"; "로그 레코드 구조체와 레코드 타입, rcvindex는 바꾸지 않았습니다" |
| C3 | An eligible update whose body keeps its length stores no more nonzero redo bytes than the body-to-body XOR, so the body bytes it did not change are zero (work the change saves; base mutant redoes it). | safety (cost) | JIRA AC1 "vacuum이 정리한 행에서 100바이트 컬럼 하나를 같은 길이로 update할 때 행당 로그가 줄어듦"; JIRA Implementation 1 |
| C4 | An old binary never reads a record of the new binary in the modeled behaviors (the binary only moves old -> new); a downgrade is checked at runtime, not modeled. | environment | PR "이전 바이너리는 새 플래그를 모릅니다 ... LOG FATAL ERROR로 기동을 거부" |
| C5 | An update stores no more redo than the old binary stored for the same images. In the model: no more nonzero units (8-byte words); at runtime: the LZ4 length per record and the log per row. | safety (cost) | JIRA AC2 "가변 길이 컬럼의 길이가 바뀌는 update에서 행당 로그가 늘지 않음"; PR at `bd0b9feeb2` "지금 커밋은 모든 경우에서 develop 이하입니다" |

One model byte stands for one 8-byte word of the image, the unit `log_diff_count_words` counts
(the record header of 8/16/24/32 bytes is 1..4 model bytes), and nonzero units stand for the LZ4
size: the XOR turns unchanged words into zeros and LZ4 compresses runs of zeros away. Which bytes
of a word differ is below the model, so C5 is checked twice: in the model on units, and at runtime
on the real LZ4 length of each record (instrumented build, `zl` against `zlo`) and the log append
position (`SHOW LOG HEADER` `Current_append`), see the review report.

The stored size (`Stored`) counts every redo header unit (type, flags, header) an encoding leaves
un-XORed as nonzero, whatever code the model gives it: all of them for a body-to-body XOR (`NZH`),
those past the end of the undo image for `log_diff` (`NZL`). The first real word of a record holds
the record type, the representation id and the MVCC flags, a header word is never zero, and the
code counts these units as left "whatever they hold". Review session judgment (P41), round 2: with
the head's selector and plain nonzero units, record run 1 failed `Shrinks` (C3) only on `P8` (the
header shrinks, the body keeps its length: `log_diff` 2 units against 0, the redo's raw type and
flag coded 0), and record run 2, with only the body-to-body side counted whole, failed `NoGrowth`
(C5) in `claim-ac2-all-pairs` only on a pair whose `log_diff` left two redo header units coded 0
past a 3-unit undo; no real header has a zero word.

## Refinement map (model -> code, head bd0b9feeb2)

| Model | Code | One step because |
|---|---|---|
| `Write` (computes nothing; `Enc`, `Al`, `Zipped`, `B30` are its outputs) | `log_append.cpp: prior_lsa_gen_undoredo_record_from_crumbs`: copies the crumbs into `log_append_get_data_ptr`, `log_diff_can_align_recdes_body` / `log_diff_recdes_body` or `log_diff`, `log_zip` twice, `MAKE_DIFF_BODY_ALIGNED_ZIP_LEN` | runs on the writer thread's private buffers (`log_append_get_zip_undo/redo (thread_p)`, `log_append_get_data_ptr (thread_p)`) before the node enters the prior list under `prior_lsa_mutex`; nothing another thread reads is touched until the node is linked |
| `Al(x)` | `rcvindex == RVHF_UPDATE \|\| RVHF_UPDATE_NOTIFY_VACUUM` and `log_diff_can_align_recdes_body` (offsets, then `left_body < left_first_byte`) | pure function of the two images |
| `DiffCount`, `LeftFirst`, `LeftBody` | `log_diff_count_words` (a differing 8-byte word, the bytes after the last whole word as one), `left_first_byte`, `left_body` with `(redo_length - size + 7) / 8` for the units a way does not XOR | pure functions; one model byte = one word |
| `Prefer` | the PR text's rule on the true offsets (C2a) | |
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
| `NoDowngradeRead` | invariant | C4 |
| `NoGrowth` | invariant (own cfgs `claim-ac2-no-growth`, `claim-ac2-all-pairs`) | C5 (on units) |
| `IndInv` | inductive invariant | C1, C2a, C2b, C3, C4 |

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
| `mutant-rcv-ignores-flag` | recovery reads the flag but uses `log_diff` | `NoBadRcv` | C1 |
| `mutant-ha-ignores-flag` | HA uses `log_diff` | `NoBadHa` | C1 |
| `mutant-cdc-ignores-flag` | CDC uses `log_diff` | `NoBadCdc` | C1 |
| `mutant-ha-undo-stale` | `la_get_zipped_data` keeps the zipped undo bytes when `is_undo_zip` | `NoBadHa` | C1 |
| `mutant-xor-header` | the redo header is XORed with the undo bytes too (all pairs: under the head's selector the only aligned pair of SmallPairs, `P1`, has undo flag 0, which the XOR leaves as it is) | `NoBadRcv` | C1 (why the header stays as it is) |
| `mutant-no-type-check` | `REC_HOME`/`REC_NEWHOME` check removed (all pairs: the selector keeps `log_diff` for SmallPairs' relocation pairs `P6`, `P7`) | `AlignedIffEligible` | C2a |
| `mutant-no-rcv-check` | aligned for any rcvindex | `AlignedIffEligible` | C2a |
| `mutant-no-zip-len-max` | `log_zip` without `LOG_ZIP_LEN_MAX` (with `HugeData`) | `NoBadRcv` | C1 under not-A1 |
| `mutant-downgrade` | the server restarts on the old binary after the new one wrote | `NoDowngradeRead` | C4 (the old binary then reads a new record) |
| `mutant-always-body` | round 1's writer (`9f22d395f8`): aligned on the header lengths alone | `NoGrowth` | C5 (P4: the front of the body shrinks by the header growth) |
| `mutant-tie-body` | `left_body <= left_first_byte`: a tie aligns | `AlignedIffEligible` | C2a ("같으면 log_diff") |
| `mutant-no-raw-count` | the record type and header the body-to-body XOR leaves are not counted in `left_body` (all pairs) | `NoGrowth` | C5 (why the raw units are counted) |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-aligned-read-by-all` | one aligned record decoded by recovery, HA and CDC |
| `witness-mixed-recovered` | after an upgrade, recovery decodes an old-format and an aligned record |
| `witness-out-of-order` | recovery decodes a later record before an earlier one (parallel redo) |
| `witness-crash-lost` | a crash drops a volatile record |
| `witness-smaller` | a record smaller than develop's |
| `witness-eligible-logdiff` | an eligible update the head writes by `log_diff` (the selector keeps develop's encoding) |
| `witness-huge-raw-ha` | with data of 2^30 bytes or more, HA misreads a raw length (assumption A1 needed) |

## Hole and candidate fix

| cfg | Expectation | Status |
|---|---|---|
| `claim-ac2-no-growth`, `claim-ac2-all-pairs` | pass | pass on the head (`bd0b9feeb2`): round 1's hole (`P4`, now `mutant-always-body`) is closed on units |
| `fix-min-candidate` | pass | round 1's candidate (fewer nonzero bytes, `Mutant = "fix_min"`), kept as the reference |

C5 below the model (bytes within a word) fails at runtime, review report Finding 1: the head
counts differing 8-byte words; LZ4 stores a word that differs in its last byte in about 4 bytes
and a word that differs in all 8 in more than 8, so a body-to-body XOR that leaves fewer but
dense words (a string misaligned by 16 bytes) is chosen over a `log_diff` that leaves more but
sparse words (BIGINT columns misaligned by two columns). Instrumented build, W1 (40 BIGINT,
250-character `z`, `a` cut from 20 to 4 characters, 2,000 rows): every record aligned with
`lb = 38 < lf = 47`, nonzero bytes 253 against 93, LZ4 length 293 against 210 on average; per
row 772 -> 865 bytes (release). The candidate fix counts nonzero bytes 8 at a time
(`.claude/review/PR-8940/r2-evidence/byte-count-variant.patch`): W1 775, every other W shape
equal to develop, round 1's shapes equal to the head. The model cannot show it: one model byte is
one word, and a smaller unit would need images past `MaxL = 8` (a raw header of 3 units outweighs
any body of the room left).

## Trace validation

Instrumented build: worktree `~/dev/cubrid-worktree/PR-8940-tla` at `bd0b9feeb2` plus round 1's
lines, the counts `lb`/`lf` and the LZ4 lengths of both encodings (251 added lines; one line
replaced: the offset check of `log_diff_can_align_recdes_body` gains the env-gated
`no_hdr_len_check`), optdebug install `~/optdebug/CUBRID-PR8940-tla` (`libcubrid.so.11.5` sha256
`3486d5ab`; patch `.claude/review/PR-8940/r2-evidence/tla-instrumentation-r2.patch`). Events go to
`$CUBRID_TLA_TRACE` (set only for `cub_server`), `seq` = `CLOCK_MONOTONIC` ns read in the step:

| Event | Emitted in | Fields |
|---|---|---|
| `W` | `prior_lsa_gen_undoredo_record_from_crumbs`, after `log_zip` of the redo, in the both-lengths-reach-the-minimum branch | rcvindex class, type and header class of undo and redo, `al`, `zip`, `uzip`, FNV-30 hash of the undo (`idu`) and of the original redo (`rh`), nonzero bytes stored (`nz`) and by `log_diff` (`nzo`), `left_body` (`lb`) and `left_first_byte` (`lf`) or -1 when not counted, stored redo length (`zl`), and the LZ4 length `log_diff` (`zlo`) and the body-to-body XOR (`zlb`) would store |
| `R p=rcv` | `log_rv_get_unzip_and_diff_redo_log_data`, after the diff | `idu`, flag read, hash of the decoded redo (`dh`) |
| `R p=cdc` | `cdc_get_recdes`, both branches, after the diff | same |
| `R p=ha` | `la_get_zipped_data`, after the diff | same (no run: needs a two-node HA) |

The trace spec checks each `W` against the logged counts (`SelOK`: an eligible update is counted
and aligned iff `lb < lf`; develop's and round 1's writers count nothing) and maps it to a
canonical pair of its classes whose `Al` matches the logged decision; an eligible class has two
canonical pairs (`Canon` body `<<1, 0>>` keeps `log_diff`, `CanonB` body `<<2, 3, 2, 3>>` aligns).

Probe (`.claude/review/PR-8940/r2-evidence/trace_run.sh`, conf with `supplemental_log=1`,
`auto_restart_server=no`): 5 rows of 10 `VARCHAR(200)` of 100 characters; insert, two updates
(16 -> 24, 24 -> 24), vacuum, update (8 -> 24), vacuum, `f9 = substr(f9, 1, 84)` (8 -> 24, round
1's C5 shape), `cubrid flashback` over both, vacuum, two committed updates, two uncommitted
updates in flight, `kill -9`, restart.

| cfg | Run | Expectation | Result |
|---|---|---|---|
| `RedoDiffBodyTrace.witness-trace-run1` | `traces/run1.log` (W 45, R rcv 10, R cdc 10) | accepted | TRACE_RUN1 |
| `reject-dh` | run1 with the first aligned recovery read's `dh` + 1 | refused | TRACE_REJ_DH |
| `reject-al` | run1 with the first CDC read's flag flipped | refused | TRACE_REJ_AL |
| `reject-order` | run1 with the first CDC read moved before its `W` (new `seq`) | refused | TRACE_REJ_ORDER |
| `reject-sel` | run1 with the first aligned `W`'s `lb` set to its `lf` (a tie the head keeps on `log_diff`) | refused | TRACE_REJ_SEL |

In `traces/run1.log` the 5 records of `f9 = substr(f9, 1, 84)` keep `log_diff` (`lb` 126..127 >
`lf` 18, `zl` = `zlo` = 160, `zlb` 994..998), and every aligned record stores no more than
`log_diff` would (`zl` <= `zlo`). The W/S probe on the same build (`.claude/review/PR-8940/r2-evidence/trace-sw.log.xz`, 22,008
eligible records) gives Finding 1's per-record numbers.

Not reached by a run: `R p=ha` (no HA pair on this host; the model's `Read("ha", i)` and the
HA mutants stand for it; the author ran a two-node HA, PR body), `Upgrade` (the upgrade was run
untraced: develop 9506a1b8e2 wrote and crashed, the head recovered, rows equal), `Done`.

## Code mutants (P90)

Each guard ran as an env-gated code mutant (`CUBRID_TLA_MUTANT`) in the instrumented build over
the probe.

| Code mutant | Run result | Trace | Model |
|---|---|---|---|
| `base_writer` (develop's writer) | rows equal, flashback 10 | `witness-trace-mut-base-writer` with `Mutant = "base_writer"` TRACE_W_BASE, `reject-mut-base-writer` with `"none"` TRACE_R_BASE | `mutant-base-writer` violates `Shrinks` |
| `rcv_ignores_flag` | rows equal; the aligned recovery decodes give a wrong redo hash (uncommitted records, undo restored the rows) | `witness-trace-mut-rcv-ignores-flag` TRACE_W_RCV, `reject-mut-rcv-ignores-flag` TRACE_R_RCV | `mutant-rcv-ignores-flag` violates `NoBadRcv` |
| `cdc_ignores_flag` | `cubrid flashback` prints 5 of 10 statements | `witness-trace-mut-cdc-ignores-flag` TRACE_W_CDC, `reject-mut-cdc-ignores-flag` TRACE_R_CDC | `mutant-cdc-ignores-flag` violates `NoBadCdc` |
| `always_body` (round 1's writer) | rows equal, flashback 10; the `f9` records align (`lb = -1`) | `witness-trace-mut-always-body` with `"always_body"` TRACE_W_ALW, `reject-mut-always-body` with `"none"` TRACE_R_ALW | `mutant-always-body` violates `NoGrowth` |
| `tie_body` | rows equal, flashback 10; no record of the probe ties (`lb = lf`), decisions equal run1 | no trace cfg (same decisions) | `mutant-tie-body` violates `AlignedIffEligible` |
| `no_hdr_len_check` | rows equal, flashback 10; the 22 records of equal header lengths are counted and all keep `log_diff` (`lb > lf`) | no trace cfg (same decisions) | removed: on equal offsets `LeftBody - LeftFirst` = header units - differing header units >= 0, so the check decides nothing in the model; it skips the count on updates that keep the header length (cost), review session judgment (P41) |
| `no_len_check` (model only) | — | — | removed: an image shorter than its header gets `BodyOff` past its end, so `k < 0` and `LeftBody = r.n - k > r.n >= LeftFirst`; the selector never aligns it (record run 3: the cfg passed, 4,459,898 states). The check guards an input the heap never logs (a home record shorter than its own MVCC header), review session judgment (P41), no finding |
| `ha_ignores_flag`, `ha_undo_stale`, `no_zip_len_max`, `xor_header`, `no_type_check`, `no_rcv_check`, `no_len_check` | not rerun: their code is unchanged since round 1 (MAP of round 1: `no_type_check`, `no_rcv_check`, `no_len_check` ran with rows equal) | — | violate `NoBadHa`, `NoBadHa`, `NoBadRcv`, `NoBadRcv`, `AlignedIffEligible` x3 |

## Dead expressions

None: the record run lists no dead-expression line for any pass cfg.

## Bounds and limits

- TLC: `RedoDiffBody.cfg` SmallPairs (11 pairs), MaxRecs 2, MaxCrash 1, both rcvindex classes,
  zip / undo zip / no zip; `scale-3` core pairs (P1, P4), MaxRecs 3, MaxCrash 2;
  `table-all-pairs` and `claim-ac2-all-pairs` every pair of the 119 images up to 6 units, MaxRecs 1
  (decision table).
- Apalache: `RedoDiffBodyInd.apalache-indinv` with the log drawn from the core pairs' records,
  MaxRecs 2, MaxCrash over every natural (SmallPairs and Gen over images did not finish step 0;
  `Xor` is the lookup table `XorT`, with which the 16 conjuncts pass in one run).
- The model abstracts LZ4 as "zip accepted or not" and its size as the count of nonzero units
  (one unit = one 8-byte word) before LZ4; which bytes of a word differ is not modeled, and the
  runtime (per-record LZ4 lengths of the instrumented build, the log-size A/B) checks C5 there.
- Not modeled: the downgrade (checked at runtime), log data of 2^30 bytes or more outside the
  `HugeData` cfgs (assumption A1), page-level redo idempotence (unchanged by the PR).

## Result

Record run 2026-12-08 (round 2, head `bd0b9feeb2`), `tools/tla/tla-check --workers 8 .claude/review/PR-8940/tla/redo-diff-body`,
run dir `.git_ignored_dir/scratch/tla/redo-diff-body-20261208-215158-2560373`, out
`.claude/review/PR-8940/r2-evidence/tla-record.out`:

```
RESULT: FAILED (2)
FAIL RedoDiffBody.scale-3 expect=[pass] got=[timeout after 3600s]
FAIL RedoDiffBodyInd.apalache-indinv expect=[pass] got=[timeout after 3600s] apalache
```

Both failures are timeouts on a host at load 48 to 66 (another session's TLC and this review's
builds and probes ran beside it), with no violation; every other cfg (37) passed: main 18,595,688 /
4,459,898 states depth 16, `claim-ac2-all-pairs` and `table-all-pairs` 7,467,146, 14 mutants,
7 witnesses, trace 5 accepted and 8 refused. The scale and inductive checks of this model stay
unconfirmed: the head moved to `0e30e8d826` (round 3), whose model `../redo-diff-split/` replaces
this one. Round 1's record follows.

Record run 2026-12-07, `tools/tla/tla-check --workers 8 .claude/review/PR-8940/tla/redo-diff-body`,
run dir `.git_ignored_dir/scratch/tla/redo-diff-body-20261207-180130-4144855`:

```
RESULT: FAILED (1)
FAIL RedoDiffBody.claim-ac2-no-growth expect=[pass] got=[violation NoGrowth] states=700/577 depth=5
```

The one failure is the hole cfg (C5, JIRA AC2), kept failing on purpose (cubrid-tla P9) and
reproduced at runtime (review report, Finding 1). Every other cfg passed:

| cfg | states (generated/distinct) | depth |
|---|---|---|
| `RedoDiffBody` (main) | 18,595,688 / 4,459,898 | 16 |
| `fix-min-candidate` (C1, C2b, C5 with the candidate fix) | 18,595,688 / 4,459,898 | 16 |
| `scale-3` | 156,350,746 / 24,401,330 | 22 |
| `table-all-pairs` | 18,525,028 / 7,467,146 | 10 |
| 12 mutants | each violated its expected property | 4..7 |
| 6 witnesses | each reached | 5..10 |
| trace: `witness-trace-run1` + 4 `witness-trace-mut-*` | accepted | 88..122 |
| trace: `reject-dh/al/order` + 4 `reject-mut-*` | refused | 5..103 |
| `RedoDiffBodyInd.apalache-indinv` | Apalache pass, 1,281 s | 1 step |

The first record run (`redo-diff-body-20261207-145932-3158517`) also failed on the C4 and C5
completeness lines (no mutant row) and on `table-all-pairs` (timeout at 3,600 s: `Next`
enumerated every pair to find `Write` disabled, and a crash kept the lost record in `log`, so
states after a crash differed by it). The spec then got `mutant-downgrade`, the `nw < MaxRecs`
guard ahead of the pair enumeration and the reset of lost slots at `Crash`; the record above is
the whole directory after those edits.

TLAPS: 요청 없음 (P48).

spec sha256 (record run):

```
b6f2460a63bc3aaac8713f65f8a455fa2795ee23f195b18d14fba90365e5a5d5  RedoDiffBody.tla
1ee268fe30581c6466cebb30926144915ac473989c3281052c502a317ed77ffb  RedoDiffBodyInd.tla
8511caa9b9845f5afd1e467e9070ac1a1e43e8ed6789b1bb49ad596575010747  RedoDiffBodyTrace.tla
e4f67f08066f4ac4b3cbfd0e4dc3df52df0087fced166d3107f84a06f88f08c3  RedoDiffBodyTraceData.tla
```

Engine: head `9f22d395f8`; traces from the instrumented optdebug build (`libcubrid.so.11.5`
sha256 `8e47c9d5`); the instrumentation patch is kept in
`.claude/review/PR-8940/r1-evidence/tla-instrumentation.patch` (the worktree and the
install were removed after the run).
