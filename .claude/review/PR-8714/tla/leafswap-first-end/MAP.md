# PR 8714 (CBRD-28214) — first overflow page end leftover check & keep_last split guard

Code: PR head `f1aa70002148460bfcf3a5d2880a4db6b50e9290` (merge-base `8e052e99c508141dbdd6dc338b65e437e31d756a`), `src/storage/btree.c`.
Review spec extending `leafswap-walk` for PR #8714's chain-walk removal (`DFix = "first_end"`): `btree_ovf_find_swap_leftover` checks only `Last(chain[1])` for swap-leftover recovery, and `btree_ovf_dir_grow_chain` keeps `Last(chain[1])` at the end of `chain[1]` (`keep_last`) when `Last(chain[1]) > next_sep`.

| Module | What it is |
|---|---|
| `OvfDirChain.tla` | one key: leaf record, OID-ordered overflow chain, separator directory, insert / split (`keep_last`) / removal / leaf swap / COMPACT, `FindRemove` (`DFix = "first_end"` checks `Last(chain[1])` before directory lookup), `CrashRecover`, `Retry`, `MissRemove` |
| `OvfOrder.tla` | abstract order model; `OvfDirChain` refines it (`OrderSpec` in `OvfDirChain.cfg`, no crash) |
| `OvfLeftoverInd.tla` | Apalache-checked inductive invariant over `MaxP = 4` pages and unbounded `Int` OIDs (with `SplitP1KeepLast`, `LeafSwapCrash`, `RetryRemoveLo`, `CompactRedist`, `CompactMerge`) |
| `OvfScanResume.tla` | range scan whose OID buffer fills inside a non-unique key and resumes by `anchor` while concurrent inserts (`keep_last` splits), removals, leaf swaps, crash/retry, and COMPACT run |
| `OvfDirChainTrace.tla` | trace validation of two recorded instrumented-head runs (`Direct` + `Split` with `keep_last=1`) and three negative trace-rejection cfgs |

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | After a crash between the two halves of the leaf swap, a retried removal (`Retry`), even after subsequent inserts, removals, `keep_last` splits, COMPACT, or further swaps, finds D (`Last(chain[1])` or `leaf`) and removes it without losing or duplicating entries | `CBRD-28214` / PR #8714 commit `59b5ba78c3` + `f1aa700021`; `btree_ovf_find_swap_leftover` (`btree.c:13906`) |
| C2 | The overflow chain stays internally sorted per page (`InPageSorted`), all non-leftover objects across pages stay globally OID-ordered (`SortedButPending` / `InvRegularOrdered`), and every leftover > `sep(chain[2])` remains at `Last(chain[1])` (`LeftoverAtFirstEnd`) including across `PageCap = 2` (`split_at = MIN(split_at, num_objects - 2)`) and COMPACT | PR #8714 `btree_ovf_dir_grow_chain` (`keep_last`, `btree.c:15102`), CBRD-27973 COMPACT guard (`btree.c:16025`) |
| C3 | Every non-leftover object in the chain stays routable through directory lookup alone (`Routable`), without fallback walk | `OvfDirChain` base C1/C2 + `Find` |
| C4 | No object is lost or duplicated across structural changes, leaf swaps, crash/retry, or COMPACT (`Content`) | `OvfDirChain` base C4 |
| C5 | A removal lookup miss on a rolled-back DELETE / key-changing UPDATE (MVCC `delid` mismatch) inspects no extra pages past page 1 (`MissRemove`, `walk_on_miss` absent) instead of walking `chain[1]..(routed - 1)` | `CBRD-28214` problem statement & PR #8714 goal (`NoBad`) |
| C6 | An interrupted range scan (`OvfScanResume`) returns every snapshot-visible object across the key and overflow chain (including splits with `keep_last` while suspended) exactly once (`NoDup`, `ExactlyOnce`, `NoResumeError`) and finishes (`ScanFinishes`) | `OvfScanResume` base + PR #8714 interaction check |

