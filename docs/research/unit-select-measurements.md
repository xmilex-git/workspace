# Selective run of unit tests: measurements

Moved word for word from `.agents/skills/cubrid-unit-test/SELECT.md` on 2026-12-23. The rules are in that file. The tla items of the tables were retired on 2026-12-20.

## Why coverage, not file ownership or the call graph

Measured on develop `c5d82b8d42` (`docs/research/unit-tests-oos-benchmark-2026-12-10.md`, section 8):
- (a) a static owner table by file: every OOS binary links all of `libcubridsa` or `libcubrid`, and
  `src/storage/oos_file.cpp` is reached by most OOS items; a file table selects them all for any change there.
- (b) the code-index `callers` closure of a changed function: it knows no tests, and the closure of a storage
  function reaches the boot path every item runs.
- (c) a coverage map: per item, the lines it executed; a changed function selects the items that executed one of its
  lines. Chosen: zero misses on the revert check (below) and the fewest items.

## Boot path: why `BOOT_SHARE` is 0.3

Why 0.3: the share of items that execute each function, on the map of `abf14f4876` (2048 items: fold 456, tla 1592;
13,815 functions executed by at least one item):

| Items executing the function | Functions | What they are |
|---|---|---|
| 80–100 % | 4,212 | the server's boot, lock, heap, page buffer (1,754 items each) |
| 50–80 % | 260 | `logpb_delete` (1,300) |
| 35–50 % | 1,682 | the query execution path: `qexec_execute_mainblock` 976 (fold 390, tla 586) |
| 25–35 % | 271 | the gap |
| 0–25 % | 7,390 | |

0.3 sits in the gap: the boot path and the query path, which nearly every item of a bundle runs, are sampled; a
function that a few bundles run is selected whole. At 0.5 a query-path function selected about 1,000 items whole, and
`er_set_crash_block_hook` (1,038 of 2,174 items, 47.7 %) too.

## Numbers (develop c5d82b8d42, this host)

- Map: 99 items, item time 1168 s in all (each with its own fixtures), 29 MB; coverage items run 1.9x the optdebug
  time (median), 3.5x at p90.
- One changed function selects, median (p25 / p75): `oos_file.cpp` 18 (2 / 50) items, `heap_oos.cpp` 10 (3 / 34),
  `vacuum.c` 16 (13 / 65); a function on the boot path (`heap_file.c`, `page_buffer.c`) 67, nearly every OOS item.
- A file table (a) selects 67–68 of 99 for every measured commit; the callers closure (b) names no tests by itself.
- A defect planted in `oos_stats_evict_stale_hint` (one function of `oos_file.cpp`): 1 of 99 items selected
  (`test_oos_bestspace`), selection 1.5 s, run 3.1 s against 281 s for the whole suite; the item passed (P21).
- The limit: a change on a common path selects nearly every OOS item (the three fixes of the revert check: 67–68 of
  99 items, the run 10–15 % shorter); a boot-path function (`heap_file.c`, `page_buffer.c`) selects 67.
- Revert check (`20fbea5e1e`, `e313dbb79a`, `a75eb7b072`): every new failure of the whole suite is in the selected
  set; selection 1.6–2.7 s; those three fixes changed common-path functions, so they selected 67–68 items and saved
  10–15 % of the run.

## Numbers of the fold lanes (#735, fork `07240c2f7c`, this host)

Map of `abf14f4876` (2048 items); per commit, the old selection (the tool before #735, plus every tla item, the
whole suite on its exit 3) against the new one, item seconds summed from the map, and the new selection's run
(`ctest -j 8`, this host's load):

| Commit | Change | Old items (map s) | New items (map s) | New cases | New run |
|---|---|---|---|---|---|
| `7175208360` #676 | engine fix, client header | 2120 (12084), exit 3 | 193 (559) | boot 82, unmapped 114 | 318 s, all passed |
| `5821f26cc6` #676 | one tla mutant patch | 1648 (3922) | 30 (0) | data 30 | 61 s, all passed |
| `4b26da6db1` | `unit_tests/common/model_path.hpp` | 2120 (12084), exit 3 | 1648 (3922) | test 1648 | 1279 s, all passed |
| `8a74fddeb4` #684 | lock manager, `lock_manager.h` | 2120 (12084), exit 3 | 810 (7771) | coverage 648, boot 91, unmapped 114 | 1829 s, all passed |
| `a448d0874b` #684 | path tests of a new spec | 2166 (12084), exit 3 | 291 (1215) | test/data/cmake 46, coverage 30, boot 107, unmapped 160 | 433 s, all passed |
| `937fe4edc8` #678 | crash block, `file_io.h`, fold test | 2120 (12084), exit 3 | 190 (582) | test 16, data 24, cmake 14, boot 76, unmapped 114 | 402 s, all passed |

The whole suite on #678 took 3082 s (2174 items). Selection takes 25–113 s and about 4.9 GB, most of it loading the
788 MB map. A header shared by every tla binary (`model_path.hpp`) still selects all 1648 tla items: they all include
it, and no sample applies to a test file. A function just under the share (`lock_init_entry`, 632 of 2120) runs whole.

Revert check (`tools/unit-select/miss-check`, fork `07240c2f7c` + labels, 2120 items): of the fixes since the map whose
`src/` part reverts cleanly at the tip, three ran (`14a1dcfbec` no longer builds reverted; `5371eb21cb`, `2917335825`
do not revert). `95e1b44083` (#724): 408 selected, its test `test_fold_handle_bound` (and `_mc`) failed in both runs,
nothing missed. `7175208360` (193 selected) and `7c443280d4` (179 selected): no failure the revert caused, in either
run. The whole suite also failed `test_fold_kill_transaction_killendsstatementwaitingforrowlock_mc` (twice),
`test_fold_ha_slaveserverdiesandcomesback_mc` and `tla_HaGroupImplTrace.witness-trace-mem-limit-n2_mc`, and a selected
run `test_fold_broker_wait_mc`: at the unreverted tip `918776f7f9` the first two failed again (1 of 3 runs, one by
timeout), and the tla item passed 3 of 3 there and 5 of 5 with `7175208360` reverted, so they are flaky items, not
misses. Whole suite 1695–1769 s, selected runs 338–655 s.
