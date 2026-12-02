# TLA+ Verification Map: PR #8714 (CBRD-28214)

Verification of `CUBRID/cubrid#8714` (HEAD `f1aa70002148460bfcf3a5d2880a4db6b50e9290`, merge-base `8e052e99c508141dbdd6dc338b65e437e31d756a`), replacing the CBRD-27973 miss-time overflow chain walk in `btree_ovf_dir_find_oid ()` with constant-work swap-leftover lookup (`btree_ovf_find_swap_leftover ()`) and split-time preservation (`keep_last` in `btree_ovf_dir_grow_chain ()`).

## Claims

| ID | Claim (Falsifiable) | Source |
|---|---|---|
| C1 | A leaf swap places the relocated object at `Last(chain[1])` until step 2 or post-crash retry removes it, and every removal lookup on that object finds it via `btree_ovf_find_swap_leftover ()` (`RetryFindable`, `LeftoverAtFirstEnd`). | `src/storage/btree.c`: `btree_ovf_find_swap_leftover ()`, `btree_replace_first_oid_with_ovfl_oid ()`, PR #8714 description, JIRA `CBRD-28214` |
| C2 | Splitting page 1 keeps an out-of-order swap leftover (`last_oid > next_sep`) at `Last(chain[1])` via `keep_last = TRUE` and `split_at = MIN(num_objects / 2, num_objects - 2)`, preserving non-leftover OID ordering, directory routing, and `OvfOrder!Spec` (`SortedButPending`, `DirMatch`, `DirSorted`, `Routable`, `Shape`). | `src/storage/btree.c`: `btree_ovf_dir_grow_chain ()`, `btree_ovf_dir_next_separator ()` |
| C3 | `btree_ovf_compact_chain ()` never pulls or merges page 2 behind page 1 while `cur_last_oid > next_first_oid`, so a leftover stays at `Last(chain[1])` and directory separators remain valid (`Content`, `NoBad`, `Routable`). | `src/storage/btree.c`: `btree_ovf_compact_chain ()` |
| C4 | A removal lookup that misses on an object belonging to page 2+ (e.g., vacuuming a rolled-back DELETE whose delid was cleared) reads zero extra chain-walk pages beyond page 1 + directory-routed lookup (`MissCostBound`: `missWalkPages = 0`). | `CBRD-28214`, `src/storage/btree.c`: `btree_ovf_dir_find_oid ()` |
| C5 | A suspended range scan with `anchor = bts->O_last_oid` (protected by `btree_compact_leaf_has_stable_object ()` and snapshot pinning) resumes without duplicates, skipped visible rows, or livelock across swaps, crashes, `keep_last` splits, and compaction (`NoDup`, `ExactlyOnce`, `ScanFinishes`). | `src/storage/btree.c`: `btree_range_scan_select_visible_oids ()`, `btree_range_scan_resume ()`, `btree_compact_leaf_has_stable_object ()` |

## Refinement Map