## Refinement map (model -> code, head `f1aa700021`)

Every writer holds the key's leaf WRITE latch for its full step; an interrupted range scan holds the leaf READ latch per iteration and releases it while suspended (`spc = "susp"`).

| Model | Code (head `f1aa700021`) | Step granularity / correspondence |
|---|---|---|
| `FindSwapLeftover(o)` | `btree_ovf_find_swap_leftover` (`btree.c:13906`) | fixes `first_ovf_vpid`, reads last object of slot-1 record, checks `BTREE_OID_HAS_MVCC_INSID_AND_DELID` and `btree_find_oid_does_mvcc_info_match` |
| `NextSep(d, i)` | `btree_ovf_dir_next_separator` (`btree.c:13962`) | returns next separator in `dir[d][i+1]` or across dir page boundary `dir[d+1][1]` |
| `FindRemove(o)` | `btree_ovf_dir_find_oid` (`btree.c:14036`) | when purpose is swap-leftover removable and `!BTREE_IS_UNIQUE`, calls `btree_ovf_find_swap_leftover` first (`chain[1]` last object), else runs `btree_ovf_dir_locate` + step-back (`Find`); no forward chain walk |
| `Grow(o, ci, d, i)` | `btree_ovf_dir_grow_chain` (`btree.c:15102`) | sets `keep_last` on `dir[1][1]` split when `Last(s) > next_sep`, caps `split_at = MIN(split_at, num_objects - 2)`, keeps `Last(s)` at end of `chain[1]`, sets `sep` strictly from `q_record` (`upS`), routes `o` via `o < sep` (`btree_insert_object_ordered_by_oid`) |
| `LeafDel` + `CrashRecover` + `SwapDone` | `btree_replace_first_oid_with_ovfl_oid` (`btree.c:11614`) + `btree_record_replace_object` (`btree.c:39546`) | two durable halves: replace `Last(chain[1])` into leaf + insert deleted `o` into `chain[1]` in OID order, sysop commit (`CrashRecover` splits here), then physical delete of `o` (`SwapDone`) |
| `Retry(o)` | `btree_key_delete_remove_object` (`btree.c:37385`) | checks `leaf` first, else calls `FindRemove(o)` under leaf WRITE latch |
| `PullAt(ci, n)` | `btree_ovf_compact_chain` (`btree.c:15839`) | includes `cur_last_oid <= next_first_oid` guard (`btree.c:16025`) preventing pulls across an out-of-order leftover |

## Fault model

| Fault | Modeled as |
|---|---|
| Error return (`pgbuf_fix`, I/O error) | Not modeled: `btree_ovf_find_swap_leftover` / `btree_ovf_dir_next_separator` unfix fixed buffers and propagate error status up to caller |
| Interrupt / query cancel | Ends scan iteration before resume (`ScanFinishes` assumes uncancelled progress) |
| Lock / conditional latch timeout | Not applicable: overflow chain operations run unconditionally under leaf latch (`PGBUF_UNCONDITIONAL_LATCH`) |
| Crash / `kill -9` between swap halves | Modeled explicitly via `CrashSwap = TRUE` (`LeafDel` sets `pend = <<o>>`; `CrashRecover` moves `o` to `stale`; `Retry` runs at arbitrary later time after inserts/deletes/splits/COMPACT/swaps) |
| Rollback / MVCC mismatch miss | Modeled via `MissRemove`: non-live object with OID matching chain triggers lookup; measures `walk_on_miss` under `DFix = "walk"` vs `"first_end"` |
| Concurrent DML & COMPACT | Interleaved arbitrarily at `Idle` boundaries in `OvfDirChain` (`Compact = TRUE` in `crash-swap`, `crash-swap-reuse`, `scale-crash-swap`) and between scan chunks in `OvfScanResume` |
| Checkpoint / HA / unique index | Not applicable / out of scope (`!BTREE_IS_UNIQUE` guard; unique indexes use distinct single-version rules) |

