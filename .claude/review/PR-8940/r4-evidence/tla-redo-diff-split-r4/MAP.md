# RedoDiffSplit — heap update redo XORed in parts (PR #8940 rounds 3 and 4, CBRD-28349)

Engine PR CUBRID/cubrid#8940, head `634c3d7ee4` (round 4; round 3 reviewed `0e30e8d826`, its model
kept in `.claude/review/PR-8940/r3-evidence/tla-redo-diff-split-r3/`; merge-base `9506a1b8e2`; round
2 reviewed `bd0b9feeb2` in `../redo-diff-body/`). The writer cuts the redo image of a heap update in parts and
XORs each with the undo image (`log_diff_recdes_split`): the header after the type and the flags at
the same offsets, the body before the tail by the starts of the bodies, an optional middle at the
same offsets, and the tail both images end with by the ends of the images. It appends the tail
and middle lengths (two INT32, `LOG_DIFF_SPLIT_LENGTHS_SIZE`) and marks the redo length with
`LOG_DIFF_SPLIT_LEN_FLAG` (0x40000000). Updates whose header and record keep their lengths keep
`log_diff`; round 4 also keeps it for equal header lengths with a tail of 16 bytes or less
(`LOG_DIFF_SPLIT_MIN_SUFFIX_LENGTH`) and for records of the same length whose probe finds the
same offsets, and probes whenever the body before the tail holds one word (round 3: 128 bytes). Every reader restores the redo
with `log_diff_restore_redo`. The log is the state the writer and the readers share: recovery (a
later process, serial or parallel redo), HA applylogdb (another process on the slave) and
CDC/flashback (a server thread) read records the writing transaction appended.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | Every reader (recovery, HA, CDC) rebuilds the exact redo image the writer was given, the appended lengths stripped, for records of the new binary and for records the old binary wrote (mixed-format log). | equivalence | JIRA AC3; PR "같은 함수를 한 번 더 적용하면 원래 redo가 나옵니다", "이 PR 이전에 쓰인 로그에는 플래그가 없으므로 지금처럼 log_diff로 읽습니다"; code comment of `log_diff_recdes_split` ("A redo byte is XORed at most once ... the same call on the result gives the redo data back") |
| C2a | The new binary splits exactly the updates whose rcvindex is RVHF_UPDATE or RVHF_UPDATE_NOTIFY_VACUUM, whose images are home records, that change the header or record length, with equal header lengths only when they share a tail longer than 16 bytes, and not records of the same length whose probe finds the same offsets. | safety | PR "쓰는 쪽" (round 4: "헤더 길이가 같고 꼬리가 16바이트 이하인 경우", "레코드 길이가 같고 꼬리 앞 본문이 같은 오프셋 쪽으로 더 맞는 경우"도 `log_diff`); commit messages ("Updates whose header and record keep their lengths still use log_diff"; 634c3d7ee4 "the split diff is taken only when the tail is longer than 16 bytes", "Records of the same length whose body before the tail is at the same offsets keep log_diff"); code comment of `log_diff_recdes_split_lengths` |
| C2b | A record the new binary does not split is stored byte for byte as the old binary stores it, with no appended lengths. | equivalence | PR "이 경우 로그 내용은 바뀌지 않습니다" |
| C2c | The middle is taken iff the records differ in length, the body before the tail holds one word to probe, and more of the 8 probes find their redo word at the same offset than at the same distance from the body. | safety | code comment of `log_diff_recdes_split_lengths`; author reply 4841287538 ("꼬리 앞 8곳을 찍어 봐서 같은 오프셋 쪽이 더 맞으면"); PR round 4 "헤더 길이가 다르고 꼬리 앞 본문이 8바이트 이상이면 꼬리 앞 8곳만 찍어 봅니다", commit 634c3d7ee4 ("probed whenever the body there holds at least one word") |
| C3 | An eligible update whose body keeps its length stores 0 for every body unit it did not change. | safety (cost) | JIRA AC1 |
| C4 | An old binary never reads a record of the new binary in the modeled behaviors; a downgrade is checked at runtime. | environment | PR "이전 바이너리는 ... LOG FATAL ERROR로 기동을 거부" |
| C5 | An update stores no more redo than the old binary stored for the same images. Runtime only (below). | safety (cost) | JIRA AC2; PR "잰 14가지 모양이 모두 develop 이하" |