| Model Element | Code Symbol (`src/storage/btree.c`) | Protection / Atomicity Rationale |
|---|---|---|
| `leaf` | Leaf slot B+tree record objects before `ovfl` VPID | Read/updated under leaf page `PGBUF_LATCH_READ`/`WRITE`. |
| `chain`, `data`, `hdr` | Overflow chain pages linked by `next_vpid`, slot-1 packed OID array, `BTREE_OVF_DIR_HEADER` | Fixed in leaf -> page1 -> ... -> pageK -> dir latch order; single-step model update matches durable log/sysop step. |
| `dir` | Multi-page separator directory (`BTREE_OVF_DIR_ENTRY` list via `dir_vpid`) | Updated atomically inside `btree_ovf_dir_grow_chain ()` and `btree_ovf_compact_chain ()` system operations. |
| `pend`, `stale` | Window between `log_sysop_commit ()` of Swap step 1 and `btree_overflow_remove_object ()` step 2 in `btree_replace_first_oid_with_ovfl_oid ()` | Split explicitly into `LeafDel` (step 1) and `SwapDone` / `CrashRecover` (step 2 or crash before step 2). |
| `missWalkPages` | Ghost counter incremented if any pre-routed page `1..ri-1` is walked after a removal miss (`btree_ovf_dir_find_oid ()`) | Equals 0 under PR #8714 (`DFix = "leftover_end"`), >0 on merge-base (`DFix = "walk"`). |
| `Insert` | `btree_ovf_dir_append_object ()`, `btree_ovf_dir_grow_chain ()`, `btree_ovf_dir_next_separator ()` | Acquires chain write latches, splits/grows under `log_sysop_start ()`/`btree_insert_sysop_end ()`. |
| `Remove`, `Retry` | `btree_key_delete_remove_object ()` -> `btree_ovf_dir_find_oid ()` -> `btree_ovf_find_swap_leftover ()` -> `btree_overflow_remove_object ()` | Checks `Last(first_ovf_page)` when removal purpose sees directory header; then routes via `btree_ovf_dir_locate ()` + backward same-OID step. |
| `LeafDel`, `SwapDone`, `CrashRecover` | `btree_replace_first_oid_with_ovfl_oid ()` + recovery | Step 1 commits via `log_sysop_commit ()`; crash leaves deleted OID in `stale` at `Last(chain[1])` for retry. |
| `RemoveMiss` | `btree_vacuum_object ()` on a rolled-back DELETE (`BTREE_OP_DELETE_VACUUM_OBJECT`) | Fixes `first_ovf_page` (already required to read `dir_hdr`), checks leftover miss in O(1), routes via directory, returns `NOT_FOUND` with 0 walk pages. |
| `PullAt` | `btree_ovf_compact_chain ()`, `btree_ovf_compact_pull ()` | Guarded by `OID_GT(&cur_last_oid, &next_first_oid)` (`num_move = 0`) and `OID_LT(&prev_oid, &boundary_oid)`. |
| `SStart`, `SResume`, `spc`, `anchor` | Range scan `btree_range_scan_select_visible_oids ()` / `btree_range_scan_resume ()` | `spc = "susp"` drops latches with `anchor = bts->O_last_oid` (last accepted visible OID); `Env` guards `Pull` per `btree_compact_leaf_has_stable_object ()` and forbids `Remove` of `vis` rows. |

## Fault Table

| Fault Category | Modeled / N/A | Rationale & Code Grounding |
|---|---|---|
| Error return | N/A | Write helpers (`btree_ovf_dir_grow_chain`, `btree_ovf_compact_chain`) execute inside `log_sysop_start`; errors run `log_sysop_abort` rolling back all page mutations atomically. |
| Interrupt / query cancel | N/A | Page-level B+tree structural updates run to completion under latches; scan suspension between `SStart`/`SResume` models arbitrary pause/yield windows. |
| Lock timeout / deadlock victim | Modeled (abort before swap) | Any abort before `LeafDel` is a no-op on chain state; note pre-existing behavior in Fault "Crash / `kill -9`" for physical deletes. |
| Conditional latch failure | N/A | Directory lookup, grow, compact, and swap use `PGBUF_UNCONDITIONAL_LATCH` in strict top-down chain order. |
| OOM / allocation failure | Modeled (`Compact`, error abort) | Swap steps intentionally allocate zero overflow pages; `Grow` aborts cleanly via `log_sysop_abort` if allocation fails. |
| Crash / `kill -9` | Modeled (`CrashSwap`, `pend` -> `stale`) | Modeled between Swap step 1 `log_sysop_commit ()` (`btree.c:11748`) and step 2 `btree_overflow_remove_object ()` (`btree.c:11755`). Pre-existing gap (P12, present at merge-base `8e052e99c`): under `BTREE_OP_DELETE_OBJECT_PHYSICAL` (SA mode, non-MVCC classes, in-place update, `BU_LOCK`), an uncommitted transaction crash after step 1 rolls back the heap delete while step 1 stays committed, stranding a live OID at `Last(chain[1])` missed by `BTREE_OP_CHECK_KEY_OID` / `BTREE_OP_INSERT_MVCC_DELID` (outside removal switch). |
| Spurious wakeup | N/A | No condition-variable waits in overflow directory paths. |
| Concurrent DML | Modeled (`Insert`, `Remove`) | Interleaves arbitrarily between `SStart`/`SResume` and between crash/retry. |
| Vacuum | Modeled (`Remove`, `RemoveMiss`, `Retry`) | `Remove(o)` excludes `vis` while scan snapshot is active; `RemoveMiss` exercises rolled-back delid misses. |
| Checkpoint / page flush / replacement | N/A | WAL forces redo log records of step 1 (`log_sysop_commit`) before durable page flush (`CrashRecover` preserves durable post-swap state). |
| HA log apply | Modeled indirectly | Replayed redo records execute the same physical record replacements/splits tracked by the state machine. |
| Nested statement (SP SQL snapshot) | N/A | `OvfScanResume` snapshot `vis` represents the statement's immutable MVCC snapshot per scan execution. |