## Mutants

| cfg | Mutation | Expected violation | Kills |
|---|---|---|---|
| `OvfDirChain.mutant-no-keep-last.cfg` | `Mutant = "no_keep_last"` (`keep_last` disabled on page-1 split) | `RetryFindable` | C1, C2 |
| `OvfDirChain.mutant-no-leftover-check.cfg` | `DFix = "none"` (no `FindSwapLeftover`, no walk) | `RetryFindable` | C1 |
| `OvfDirChain.mutant-no-min-split-at.cfg` | `Mutant = "no_min_split_at"` (omits `MIN(split_at, num_objects - 2)` at `PageCap = 2`, leaving `q_record` empty) | `NoBad` | C2 |
| `OvfDirChain.mutant-no-compact-guard.cfg` | `Mutant = "no_compact_guard"` (omits `cur_last_oid <= next_first_oid`) | `InPageSorted` | C2 |
| `OvfDirChain.mutant-no-catch-all.cfg` | `Mutant = "no_catch_all"` (entry `(1,1)` compared as separator) | `Routable` | C3 |
| `OvfDirChain.mutant-no-step-back.cfg` | `Mutant = "no_step_back"` (lookup stops without step-back) | `Routable` | C3 |
| `OvfDirChain.mutant-swap-keep.cfg` | `Mutant = "swap_keep"` (swap fails to remove displaced object from page 1) | `Content` | C4 |
| `OvfDirChain.mutant-merge-base-walk.cfg` | `DFix = "walk"` (merge-base `8e052e99c5` walks prefix pages on miss) | `NoBad` | C5 |
| `OvfScanResume.mutant-anchor-processed.cfg` | `SMutant = "anchor_processed"` (anchor tracks last processed OID) | `ExactlyOnce` | C6 |
| `OvfScanResume.mutant-resume-blocked.cfg` | `SMutant = "resume_blocked"` (`SResume` disabled while leaf occupied) | `liveness` | C6 |

## Witnesses

| cfg | Reached event / state |
|---|---|
| `OvfDirChain.witness-leftover-hit.cfg` | `Retry` finds crash-left D via `FindSwapLeftover` on page 1 (`NoLeftoverHit` violated) |
| `OvfDirChain.witness-keep-last.cfg` | Page-1 split preserves leftover D at `Last(chain[1])` (`NoKeepLast` violated) |
| `OvfDirChain.witness-keep-last-nextdir.cfg` | Page-1 split uses cross-directory-page `NextSep` (`i = Len(dir[1])`) with `keep_last` (`NoKeepLastNextDir` violated) |
| `OvfDirChain.witness-compact-with-leftover.cfg` | `COMPACT` runs cleanly in a state holding a leftover on page 1 (`NoCompactWithLeftover` violated) |
| `OvfDirChain.witness-miss-past-first.cfg` | `MissRemove` misses on an OID routed past page 1 (`NoMissPastFirst` violated) |
| `OvfScanResume.witness-keep-last-while-susp.cfg` | Range scan suspends (`spc = "susp"`), writer splits page 1 with `keep_last`, scan resumes cleanly (`NoKeepLastWhileSusp` violated) |
| `OvfDirChainTrace.witness-trace-direct.cfg` | Replays live CS optdebug crash+retry run 1 (`Direct`, depth 4) |
| `OvfDirChainTrace.witness-trace-split.cfg` | Replays live CS optdebug crash + 1,112 inserts + 4 splits (3 `keep_last=1`) + retry run 2 (`Split`, depth 47) |

## Dead expressions (pass cfgs)

TLC reports coverage per call site, so an operator body line appears dead at call sites disabled by a cfg's constants even while running at enabled call sites.