C5 is checked at runtime only: the per-record LZ4 length of the stored redo (`zl`) against the
length `log_diff` would store (`zlo`) in the instrumented build, and the log append position per
row in the A/B. Review session judgment (P41), round 3: the split's gain over `log_diff` rests on
bytes at shifted positions differing, and the model's 2-bit units coincide at shifted positions
about one time in four; on `P4` (round 1's shape, the first-stored unit pair cut by the header
growth) the model stores the split as `log_diff` plus the trailer unit, while the same shape at
runtime (`f9 = substr (f9, 1, 84)`) logs 1,217 bytes a row against develop's 1,313 (release).

## Fault model

| Fault | Modeled as |
|---|---|
| error return | not applicable: `log_diff_recdes_split` returns false on lengths that do not fit the images; the writer gets its lengths from `log_diff_recdes_split_lengths` on the same bytes (it falls back to `log_diff` with an assert otherwise), and a reader that reads lengths that do not fit stops (`log_diff_restore_redo` returns -1: recovery `logpb_fatal_error`, HA and CDC an error), modeled as `NoImg` |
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

`SmallPairs` P1..P11 (round 1 and 2) and, for round 3, P12 (the first-stored units cut by the
header growth, the last unit changed, the body before the tail shorter than 3 units), P13 (the same
with a longer body), P14 (equal headers, a unit grows before the last), P15 (long enough to probe,
the probes tie: no middle). Round 4: P12 and P13 keep the record length, so their probe that finds
the same offsets now keeps `log_diff`; P16 (one unit before a tail of one, the redo one unit
longer: the middle), P17 (equal headers, a tail of 3 units, more than `MinSuf`).
`PMin = 1` unit stands for the code's `sizeof (UINT64)` (round 3: 3 units for 128 bytes, kept as
Mutant `probe_min_128`), `MinSuf = 2` units for `LOG_DIFF_SPLIT_MIN_SUFFIX_LENGTH` (16 bytes).
`table-all-pairs` checks every pair of the 119 images with one record; with `PMin = 1` its pairs
reach the probe, while none of them has equal headers and a tail longer than `MinSuf` (their bodies
hold at most 3 units), so P17 carries that class. `CanonPairs` serve the trace.

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-base-writer` | the new binary writes like develop (`log_diff` only) | `Shrinks` | C3 (fail-before of the JIRA defect) |
| `mutant-rcv-ignores-flag` | recovery reads the flag but uses `log_diff` | `NoBadRcv` | C1 |
| `mutant-ha-ignores-flag` | HA uses `log_diff` | `NoBadHa` | C1 |
| `mutant-cdc-ignores-flag` | CDC uses `log_diff` | `NoBadCdc` | C1 |
| `mutant-ha-undo-stale` | `la_get_zipped_data` keeps the zipped undo bytes when `is_undo_zip` | `NoBadHa` | C1 |
| `mutant-no-trailer-strip` | the reader keeps the two lengths as redo bytes | `NoBadRcv` | C1 (why `log_diff_restore_redo` strips them) |
| `mutant-xor-flags` | the flag byte is XORed with the undo flag byte too | `NoBadRcv` | C1 (why the header XOR starts after the flags) |
| `mutant-no-zip-len-max` | `log_zip` without `LOG_ZIP_LEN_MAX` (with `HugeData`) | `NoBadRcv` | C1 under not-A1 |
| `mutant-no-type-check` | `REC_HOME`/`REC_NEWHOME` check removed (all pairs) | `SplitIffEligible` | C2a |
| `mutant-no-rcv-check` | split for any rcvindex | `SplitIffEligible` | C2a |
| `mutant-no-layout-check` | split also when header and record keep their lengths (all pairs) | `SplitIffEligible` | C2a, C2b |
| `mutant-suffix-gt-0` | equal headers split on any shared tail (round 3; SmallPairs: P14, tail 1 unit) | `SplitIffEligible` | C2a, C2b (the 16-byte tail) |
| `mutant-no-middle` | never a middle | `MiddleRule` | C2c |
| `mutant-tie-middle` | a tie of the probes takes the middle (SmallPairs: P15, same record length, so `log_diff`) | `SplitIffEligible` | C2a, C2c ("더 맞으면") |
| `mutant-probe-min-128` | the probe needs 3 units before the tail (round 3; SmallPairs: P16) | `MiddleRule` | C2c (the one-word minimum) |
| `mutant-middle-on-equal-length` | records of the same length take the middle (round 3; SmallPairs: P13) | `SplitIffEligible` | C2a (the same-length rule) |
| `mutant-downgrade` | the server restarts on the old binary after the new one wrote | `NoDowngradeRead` | C4 (the old binary then reads a new record) |
| runtime: code mutants `probe_min_128`, `middle_on_equal_length`, `suffix_gt_0` | the round 3 guards on the round 4 instrumented build | the round 3 sizes come back (CODE_MUT_R4) | C5 at runtime |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-split-read-by-all` | one split record decoded by recovery, HA and CDC |
| `witness-mixed-recovered` | after an upgrade, recovery decodes an old-format and a split record |
| `witness-out-of-order` | recovery decodes a later record before an earlier one (parallel redo) |
| `witness-crash-lost` | a crash drops a volatile record |
| `witness-smaller` | a record smaller than develop's |
| `witness-middle` | a split record with a middle (`P16`; round 3 `P13`) |
| `witness-tail-only` | a split record with a tail and no middle |
| `witness-eqhdr-split` | a split record of equal header lengths (`P17`) |
| `witness-huge-raw-ha` | with data of 2^30 bytes or more, HA misreads a raw length (assumption A1 needed) |