## Mutants

| Mutant Config | Claim | Mutation Injected | Expected Outcome |
|---|---|---|---|
| `OvfLeftover.mutant-no-leftover-check.cfg` | C1 | `DFix = "none"` (skip `btree_ovf_find_swap_leftover`) | Violation `RetryFindable` |
| `OvfLeftover.mutant-swap-keep.cfg` | C1 | `Mutant = "swap_keep"` (keep swapped object on chain) | Violation `Content` |
| `OvfLeftover.mutant-no-keep-last.cfg` | C2 | `Mutant = "no_keep_last"` (split moves leftover to page 2) | Violation `RetryFindable` |
| `OvfLeftover.mutant-no-min-split.cfg` | C2 | `Mutant = "no_min_split"` (omit `MIN(half, num - 2)`) | Violation `Shape` |
| `OvfLeftover.mutant-skip-next-dir.cfg` | C2 | `Mutant = "skip_next_dir"` (omit next dir page separator lookup) | Violation `DirSorted` |
| `OvfLeftover.mutant-no-catch-all.cfg` | C2 | `Mutant = "no_catch_all"` (entry 0 treated as normal lower bound) | Violation `Routable` |
| `OvfLeftover.mutant-grow-right-any.cfg` | C2 | `Mutant = "grow_right_any"` (grow right when `oid <= last_oid`) | Violation `Sorted` |
| `OvfLeftover.mutant-no-step-back.cfg` | C2 | `Mutant = "no_step_back"` (omit backward same-OID step) | Violation `Routable` |
| `OvfLeftover.mutant-no-set-sep.cfg` | C2 | `Mutant = "no_set_sep"` (omit `SetSep` on partial compaction pull) | Violation `Routable` |
| `OvfLeftover.mutant-no-compact-guard.cfg` | C3 | `Mutant = "no_compact_guard"` (allow compact pull over leftover) | Violation `Routable` |
| `OvfLeftover.mutant-merge-base-walk.cfg` | C4 | `DFix = "walk"` (merge-base `8e052e99c` fallback walk) | Violation `MissCostBound` |
| `OvfScanResume.mutant-anchor-processed.cfg` | C5 | `SMutant = "anchor_processed"` (advance anchor to processed invisible OID) | Violation `ExactlyOnce` |
| `OvfScanResume.mutant-resume-blocked.cfg` | C5 | `SMutant = "resume_blocked"` (block resume while leaf non-empty) | Liveness failure `ScanFinishes` |

## Witnesses

| Witness Config | Property Violated (Reachability Proof) |
|---|---|
| `OvfLeftover.witness-leftover-hit.cfg` | `NoLeftoverHit`: post-crash retry hits `btree_ovf_find_swap_leftover ()` on page 1 |
| `OvfLeftover.witness-keep-last.cfg` | `NoKeepLast`: page 1 splits while holding a crash leftover (`keep_last = TRUE`) |
| `OvfLeftover.witness-keep-last-nextdir.cfg` | `NoKeepLastNextDir`: `keep_last` reads `next_sep` across directory page boundary |
| `OvfLeftover.witness-miss-no-walk.cfg` | `NoMissPastFirst`: removal miss past page 1 completes with 0 walk pages |
| `OvfLeftover.witness-compact-with-leftover.cfg` | `NoCompactWithLeftover`: compaction merges/pulls another pair while a leftover sits on page 1 |
| `OvfScanResume.witness-keep-last-while-susp.cfg` | `NoKeepLastWhileSusp`: `keep_last` split happens on page 1 while scan is suspended (`NOid = 5`) |