| Line | Cfgs | Why never evaluated |
|---|---|---|
| `OvfDirChain.tla:204` | all `OvfDirChain` pass cfgs | `RemoveObjAt` body at a call site excluded by `CrashSwap` (`LeafDel` lines 297-298 when `CrashSwap=TRUE`; `SwapDone`/`Retry` when `CrashSwap=FALSE`); the same lines run at `Remove` / enabled call sites |
| `OvfDirChain.tla:205` | all `OvfDirChain` pass cfgs | same as `204` |
| `OvfDirChain.tla:206` | all `OvfDirChain` pass cfgs | same as `204` |
| `OvfDirChain.tla:209` | all `OvfDirChain` pass cfgs | same as `204` |
| `OvfDirChain.tla:210` | all `OvfDirChain` pass cfgs | same as `204` |
| `OvfDirChain.tla:211` | all `OvfDirChain` pass cfgs | same as `204` |
| `OvfDirChain.tla:212` | all `OvfDirChain` pass cfgs | same as `204` |
| `OvfDirChain.tla:213` | all `OvfDirChain` pass cfgs | same as `204` |
| `OvfDirChain.tla:214` | all `OvfDirChain` pass cfgs | same as `204` |
| `OvfDirChain.tla:215` | all `OvfDirChain` pass cfgs | same as `204` |
| `OvfDirChain.tla:216` | all `OvfDirChain` pass cfgs | same as `204` |
| `OvfDirChain.tla:283` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | `LeafDel` with empty chain at `Retry` call site (`Retry` disabled when `CrashSwap=FALSE`) |
| `OvfDirChain.tla:286` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | `LeafDel` swap body at `Retry` call site (`Retry` disabled when `CrashSwap=FALSE`) |
| `OvfDirChain.tla:290` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | `LeafDel` crash-swap half (`CrashSwap=TRUE` only) |
| `OvfDirChain.tla:291` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | same as `290` |
| `OvfDirChain.tla:292` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | same as `290` |
| `OvfDirChain.tla:293` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | same as `290` |
| `OvfDirChain.tla:295` | all `OvfDirChain` pass cfgs | `Mutant = "swap_keep"` branch (reached by `mutant-swap-keep`) |
| `OvfDirChain.tla:296` | all `OvfDirChain` pass cfgs | same as `295` |
| `OvfDirChain.tla:298` | all `OvfDirChain` pass cfgs | `LeafDel` non-crash branch (`CrashSwap=FALSE` only) at `Retry`/`CrashSwap=TRUE` excluded sites |
| `OvfDirChain.tla:308` | all `OvfDirChain` pass cfgs | violation ghost `"unknown_key"` in `Remove`: regular lookup never misses (`Routable`, C3) |
| `OvfDirChain.tla:309` | all `OvfDirChain` pass cfgs | same as `308` |
| `OvfDirChain.tla:328` | `OvfDirChain`, `scale-page-cap-3`, `crash-swap`, `crash-swap-cap2`, `scale-crash-swap` | `MissRemove` (`ModelMiss=FALSE` in those cfgs; `ModelMiss=TRUE` runs in `miss-cost` and `crash-swap-reuse`) |
| `OvfDirChain.tla:329` | same as `328` | same as `328` |
| `OvfDirChain.tla:330` | same as `328` | same as `328` |
| `OvfDirChain.tla:337` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | `SwapDone` (`CrashSwap=TRUE` only) |
| `OvfDirChain.tla:338` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | same as `337` |
| `OvfDirChain.tla:344` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | `CrashRecover` (`CrashSwap=TRUE` only) |
| `OvfDirChain.tla:345` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | same as `344` |
| `OvfDirChain.tla:346` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | same as `344` |
| `OvfDirChain.tla:347` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | same as `344` |
| `OvfDirChain.tla:353` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | `Retry` (`CrashSwap=TRUE` only) |
| `OvfDirChain.tla:355` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | same as `353` |
| `OvfDirChain.tla:358` | all `OvfDirChain` pass cfgs | violation ghost `"crash_swap_lost"` in `Retry`: leftover is never lost under `DFix = "first_end"`; fired in `mutant-no-leftover-check` and `mutant-no-keep-last` |
| `OvfDirChain.tla:359` | all `OvfDirChain` pass cfgs | same as `358` |
| `OvfDirChain.tla:362` | `OvfDirChain`, `miss-cost`, `scale-page-cap-3` | `Retry` post-removal branch (`CrashSwap=TRUE` only) |
| `OvfDirChain.tla:377` | `OvfDirChain.crash-swap-cap2` | `PullAt` body (`Compact=FALSE` in cap2 crash cfg; `Compact=TRUE` runs in `OvfDirChain`, `crash-swap`, `crash-swap-reuse`, `scale-crash-swap`, `scale-page-cap-3`) |
| `OvfDirChain.tla:378` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfDirChain.tla:379` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfDirChain.tla:380` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfDirChain.tla:381` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfDirChain.tla:382` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfDirChain.tla:383` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfDirChain.tla:384` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfDirChain.tla:385` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfDirChain.tla:386` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfDirChain.tla:387` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfDirChain.tla:388` | `OvfDirChain.crash-swap-cap2` | same as `377` |
| `OvfScanResume.tla:97` | `OvfScanResume` pass cfgs | `SResume` `rp[1] = Freed` (`"resume_freed_page"`), reached only under `SMutant = "page_resume"` |
| `OvfScanResume.tla:98` | `OvfScanResume` pass cfgs | same as `97` |
| `OvfScanResume.tla:99` | `OvfScanResume` pass cfgs | same as `97` |
| `OvfScanResume.tla:110` | `OvfScanResume` pass cfgs | `RemoveSwapFirst` body, enabled only when `Fix = "swap_first"` (`OvfDirChain`'s `LeafDel` swap-last is fixed) |
| `OvfScanResume.tla:111` | `OvfScanResume` pass cfgs | same as `110` |
| `OvfScanResume.tla:113` | `OvfScanResume` pass cfgs | same as `110` |

## Bounds and limits

- `OvfDirChain` main (`OrderSpec`): `NOid = 3, NVer = 2, PageCap = 2, DirCap = 2, CrashSwap = FALSE, Compact = TRUE, ModelMiss = FALSE`.
- `OvfDirChain.miss-cost`: `NOid = 3, NVer = 2, PageCap = 2, DirCap = 2, CrashSwap = FALSE, Compact = TRUE, ModelMiss = TRUE`.
- `OvfDirChain.crash-swap`: `NOid = 5, NVer = 1, PageCap = 3, DirCap = 2, CrashSwap = TRUE, Compact = TRUE, ModelMiss = FALSE`.
- `OvfDirChain.crash-swap-reuse`: `NOid = 3, NVer = 2, PageCap = 3, DirCap = 2, CrashSwap = TRUE, Compact = TRUE, ModelMiss = TRUE`.
- `OvfDirChain.crash-swap-cap2`: `NOid = 5, NVer = 1, PageCap = 2, DirCap = 2, CrashSwap = TRUE, Compact = FALSE, ModelMiss = FALSE` (exercises `split_at = MIN(split_at, num_objects - 2) = 0`).
- `OvfDirChain.scale-crash-swap`: `NOid = 6, NVer = 1, PageCap = 3, DirCap = 2, CrashSwap = TRUE, Compact = TRUE, ModelMiss = FALSE`.
- `OvfDirChain.scale-page-cap-3`: `NOid = 3, NVer = 2, PageCap = 3, DirCap = 2, CrashSwap = FALSE, Compact = TRUE, ModelMiss = FALSE`.
- `OvfOrder`: `MaxP = 3`, 2 OIDs x 2 versions; `OvfOrder.scale-4-pages`: `MaxP = 4`, 3 OIDs x 2 versions.
- `OvfLeftoverInd`: Apalache inductive check (`--cinit=CInit --length=1`), `MaxP = 4` pages, unbounded `Int` OID domain.
- `OvfScanResume`: `NOid = 4, NVer = 1, PageCap = 2, DirCap = 2` (base + `liveness`); `crash-keep-last`: `NOid = 5, NVer = 1, PageCap = 2, DirCap = 2, CrashSwap = TRUE`; `scale-versions`: `NOid = 3, NVer = 2, PageCap = 3, DirCap = 2`.

## Trace validation

- Scratch worktree on `f1aa700021` (removed after capture), optdebug build, CS port 1707 (`traces/trace2data.py`).
- Run 1 (`trace-run1-direct.log`): `Swap(0|4676|61, 0|4687|138, page=0|4739) -> CrashAfterSwap -> FindLeftover(found=1, page=0|4739, purpose=10)`, `checkdb rc=0`, `idx_cnt=heap_cnt=1915`. Rejected when crash dropped (`reject-no-crash`) or page mutated to page 2 (`reject-wrong-page`).
- Run 2 (`trace-run2-split.log`): `Swap(0|6153|36, 0|6163|168, page=0|6215) -> CrashAfterSwap -> 1,112 AppendOvf + 4 Splits (3x keep_last=1: 2x to_low=1, 1x to_low=0) -> FindLeftover(found=1, page=0|6215, purpose=10)`, `checkdb rc=0`, `KeyDump` verified 3,030 post-retry objects across 7 pages. Rejected against `Mutant="no_keep_last"` (`reject-split-no-keep-last`).

## Counterexamples

None on passing head configurations (`OvfDirChain`, `OvfLeftoverInd`, `OvfOrder`, `OvfScanResume`, `OvfDirChainTrace`).

## Result

Run dir: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/leafswap-first-end-20261125-175932-1215675` (`RESULT: OK`, 35/35 configs passed, 0 unexplained dead expressions).

Spec sha256 (at `RESULT: OK`):
- `OvfDirChain.tla`: `be79878a7a736be050ebb122d039b346219088e7fda0964fb08f65d743a33498`
- `OvfDirChainTrace.tla`: `f72e75ee1d7ac6d9195bd9e35c9d7dbd5df75937182d9b98d5eb10e5d64269e6`
- `OvfDirChainTraceData.tla`: `c9ced65997b3407e363575812ecd7fcd457747ad19e14750821da3a64eb69e45`
- `OvfLeftoverInd.tla`: `95deb122bc95e9d1cc632f5e839fe083425013d9dd5e22c747547010d9e654bd`
- `OvfOrder.tla`: `51346bdb67d03e62042e995333687aa8384a5b26e88e27f35c86e488577e983b`
- `OvfScanResume.tla`: `3e89f489f2dd3dc1ba385d0388efb30a91c82d0a87d28ffc420d1d1c94bd59cf`

| cfg | Outcome | States (gen / distinct) | Depth | Time |
|---|---|---|---|---|
| `OvfDirChain` | `PASS` (`pass`) | `1064087 / 147845` | 33 | 151s |
| `OvfDirChain.crash-swap` | `PASS` (`pass`) | `156011 / 34835` | 30 | 4s |
| `OvfDirChain.crash-swap-cap2` | `PASS` (`pass`) | `384432 / 96625` | 39 | 8s |
| `OvfDirChain.crash-swap-reuse` | `PASS` (`pass`) | `6927095 / 1197253` | 40 | 89s |
| `OvfDirChain.miss-cost` | `PASS` (`pass`) | `1178671 / 147845` | 33 | 20s |
| `OvfDirChain.scale-crash-swap` | `PASS` (`pass`) | `8225427 / 1487815` | 41 | 105s |
| `OvfDirChain.scale-page-cap-3` | `PASS` (`pass`) | `196027 / 27511` | 24 | 7s |
| `OvfDirChain.mutant-merge-base-walk` | `PASS` (`violation NoBad`) | `712 / 326` | 6 | 1s |
| `OvfDirChain.mutant-no-catch-all` | `PASS` (`violation Routable`) | `4504 / 1673` | 8 | 2s |
| `OvfDirChain.mutant-no-compact-guard` | `PASS` (`violation InPageSorted`) | `4406 / 1791` | 11 | 2s |
| `OvfDirChain.mutant-no-keep-last` | `PASS` (`violation RetryFindable`) | `14721 / 6529` | 10 | 3s |
| `OvfDirChain.mutant-no-leftover-check` | `PASS` (`violation RetryFindable`) | `1886 / 861` | 10 | 2s |
| `OvfDirChain.mutant-no-min-split-at` | `PASS` (`violation NoBad`) | `3634 / 1892` | 10 | 2s |
| `OvfDirChain.mutant-no-step-back` | `PASS` (`violation Routable`) | `453 / 185` | 5 | 2s |
| `OvfDirChain.mutant-swap-keep` | `PASS` (`violation Content`) | `116 / 82` | 5 | 1s |
| `OvfDirChain.witness-compact-with-leftover` | `PASS` (`violation NoCompactWithLeftover`) | `3223 / 1432` | 10 | 2s |
| `OvfDirChain.witness-keep-last` | `PASS` (`violation NoKeepLast`) | `18708 / 8414` | 11 | 3s |
| `OvfDirChain.witness-keep-last-nextdir` | `PASS` (`violation NoKeepLastNextDir`) | `54277 / 23635` | 10 | 5s |
| `OvfDirChain.witness-leftover-hit` | `PASS` (`violation NoLeftoverHit`) | `5479 / 2316` | 12 | 3s |
| `OvfDirChain.witness-miss-past-first` | `PASS` (`violation NoMissPastFirst`) | `780 / 425` | 7 | 2s |
| `OvfDirChainTrace.witness-trace-direct` | `PASS` (`violation TraceNotDone`) | `4 / 4` | 4 | 4s |
| `OvfDirChainTrace.witness-trace-split` | `PASS` (`violation TraceNotDone`) | `47 / 47` | 47 | 19s |
| `OvfDirChainTrace.reject-no-crash` | `PASS` (`pass`) | `2 / 2` | 2 | 3s |
| `OvfDirChainTrace.reject-split-no-keep-last` | `PASS` (`pass`) | `3 / 3` | 3 | 3s |
| `OvfDirChainTrace.reject-wrong-page` | `PASS` (`pass`) | `3 / 3` | 3 | 3s |
| `OvfOrder` | `PASS` (`pass`) | `4498 / 201` | 6 | 1s |
| `OvfOrder.scale-4-pages` | `PASS` (`pass`) | `167025 / 3460` | 10 | 4s |
| `OvfScanResume` | `PASS` (`pass`) | `11102 / 4274` | 23 | 3s |
| `OvfScanResume.crash-keep-last` | `PASS` (`pass`) | `3339460 / 1082922` | 44 | 46s |
| `OvfScanResume.liveness` | `PASS` (`pass`) | `11102 / 4274` | 23 | 28s |
| `OvfScanResume.scale-versions` | `PASS` (`pass`) | `3886119 / 1049627` | 30 | 45s |
| `OvfScanResume.mutant-anchor-processed` | `PASS` (`violation ExactlyOnce`) | `13703 / 9168` | 7 | 3s |
| `OvfScanResume.mutant-resume-blocked` | `PASS` (`liveness`) | `127020 / 54465` | 24 | 5s |
| `OvfScanResume.witness-keep-last-while-susp` | `PASS` (`violation NoKeepLastWhileSusp`) | `23280 / 13923` | 9 | 3s |
| `OvfLeftoverInd.apalache-indinv` | `PASS` (`pass`) | Apalache `--cinit=CInit --length=1` | `MaxP=4`, unbounded `Int` | 92s |