## Hole: C5 at runtime

Round 4 (`634c3d7ee4`): the three round 3 cases below and the other reviewer's case keep the old
binary's size (release, 2,000 rows a shape: Y1 546 = 546, Y2 552 = 552, X3 456 = 456; second
update 748 -> 747, last 8 kept 741 -> 741). C5 still fails at runtime on a fourth case, round 4
review report Finding 1: when the redo body before the tail ends past the undo record
(`rest > undo_length`, the last-stored column grows by more than the tail), the probe is skipped
and the front is XORed by the starts of the bodies; with the first-stored column cut by the
header growth the bytes between sit at the same offsets. Instrumented build, 4,000 records (Z1
`a = substr (a, 1, 4), c = <37 new>`, Z2 `c = c || <5>`, `b` 200 characters between): `s` 1.0,
`m` 0, `zl` 291.0 against `zlo` 83.4 in every record; release 471 -> 664 and 440 -> 664 bytes a
row. The model has the case (a pair whose redo is longer than the undo by more than its tail) but
judges no size (C5 runtime only, P41). The review variant `fix_clip` (probe over the bytes both
records hold; the same offsets with no middle inside the undo keep `log_diff`) logs 471 and 440 and
changes no other decision among the 89,832 update records of the eight probe scripts.

Round 3 (`0e30e8d826`): C5 failed at runtime on the head, round 3 review report Finding 1. The probe skips a body before the tail
shorter than 128 bytes and takes the front by the starts of the bodies; when the first-stored
column shrinks by exactly the header growth, the bytes up to the changed later column sit at the
same offsets, where `log_diff` makes them zero and the front by body starts does not. Instrumented
build, 2,000 records a shape (`zl` the stored LZ4 length, `zlo` what `log_diff` would store, mean):

| Shape | `s` / `m` | `zl` | `zlo` | records `zl > zlo` | release log per row develop -> head |
|---|---|---|---|---|---|
| Y1 (`a` 20 -> 4, `b` 60, `c` 30 new, `d` 200; 8 -> 24) | ~205 / 0 | 154.0 | 103.5 | 2,000 | 546 -> 600 |
| Y2 (`a` 20 -> 4, `b` 40, `c` 20 new, `d` 250) | ~250 / 0 | 123.9 | 93.5 | 2,000 | 552 -> 585 |
| Y3 (`b` 80: the probe runs, the middle) | ~205 / ~143 | 99.6 | 103.4 | 0 | 560 -> 560 |
| Y6 second update (vacuum cleaned 1,899 of 2,000 headers between the updates) | ~205 / 0 | 154.2 | 115.6 | 1,899 | 575..582 -> 597..607 |
| X3 (`b` 200, no tail: the middle equals `log_diff`) | 0 / ~259 | 88.8 | 87.8 | 1,876 | 456 -> 463 |