## Dead Expressions

- `OvfLeftover.tla:201`, `OvfLeftover.tla:202`, `OvfLeftover.tla:203`, `OvfLeftover.tla:206`, `OvfLeftover.tla:207`, `OvfLeftover.tla:208`, `OvfLeftover.tla:209`, `OvfLeftover.tla:210`, `OvfLeftover.tla:211`, `OvfLeftover.tla:212`, `OvfLeftover.tla:213`: `RemoveObjAt` single-page removal (`THEN`) and multi-object removal (`ELSE`) lines inside `LeafDel`'s non-crash `ELSE RemoveObjAt(...)` call site (line 293, not taken under `CrashSwap = TRUE` or `Retry` where `o \in leaf`).
- `OvfLeftover.tla:279`, `OvfLeftover.tla:283`, `OvfLeftover.tla:285`, `OvfLeftover.tla:286`, `OvfLeftover.tla:287`, `OvfLeftover.tla:288`: `LeafDel` leaf-only removal (`chain = <<>>`) and `CrashSwap = TRUE` branch inside `Retry`'s unreachable call site when `CrashSwap = FALSE`.
- `OvfLeftover.tla:290`, `OvfLeftover.tla:291`: `Mutant = "swap_keep"` branch in `LeafDel`; fires only in `OvfLeftover.mutant-swap-keep.cfg`.
- `OvfLeftover.tla:293`: `LeafDel` non-crash branch; fires in `CrashSwap = FALSE` configs (`OvfLeftover.cfg`, `scale-cap3`, `OvfScanResume.cfg`), inactive when `CrashSwap = TRUE`.
- `OvfLeftover.tla:302`, `OvfLeftover.tla:303`: `Remove` `"unknown_key"` violation ghost assignment; proved unreachable by `NoBad`.
- `OvfLeftover.tla:325`, `OvfLeftover.tla:326`, `OvfLeftover.tla:330`, `OvfLeftover.tla:331`, `OvfLeftover.tla:332`, `OvfLeftover.tla:333`, `OvfLeftover.tla:338`, `OvfLeftover.tla:340`, `OvfLeftover.tla:347`: `SwapDone`, `CrashRecover`, and `Retry` crash-recovery actions when `CrashSwap = FALSE` (`scale-cap3`, `OvfScanResume`, `liveness`, `scale-versions`); exercised in `crash`, `crash-cap2`, `crash-reuse`, `scale-crash`, and `OvfScanResume.crash-keep-last`.
- `OvfLeftover.tla:343`, `OvfLeftover.tla:344`: `Retry` `"crash_swap_lost"` violation ghost assignment; proved unreachable by `RetryFindable` / `NoBad` (fires in `mutant-no-leftover-check` and `mutant-no-keep-last`).
- `OvfLeftover.tla:360`, `OvfLeftover.tla:361`, `OvfLeftover.tla:362`, `OvfLeftover.tla:363`, `OvfLeftover.tla:364`, `OvfLeftover.tla:365`, `OvfLeftover.tla:366`, `OvfLeftover.tla:367`, `OvfLeftover.tla:368`, `OvfLeftover.tla:369`, `OvfLeftover.tla:370`, `OvfLeftover.tla:372`: `PullAt` compaction branches when `Compact = FALSE` in bounded crash/version scale configs (`crash-reuse`, `scale-crash`, `OvfScanResume.crash-keep-last`, `OvfScanResume.scale-versions`); exercised in `OvfLeftover.cfg`, `crash`, `crash-cap2`, `scale-cap3`, and `OvfScanResume.cfg`.

## Bounds and Limits

- TLC safety/crash/compact configs check `NOid <= 6`, `NVer <= 2`, `PageCap \in {2, 3}`, `DirCap = 2`.
- `OvfScanResume.crash-keep-last.cfg` uses `NOid = 5, Compact = FALSE` so `keep_last` triggers during scan suspension within 100s; `Compact = TRUE` with `NOid = 4` is checked in `OvfScanResume.cfg` and `OvfScanResume.liveness.cfg`.
- `OvfLeftoverIndA.apalache-indinv.cfg` proves `IndInv` (covering C1–C4: shape, disjointness, ordering, separator bounds, leftover placement, routability, zero miss walk) over **all symbolic integer `MaxOid >= 1`** (`1`-step induction over fixed `Pages == {1, 2, 3, 4}`).
- Liveness (`ScanFinishes`) and role-set sizes (`NVer`, `Pages`, `DirCap`) are verified inside TLC finite bounds only (`NOid = 4, PageCap = 2, DirCap = 2`); `TLAPS` was not requested by the user (`TLAPS 요청 없음`).

## Trace Validation

- **Engine build under test**: optdebug build of `CUBRID/cubrid#8714` HEAD `f1aa70002148460bfcf3a5d2880a4db6b50e9290` with additive-only `TLATRACE` instrumentation (`libcubrid.so.11.5` sha256 `910af5dd5f014f7bf2cdfbd28fb68714d66b5c1c9822ded647e99d22f3547539`, `libcubridsa.so.11.5` sha256 `e9af043007c7b663dc9b50be63314c22e0737bb39568dace5b679030facb18a9`), converted in exact file line order by `traces/trace2tla.py` into `OvfLeftoverTraceData.tla` and checked by `OvfLeftoverTrace.tla`.
- **Accepted traces**:
  - `OvfLeftoverTrace.witness-trace-direct.cfg` (`traces/direct.log`, 8 events from `DONT_REUSE_OID` run + `checkdb rc=0`): CS vacuum `Swap` -> `CrashAfterSwap` -> restart `LeftoverCheck(purpose=10, hit=1)` -> clean 3-page `KeyDump` -> `DirLookup` -> rolled-back delete `LeftoverCheck(hit=0)` + `DirLookup(found=0, pages_read=3)`.
  - `OvfLeftoverTrace.witness-trace-split.cfg` (`traces/split.log`, 5 events from `REUSE_OID` run + `checkdb rc=0`): CS vacuum `Swap` (`auto_restart_server=no`) -> `CrashAfterSwap` -> `csql -S --skip-vacuum` double `SplitKeepLast(keep_last=1, has_next=1, last_oid > next_sep)` -> `cubrid vacuumdb -S` `LeftoverCheck(purpose=10, hit=1)`.
- **Rejected corrupted traces (`expect: pass`)**:
  - `OvfLeftoverTrace.reject-no-crash.cfg`: drops `CrashAfterSwap` from `DirectTrace` (refused at `LeftoverCheck(hit=1)`).
  - `OvfLeftoverTrace.reject-wrong-keep-last.cfg`: flips `keep_last = 0` on `SplitKeepLast` in `SplitTrace` (refused on `leftoverPage`).
  - `OvfLeftoverTrace.reject-wrong-page.cfg`: alters `page` on `LeftoverCheck(hit=1)` in `DirectTrace` (refused on page mismatch).

## Counterexamples

- None on any head-variant config or trace witness.

## Result

- **Date**: 2026-11-26
- **Verdict**: `RESULT: OK` (0 failures across 38 TLC configs + 1 Apalache unbounded inductive check; `TLAPS 요청 없음`)
- **Run directory**: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/leafswap-leftover-agy-20261126-181256-2577596`
- **Instrumented trace build**: `CUBRID/cubrid#8714` HEAD `f1aa70002148460bfcf3a5d2880a4db6b50e9290` (`optdebug`), `libcubrid.so.11.5` sha256 `910af5dd5f014f7bf2cdfbd28fb68714d66b5c1c9822ded647e99d22f3547539`, `libcubridsa.so.11.5` sha256 `e9af043007c7b663dc9b50be63314c22e0737bb39568dace5b679030facb18a9`