X3 is the second case: with equal lengths and the undo header shorter, a middle leaves no front, so
the split stores `log_diff`'s zeros plus the two lengths. The candidate fix (probe from 8 bytes;
on equal lengths with a middle, `log_diff`;
`.claude/review/PR-8940/r3-evidence/probe-variant.patch`, release `3858da53`) logs Y1 546,
Y2 552, X3 456 and every other measured shape within the run-to-run spread of the head.

A third case came from another reviewer (PR comment 4841940807, `log_compress.c:334`): equal header
lengths and a tail of 1 to 4 bytes (the last varchar's padding) take the split, whose two lengths and
unXORed type and flags cost more than the tail saves. Reproduced (`.claude/review/PR-8940/r3-evidence/smoke/hm_probe.sh`, release,
2,000 rows, one 280-character varchar, `id = id + 1` then a length change of `v` in one
transaction; bytes a row of the second update): new value 748 -> 772, last 8 kept 742 -> 757, last
40 kept 749 -> 733; the candidate fix above leaves that branch as it is (755, 758, 725).

## Trace validation

Round 4: the same TLATRACE lines on `634c3d7ee4` with the round 4 code mutants and the review
variant `fix_clip` (patch `.claude/review/PR-8940/r4-evidence/tla-instrumentation-r4.patch`,
optdebug `~/optdebug/CUBRID-PR8940-tla` sha256 `ae474a05`); `traces/` holds the round 4 runs
(round 3's are in `.claude/review/PR-8940/r3-evidence/tla-redo-diff-split-r3/traces/`). `run2` comes
from the reworked `.claude/review/PR-8940/r4-evidence/smoke/trace_mid.sh`: the first update cuts
`f9` by the 8 bytes the header grows by and changes `f3` (records of the same length, the probe finds
the same offsets: `log_diff`, 5 records), the window update `f9 = substr (f9, 1, 76), f5 = <110>`
and the update before the crash `f8 = substr (f8, 1, 84), f2 = <108>` take a middle with records
of other lengths (10 records; recovery reads 5 of them, CDC 5). The trace spec maps a `W` of two
home images of the same header length and different record lengths to `CanonE`/`CanonELong`
(tail of 3 units, more than `MinSuf`) or `CanonELongN` by the logged decision, and a `W` of a
longer redo header and the same record length on which the probe found the same offsets (`sp = 0`,
or `m > 0` under a code mutant) to `CanonMU`/`CanonMR`. Results (record run of 2026-12-09, Result): `witness-trace-run1` and `witness-trace-run2` reach `TraceNotDone` (accepted), the five corrupted runs (`reject-dh`, `-flag`, `-mid-dh`, `-order`, `-split`) are refused.

Round 3 instrumented build: worktree `~/dev/cubrid-worktree/PR-8940-tla` at `0e30e8d826` plus TLATRACE
lines (patch `.claude/review/PR-8940/r3-evidence/tla-instrumentation-r3.patch`, kept in the review
evidence), optdebug install `~/optdebug/CUBRID-PR8940-tla` (`libcubrid.so.11.5` sha256 `67dbcba3`;
the guard code mutants below were added afterwards, `f9d002b9`, patch `.claude/review/PR-8940/r3-evidence/tla-guard-mutants-r3.patch`). Events go to `$CUBRID_TLA_TRACE`
(set only for `cub_server`), `seq` = `CLOCK_MONOTONIC` ns read in the step:

| Event | Emitted in | Fields |
|---|---|---|
| `W` | `prior_lsa_gen_undoredo_record_from_crumbs`, after `log_zip` of the redo, in the both-lengths-reach-the-minimum branch | rcvindex class, type and header class of undo and redo, lengths `ul`/`rl`, `sp`, tail `s` and middle `m` (-1 when not split), `zip`, `uzip`, FNV-30 hash of the undo (`idu`) and of the original redo (`rh`), stored LZ4 length `zl` and the one `log_diff` would store `zlo` |
| `R p=rcv` | `log_rv_get_unzip_and_diff_redo_log_data`, after the restore | `idu`, flag read (`sp`), hash of the decoded redo (`dh`) |
| `R p=cdc` | `cdc_get_recdes`, both branches, after the restore | same |
| `R p=ha` | `la_get_zipped_data`, after the restore | same (no run: needs a two-node HA) |

The trace spec maps each `W` to a canonical pair of its classes; two home images of the same
header length and different record lengths take a redo that ends like the undo when the record was
split (`CanonLong`) and one that does not when it was not (`CanonLongN`), so one pair matches and
the trace does not branch (P98). It checks the logged split decision against `Sp`, and each `R`
against the flag the reader must see and the hash of the redo the writer was given.

Probe (`.claude/review/PR-8940/r3-evidence/smoke/trace_run.sh`, conf with `supplemental_log=1`,
`auto_restart_server=no`): 5 rows of 10 `VARCHAR(200)` of 100 characters; insert, two updates
(16 -> 24, 24 -> 24), vacuum, update (8 -> 24), vacuum, `f9 = substr(f9, 1, 84)` (8 -> 24),
`cubrid flashback` over both, vacuum, two committed updates, two uncommitted updates in flight,
`kill -9`, restart.

| cfg | Run | Expectation | Result |
|---|---|---|---|
| `RedoDiffSplitTrace.witness-trace-run1` | `traces/run1.log` (W 45 of which 31 split, R rcv 10, R cdc 10) | accepted | accepted (violation TraceNotDone, 43539 states, depth 102) |
| `reject-dh` | run1 with the first split recovery read's `dh` + 1 | refused | refused (pass, 38138 states, depth 103) |
| `reject-flag` | run1 with the first CDC read's flag flipped | refused | refused (pass, 24453 states, depth 53) |
| `reject-order` | run1 with the first CDC read moved before its `W` (new `seq`) | refused | refused (pass, 9275 states, depth 41) |
| `reject-split` | run1 with the first split `W` logged as not split | refused | refused (pass, 55 states, depth 9) |
| `RedoDiffSplitTrace.witness-trace-run2` | `traces/run2.log` (`trace_mid.sh`: run1 with `f9 = substr(f9, 1, 84), f5 = <new>` in the flashback window and `f8 = substr(f8, 1, 84), f2 = <new>` committed before the crash; W 50 of which 31 split, 10 with a middle; R rcv 15, R cdc 10; the 5 recovery and 5 CDC reads of middle records give the writer's redo hash) | accepted | accepted (violation TraceNotDone, 67659 states, depth 117) |
| `reject-mid-dh` | run2 with the first recovery read of a middle record's `dh` + 1 | refused | refused (pass, 51918 states, depth 113) |

Not reached by a run: `R p=ha` (no HA pair on this host; the model's `Read("ha", i)` and the HA
mutants stand for it; the author ran a two-node HA, PR body), `Upgrade` (run untraced: develop
`9506a1b8e2` wrote and crashed, the head recovered, rows equal; the head's log refused by develop
with FATAL -81, the head then recovered, rows equal), `Done`.

## Code mutants (P90)

Each guard ran as an env-gated code mutant (`CUBRID_TLA_MUTANT`) in the instrumented build over
the trace probe and the X/Y probes (2,000 rows a shape).

| Code mutant | Run result | Trace | Model |
|---|---|---|---|
| `base_writer` (develop's writer) | rows equal, flashback 10 | `witness-trace-mut-base-writer` with `Mutant = "base_writer"` accepted (violation TraceNotDone, 37934 states, depth 88), `reject-mut-base-writer` with `"none"` refused (pass, 55 states, depth 9) | `mutant-base-writer` violates `Shrinks` |
| `rcv_ignores_flag` | recovery rows differ (5 lines), `object 0|5377|1 may be corrupted` | `witness-trace-mut-rcv-ignores-flag` accepted (violation TraceNotDone, 43541 states, depth 102), `reject-mut-rcv-ignores-flag` refused (pass, 38138 states, depth 103) | `mutant-rcv-ignores-flag` violates `NoBadRcv` |
| `cdc_ignores_flag` | `cubrid flashback` prints 0 of 10 statements | `witness-trace-mut-cdc-ignores-flag` accepted (violation TraceNotDone, 46047 states, depth 114), `reject-mut-cdc-ignores-flag` refused (pass, 24453 states, depth 53) | `mutant-cdc-ignores-flag` violates `NoBadCdc` |
| `no_probe_min` (the probe from 8 bytes) | rows equal, flashback 10; decisions of the trace probe equal run1 (no body before its tail under 128 bytes); X/Y probes Y1 664 -> 608, Y2 649 -> 615 bytes a row (supplemental log on), every Y1 record takes a middle, LZ4 99.6 against `log_diff` 103.5 | no trace cfg (same decisions) | `mutant-no-probe-min` violates `MiddleRule` (C2c as the PR states it); at runtime it removes C5's failure on Y1 and Y2 (Finding 1) |
| `tie_middle` | rows equal, flashback 10; decisions and X/Y sizes equal the head (no probe tied) | no trace cfg (same decisions) | `mutant-tie-middle` violates `MiddleRule` on P15; the run changes no result, so it is killed by C2c from the PR text ("같은 오프셋 기준으로 맞는 곳이 많으면") (P90) |
| `no_middle` | rows equal, flashback 10; X/Y probes Y3 624 -> 697, Y5 744 -> 937, X3 527 -> 721 bytes a row; X3 LZ4 282.0 against `log_diff` 87.8 | no trace cfg (run1 has no middle) | `mutant-no-middle` violates `MiddleRule` |
| `no_layout_check` | rows equal, flashback 10; 13 more records split (31 -> 44), each stored 5..9 bytes longer than `log_diff` would (LZ4 146 against 137) | `witness-trace-mut-no-layout-check` with `"no_layout_check"` accepted (violation TraceNotDone, 45663 states, depth 122), `reject-mut-no-layout-check` with `"none"` refused (pass, 11 states, depth 5) | `mutant-no-layout-check` violates `SplitIffEligible` (C2b: those records gain the two lengths) |
| `no_suffix_check` | rows equal, flashback 10; decisions and X/Y sizes equal the head (no update of the probes keeps the header length and changes the record length without a shared tail) | no trace cfg (same decisions) | `mutant-no-suffix-check` violates `SplitIffEligible` on all pairs; the run changes no result, so it is killed by C2a/C2b from the commit message ("Updates whose header and record keep their lengths still use log_diff") and the code comment ("the records end differently, since log_diff_recdes_split would then make the same zeros") (P90) |
| `ha_ignores_flag` | not run (no HA pair) | — | `mutant-ha-ignores-flag` violates `NoBadHa` |

Round 4 (instrumented `634c3d7ee4`, `ae474a05`, patch `.claude/review/PR-8940/r4-evidence/tla-instrumentation-r4.patch`;
the round 3 guards are the code mutants; sizes with `supplemental_log=1`, about 64 bytes a row
above the release table):

| Code mutant | Run result | Trace | Model |
|---|---|---|---|
| `base_writer`, `rcv_ignores_flag`, `cdc_ignores_flag`, `no_layout_check` | as round 3: rows equal and flashback 10 / recovery rows differ (5 lines) / flashback 0 of 10 / rows equal | witness accepted and reject refused, record run of 2026-12-09 | as above |
| `probe_min_128` (round 3's 128-byte minimum) | Y1 664, Y2 648 bytes a row (head about 610, 616) | no trace cfg (the trace probes have no body before the tail under 128 bytes) | `mutant-probe-min-128` violates `MiddleRule` on P16 |
| `middle_on_equal_length` (round 3: records of the same length take the middle) | X3 527 (head 520); trace probe run2: 5 records of the same length split with a middle | `witness-trace-mut-middle-on-equal-length` accepted, `reject-mut-middle-on-equal-length` refused, record run of 2026-12-09 | `mutant-middle-on-equal-length` violates `SplitIffEligible` on P13 |
| `suffix_gt_0` (round 3: equal headers take any tail) | second update 826, last 8 kept 823 (head 812, 805) | no trace cfg (the trace probes have no equal-header update with a short tail) | `mutant-suffix-gt-0` violates `SplitIffEligible` on P14 |
| `fix_clip` (review variant, not a mutant) | Z1 471, Z2 440 (head 664, 664), `supplemental_log=0`; decisions of every other record equal the head | — | — |

## Dead expressions

None: no pass cfg of the record run listed a sub-expression TLC never evaluated.

## Bounds and limits

- TLC: `RedoDiffSplit.cfg` SmallPairs (17 pairs, round 3 15), MaxRecs 2, MaxCrash 1, both rcvindex classes,
  zip / undo zip / no zip; `scale-3` two split classes (P1 tail only, P16 middle, round 3 P13; any pair gives the unsplit records through rcvindex "other" and the old binary), MaxRecs 3, MaxCrash 2 (the three core pairs did not finish: 10.6M distinct states at depth 14 after 12 minutes with the queue growing);
  `table-all-pairs` every pair of the 119 images up to 6 units, MaxRecs 1 (decision table).
- The split lengths and both encodings of each pair are tables over `Pairs` (`SLTab`, `EncTab`),
  which TLC evaluates once (cubrid-tla P101): every TLC cfg replaces `SL` and `Enc` by `SLMemo` and
  `EncMemo` (`CONSTANT SL <- SLMemo  Enc <- EncMemo`), and a record whose pair is not in `Pairs`
  (the trace's long canonical pairs) computes them directly. Apalache keeps the plain `SL` and `Enc`:
  it inlines every operator at each use, and with the tables in `SL` and `Enc` all three IndInv
  groups ran out of a 6 GB heap in its InlinePass. With `SL`, `Eligible` and `MiddleSpec` computed
  on the symbolic record (EqBack, the probe counts), each group spent 9 minutes encoding the first
  step and did not finish its first SMT query in 5,400 s. The Apalache cfgs therefore fix the
  constants (`CONSTANTS Mutant = "none"  PairSet = "core"  MaxRecs = 2  HugeData = FALSE`) and
  replace `LitTables` by `Yes`, which Apalache folds before the encoding (it refuses a replacement
  by an operator with parameters): `SL`, `Eligible` and `MiddleSpec` then read `LitRow`, the core
  pairs' split lengths, eligibility and middle written out. Read's decode is the same kind of
  value: with that change each group still ran out of a 6 GB heap translating `Read` (Split of
  Split on the symbolic record), so under `LitTables` Read takes `LitDecOK` (a core pair's record
  decodes to its redo unless the old binary reads a split record). The main cfg's `LitOK` checks
  each row against `SplitLen`, `PairEligible` and `MiddleCalc`, and `LitDecOK` against `Decode` on
  every record of the core pairs (writer, rcvindex, zip, undo zip) for each reader and binary; with
  `LitDecOK` replaced by TRUE, or `PMin` by 4, `LitOK` is FALSE. WfPairs (an IndInv conjunct) keeps
  every record on a core pair.
- Apalache: IndInv in three parts (`RedoDiffSplitInd.apalache-wf`, `-read`, `-split`, cubrid-tla
  P62), each under `IndInit`, which assumes the whole IndInv, with the log drawn from the core pairs'
  records, MaxRecs 2, MaxCrash over every natural; the whole IndInv in one run timed out on round 2's
  smaller model (3,600 s).
- The model abstracts LZ4 as "zip accepted or not"; C5 (the stored size) is runtime only (above).
- Not modeled: the downgrade (checked at runtime), log data of 2^30 bytes or more outside the
  `HugeData` cfgs (assumption A1), page-level redo idempotence (unchanged by the PR).

## Result

Round 4 (head `634c3d7ee4`), 2026-12-09: `tools/tla/tla-check --workers 8 --heap 12g` RESULT: OK,
49 cfgs pass, 0 fail, run dir `.git_ignored_dir/scratch/tla/redo-diff-split-20261209-144837-1033780`
(deleted after this record; the summary is `.claude/review/PR-8940/r4-tla-record.out`). The first record
run of this round (`redo-diff-split-20261209-123752-933027`) was stopped at 43 of 49 pass, 0 fail, for a
Claude update and was run again from the start. Spec sha256: `RedoDiffSplit.tla` e56638ab4ce76f1a4e55dd2f178fb30ccfbbe811758d3ea3cb49d5bf9a027cf4, `RedoDiffSplitInd.tla` a1ec2458f6acf48f83cf141497b8c6853a01357bee1f29229e3900ee5852ddb6, `RedoDiffSplitTrace.tla` 269d2d770fe35825a7271363432a53a55cabd770b421c56b68f155e1e3c9f20c, `RedoDiffSplitTraceData.tla` 67794e528b35c46b069c6eb6737329a5b4884bc656de0f473337798f0d905405.

| cfg | result | states (generated/distinct) | time |
|---|---|---|---|
| `RedoDiffSplit` | pass | 44398640/10645346 / depth 16 | 993 s |
| `RedoDiffSplit.scale-3` | pass | 156350746/24401330 / depth 24 | 2834 s |
| `RedoDiffSplit.table-all-pairs` | pass | 18525028/7467146 / depth 10 | 195 s |
| `RedoDiffSplitInd.apalache-wf` | pass | Apalache | 718 s |
| `RedoDiffSplitInd.apalache-read` | pass | Apalache | 616 s |
| `RedoDiffSplitInd.apalache-split` | pass | Apalache | 879 s |

17 model mutants killed, 9 witnesses reached, trace validation accepts 7 runs (run1, run2, five code
mutant runs under their `Mutant`) and refuses 10 (five corrupted runs, five code mutant runs under
`Mutant = "none"`). No dead expression. C5 (AC2, the stored size) fails at runtime on `634c3d7ee4`
(Hole: C5 at runtime): `rest > undo_length` skips the probe, Z1 471 -> 664, Z2 440 -> 664 (release),
review report r4 Finding 1; the review variant `fix_clip` gives 471 / 440.

Round 3 (head `0e30e8d826`), 2026-12-09: `tools/tla/tla-check --workers 8 --heap 12g` RESULT: OK,
45 cfgs pass, 0 fail, run dir `.git_ignored_dir/scratch/tla/redo-diff-split-20261209-014316-3416364`
(deleted after this record; the summary is `.claude/review/PR-8940/r3-tla-record.out`). Spec sha256:
`RedoDiffSplit.tla` c25b61c5e4b09f59bf4737fb644c8fb6adc63b10042e6556f513bd0eb320a621, `RedoDiffSplitInd.tla` 4158a8e6761ac52086f86bc73ab45080a54101d3fac13684f7759fa57228d3aa, `RedoDiffSplitTrace.tla` f98e840f8eaae953383eb0b970bcd9e204c1ed839ffbca37267922c71dc597fe.

| cfg | result | states (generated/distinct) | time |
|---|---|---|---|
| `RedoDiffSplit` | pass | 34569432/8289194 / depth 16 | 634 s |
| `RedoDiffSplit.scale-3` | pass | 156350746/24401330 / depth 22 | 2854 s |
| `RedoDiffSplit.table-all-pairs` | pass | 18525028/7467146 / depth 10 | 193 s |
| `RedoDiffSplitInd.apalache-wf` | pass | Apalache | 563 s |
| `RedoDiffSplitInd.apalache-read` | pass | Apalache | 436 s |
| `RedoDiffSplitInd.apalache-split` | pass | Apalache | 805 s |

16 model mutants killed, 8 witnesses reached, trace validation accepts 6 runs (run1, run2, four code
mutant runs under their `Mutant`) and refuses 9 (five corrupted runs, four code mutant runs under
`Mutant = "none"`). The earlier record run of this round (`redo-diff-split-20261208-232740-3091267`)
failed 4: `mutant-tie-middle` on all pairs (no pair of the image table reaches the probe; fixed by
P15) and the three Apalache parts (timeout at 5,400 s; fixed by `LitRow` and `LitDecOK`, Bounds).
C5 (AC2, the stored size) fails at runtime (Hole: C5 at runtime), review report Finding 1.

TLAPS: 요청 없음 (P48).