| Config | Expect | Got | States (gen / distinct) | Depth | Time |
|---|---|---|---|---|---|
| `OvfLeftover` | `pass` | `pass` | `1612063 / 147845` | 33 | 807s |
| `OvfLeftover.crash` | `pass` | `pass` | `188231 / 34835` | 30 | 7s |
| `OvfLeftover.crash-cap2` | `pass` | `pass` | `837986 / 155711` | 35 | 29s |
| `OvfLeftover.crash-reuse` | `pass` | `pass` | `4124179 / 679757` | 41 | 125s |
| `OvfLeftover.scale-cap3` | `pass` | `pass` | `289525 / 27511` | 24 | 10s |
| `OvfLeftover.scale-crash` | `pass` | `pass` | `4760559 / 796530` | 42 | 130s |
| `OvfLeftover.mutant-grow-right-any` | `violation Sorted` | `violation Sorted` | `227 / 113` | 5 | 1s |
| `OvfLeftover.mutant-merge-base-walk` | `violation MissCostBound` | `violation MissCostBound` | `145 / 55` | 6 | 1s |
| `OvfLeftover.mutant-no-catch-all` | `violation Routable` | `violation Routable` | `3889 / 1167` | 7 | 3s |
| `OvfLeftover.mutant-no-compact-guard` | `violation Routable` | `violation Routable` | `1577 / 622` | 9 | 1s |
| `OvfLeftover.mutant-no-keep-last` | `violation RetryFindable` | `violation RetryFindable` | `26841 / 8918` | 10 | 3s |
| `OvfLeftover.mutant-no-leftover-check` | `violation RetryFindable` | `violation RetryFindable` | `639 / 296` | 9 | 2s |
| `OvfLeftover.mutant-no-min-split` | `violation Shape` | `violation Shape` | `5114 / 2034` | 9 | 1s |
| `OvfLeftover.mutant-no-set-sep` | `violation Sorted` | `violation Sorted` | `35711 / 6899` | 10 | 4s |
| `OvfLeftover.mutant-no-step-back` | `violation Routable` | `violation Routable` | `303 / 142` | 5 | 1s |
| `OvfLeftover.mutant-skip-next-dir` | `violation DirSorted` | `violation DirSorted` | `114590 / 35004` | 11 | 7s |
| `OvfLeftover.mutant-swap-keep` | `violation Content` | `violation Content` | `29 / 16` | 5 | 2s |
| `OvfLeftover.witness-compact-with-leftover` | `violation NoCompactWithLeftover` | `violation NoCompactWithLeftover` | `3453 / 1554` | 9 | 2s |
| `OvfLeftover.witness-keep-last-nextdir` | `violation NoKeepLastNextDir` | `violation NoKeepLastNextDir` | `463297 / 184192` | 10 | 15s |
| `OvfLeftover.witness-keep-last` | `violation NoKeepLast` | `violation NoKeepLast` | `9120 / 4423` | 8 | 2s |
| `OvfLeftover.witness-leftover-hit` | `violation NoLeftoverHit` | `violation NoLeftoverHit` | `1011 / 558` | 8 | 2s |
| `OvfLeftover.witness-miss-no-walk` | `violation NoMissPastFirst` | `violation NoMissPastFirst` | `197 / 88` | 6 | 1s |
| `OvfOrder` | `pass` | `pass` | `3118 / 141` | 7 | 1s |
| `OvfOrder.scale-4-pages` | `pass` | `pass` | `4498 / 201` | 7 | 2s |
| `OvfLeftoverInd` | `pass` | `pass` | `159190 / 5990` | 15 | 3s |
| `OvfLeftoverIndA.apalache-indinv` | `pass` | `pass` | Apalache symbolic (`MaxOid >= 1`, 0 CTIs) | 1-step ind | 86s |
| `OvfScanResume` | `pass` | `pass` | `14387 / 3971` | 22 | 2s |
| `OvfScanResume.crash-keep-last` | `pass` | `pass` | `3601253 / 873612` | 40 | 99s |
| `OvfScanResume.liveness` | `pass` | `pass` | `14387 / 3971` | 22 | 36s |
| `OvfScanResume.mutant-anchor-processed` | `violation ExactlyOnce` | `violation ExactlyOnce` | `11226 / 6756` | 7 | 2s |
| `OvfScanResume.mutant-resume-blocked` | `liveness` | `liveness` | `12540 / 3676` | 22 | 2s |
| `OvfScanResume.scale-versions` | `pass` | `pass` | `26821287 / 4148471` | 39 | 702s |
| `OvfScanResume.witness-keep-last-while-susp` | `violation NoKeepLastWhileSusp` | `violation NoKeepLastWhileSusp` | `185139 / 86386` | 9 | 5s |
| `OvfLeftoverTrace.witness-trace-direct` | `violation TraceNotDone` | `violation TraceNotDone` | `9 / 9` | 9 | 1s |
| `OvfLeftoverTrace.witness-trace-split` | `violation TraceNotDone` | `violation TraceNotDone` | `6 / 6` | 6 | 1s |
| `OvfLeftoverTrace.reject-no-crash` | `pass` | `pass` | `2 / 2` | 2 | 1s |
| `OvfLeftoverTrace.reject-wrong-keep-last` | `pass` | `pass` | `3 / 3` | 3 | 1s |
| `OvfLeftoverTrace.reject-wrong-page` | `pass` | `pass` | `3 / 3` | 3 | 1s |

`spec sha256` from the `RESULT: OK` run (`MAP.md` was edited afterward solely to record this `## Result` block):

```
9a4ca03dfeed654c33f008071b18ea87b8868c318e1531747a8fbb8544c38c36  OvfLeftover.tla
5919d1905a415addab6dd8d1506b637a47d3609230c39c0af1b9b2acda6b5d8b  OvfLeftoverInd.tla
2a77cca1b1380d97016b8a31d817791bc65a957acb7afb0b83afcf73ed9f7b5c  OvfLeftoverIndA.tla
387cbbb26635a60c5e61bbb4216536385af6179745cb3cc079750c6ff00982a6  OvfLeftoverTrace.tla
3abd509fd34b90719688415849d01912d6b3d039692a32235d303e388775e231  OvfLeftoverTraceData.tla
af20a31de38814b30a99d8893208458c84a7f45067e133d904708c37d1e61c4a  OvfOrder.tla
717f9bb402ec334b1f8615d415562e0c4cbae5ba4a7bb05ffda2084e015af5bd  OvfScanResume.tla
3e84110ab7cd7878008dd2a6a6ece0165269a73abbaad345ece85c5cbf8ca796  OvfLeftover.cfg
0f52e7055f20e39041cb30a69cf21b75e00420cb2a51a5497179b6c5061a477c  OvfLeftover.crash-cap2.cfg
c99a3f832f404e986d7e3ac8f7d4867a4a58babc9e618de783d8f8b746da2901  OvfLeftover.crash-reuse.cfg
c98a08d184eb1cb458b60854be23c595744372078e84f926cc616f41f637b622  OvfLeftover.crash.cfg
c4523e076c10d92b4d0fe216985f7ca5d133afdba13ed50ba6880281e55550bb  OvfLeftover.mutant-grow-right-any.cfg
6f5492e233f8a155717020ba1f0d7c6f9332841a9383dee77b85bd265e3e95b1  OvfLeftover.mutant-merge-base-walk.cfg
257c9eb2166e20e048b883e6c1c1b92233deb91b992adce9f9426d1439562e29  OvfLeftover.mutant-no-catch-all.cfg
303e5c30b8062f7f5f10adf3d3bfb780e5aa954d37c23d63c37d6113388326ef  OvfLeftover.mutant-no-compact-guard.cfg
aeb8a308c6b1aeb703807ee5d9d1b1ff227f81957312e5a48f205a828be51f50  OvfLeftover.mutant-no-keep-last.cfg
6a196809b9ee8c5fc0da930920979cf8b3ffb185ac85b7a00fc7b69996ced018  OvfLeftover.mutant-no-leftover-check.cfg
76e2dd190793549044241d62141200e1767f83d343e2da605f462ae02e73f105  OvfLeftover.mutant-no-min-split.cfg
c79d25e65164b54e2254c151c7dc8a79d279ff8ab56b6dfdb98588c49c85640a  OvfLeftover.mutant-no-set-sep.cfg
ecf8b21712f7f96aba27a48452a7f39057e0a814325b392b16902ed96ddadc52  OvfLeftover.mutant-no-step-back.cfg
94b6f33685a83e78d64dba228836e6e5e5cd67ab6392318392ede1b2a8c72a83  OvfLeftover.mutant-skip-next-dir.cfg
02ce9435845a29438f852f567055e7d4768142af6495fdaedad77a06108b4e35  OvfLeftover.mutant-swap-keep.cfg
e702603227552164fb42d041f29cd4f2c5cdbae7667dcb32aded072df0bb45fb  OvfLeftover.scale-cap3.cfg
ef5dde47403cf39c9c25c5f98277e0ae5be7c9d27e5d3ee45a288f43dcd899e8  OvfLeftover.scale-crash.cfg
598bc0c33e28fab95adcaec5d847a95e1d5ff2da6938716af07f49c29d93e0f8  OvfLeftover.witness-compact-with-leftover.cfg
f8822bb7f9745d0be849b972e592691eaf6e010c17890600c526ba79d7885c36  OvfLeftover.witness-keep-last-nextdir.cfg
baff4a594bebaad526a19811342a581cf8399a0c06c63102a0709fe4df153aa0  OvfLeftover.witness-keep-last.cfg
40bd1f9e34b1346498ae3201badaaaad47491ad2df2c802ea81ae8aa56e73681  OvfLeftover.witness-leftover-hit.cfg
332cbb96164805bb8485f2f54fedc6c76497872793871cb6d51a5a245fed0dc6  OvfLeftover.witness-miss-no-walk.cfg
267e55b4342dce19ed613bed73da99828ea7e92ed01202b7403a31e8e5cdb7f3  OvfLeftoverInd.cfg
5b505bdfc1dabf14cd32cba2a168100bf56da8a1a79bb750595bb28f60663a26  OvfLeftoverIndA.apalache-indinv.cfg
b45dbd9ae2f1358209007468e6b2ec8debefb08cb65ef6fe0f5b10fcf61e613e  OvfLeftoverTrace.reject-no-crash.cfg
0248e7b817e7f8d7d54d154208264a7c67822d70e4655b108a50c33d4d33f8bf  OvfLeftoverTrace.reject-wrong-keep-last.cfg
eb6768e1ce86aadbbfc47f0e4ecfab43d78c2300d25b5747de928b7ce94119b2  OvfLeftoverTrace.reject-wrong-page.cfg
c75c4509edcb985a9984970c74dd9e337276c9e8931cdd9fb36be112a72bd970  OvfLeftoverTrace.witness-trace-direct.cfg
432693a6746180c27c21ac013b6f4ab48a255f9853861b97764dd859c40a189c  OvfLeftoverTrace.witness-trace-split.cfg
728cd68676d8477ec1dbe90be4789e0bc2ea3bb043feb244b172a16d91bbd2b0  OvfOrder.cfg
57ae6efe68ed7f8b1d3b6a0618057cf26dfd8e1b59abc4f71cf46d5a95604db5  OvfOrder.scale-4-pages.cfg
483e7747a4a640d074054f6e0507e020f4fcac4dde64d3e9d34fd32929cc44a3  OvfScanResume.cfg
f25cf685808ebdcd43c003aac7e3f8504e310e955f695baad396c772882e281a  OvfScanResume.crash-keep-last.cfg
f802176e12504ee0dde1bed82a3479631121cdb5b6d4a1bd3434de46b67d98d5  OvfScanResume.liveness.cfg
f1034a7497d8973fc294f236a780cb9c20e6f528f9bfe24ade6574323c16d524  OvfScanResume.mutant-anchor-processed.cfg
39ac0d215aba08dd897dec1a98791ff44ae46611b9c969888346ec224df0bc0a  OvfScanResume.mutant-resume-blocked.cfg
60a929f238640e35eb53d9755868d7cbabb5d5448dae83c1194e475381e0f13e  OvfScanResume.scale-versions.cfg
59f6be7f381dc362445edb95c9389c4278bdea3c4164ec611830995377c9e692  OvfScanResume.witness-keep-last-while-susp.cfg
af15094460879c852bbdfe9c25b0d84e7339c4342d50d952321e61878e1b2c48  MAP.md
```
