# Selective run

"This change touched these functions, so these items are the ones to run", decided mechanically, and shown not to
miss a failure the whole suite would have caught. Tool: `tools/unit-select/unit-select`; recipes `just unit-map`,
`just unit-select <base>`.

## Why coverage, not file ownership or the call graph

Measured on develop `c5d82b8d42` (`docs/research/unit-tests-oos-benchmark-2026-12-10.md`, section 8):
- (a) a static owner table by file: every OOS binary links all of `libcubridsa` or `libcubrid`, and
  `src/storage/oos_file.cpp` is reached by most OOS items; a file table selects them all for any change there.
- (b) the code-index `callers` closure of a changed function: it knows no tests, and the closure of a storage
  function reaches the boot path every item runs.
- (c) a coverage map: per item, the lines it executed; a changed function selects the items that executed one of its
  lines. Chosen: zero misses on the revert check (below) and the fewest items.

## The map

- `JOBS=8 WORKSPACE=<wt> just unit-build coverage`: `build_unit_coverage`, optdebug code with `--coverage -fPIE`
  (the coverage preset's `-O0` makes items several times slower, and an item killed at its TIMEOUT writes no
  counters). (P17)
- `WORKSPACE=<wt> just unit-map` runs `UNIT_JOBS` (8) items at a time as `ctest -j` keeps them apart (resource locks, `RUN_SERIAL`), each in a ctest of its own (`-FA .*`) whose processes write their counters under a `GCOV_PREFIX` of the item's own, a fixture's setup once before the items, after the setups of the fixtures it requires, and its cleanup once after them in the reverse order (what they executed counts for every item that requires the fixture, directly or through another fixture's setup), and `gcov -i` over each item's counters in a pool of `UNIT_JOBS` processes; the map file is `.git_ignored_dir/unit-map/<worktree>/<commit>.json` (lines executed per item and file, the item's seconds, the items that failed). Run item by item with gcov in the loop, gcov alone took about 32 s per item. (P39)
- A map is made at a full run and stays usable for later commits: `just unit-select` takes the newest map of an
  ancestor of `<base>` and carries its line numbers through the diffs.

## The selection

`just unit-select <base>` compares `<base>` with the working tree and decides alone; the agent adds no item to its
result and removes none. Each case prints its item count (`cases: test N, data N, cmake N, coverage N, boot N,
unmapped N`):

| Case | Changed | Selected |
|---|---|---|
| test | a compiled file under `unit_tests/` (test source, test header, `common/model_path`) | the items whose binary compiles or includes it (`compile_commands.json`, `ninja -t deps` of the unit tree) |
| cmake | a hunk of `unit_tests/<module>/CMakeLists.txt` | the items whose `add_test` call chain (ctest's backtrace) passes through the changed statement or the innermost block around it (`function`, `foreach`, `if`), or whose binary or name the hunk names; a hunk that reaches none: the module's items |
| data | any other file under `unit_tests/` (a `.path`, a spec, a mutant patch, a golden file, a fixture script, a java client) | the items whose command (or whose fixture's command) names it; else the items of the label a directory of its path names (the spec directory); else the items whose binary's sources or CMake statements name it (`golden/util_load/` → `util_load`, `java/KeepConnection.java` → `KeepConnection`); else the module's items |
| coverage | a function of an engine source | the items that executed a line of it, or a line the change removed |
| coverage | a function with no counts of its own (inlined) | the items that executed one of its call sites (P22) |
| coverage | a macro, type or static variable of a `.c`/`.cpp` file | every item that executed the file |
| coverage | an engine header outside a function body | the items that executed a file that compiles the header, and the test binaries that include it |
| boot | a coverage hunk more than `BOOT_SHARE` (30 %) of the build's items reach | one item per label among them: the fastest in the map, not a `_mc` twin |
| unmapped | an engine change while the build has items the map lacks | those items, until a map (or a partial map) has them |
| — | comments or blank space only, `.md` | nothing |
| exit 2 | a function no item executed, in a file items execute | the change adds a test that executes it, except a repeated macro line and a function nothing calls (P57) |
| — | a file no item executes (broker, cas, utilities) | reported; CTP covers it |
| exit 3 | a `CMakeLists.txt` outside a `unit_tests` module, `*.cmake`, `CMakePresets.json` | the whole suite |

The recipe builds and installs the unit tree incrementally before it selects (the ctest list, the labels and the build
graph are the tree's), then runs the selected items (`just unit-test <mode> -R <regex>`), or the whole suite on exit 3.
- A list of items handed to ctest is `-I 0,0,0,<test numbers>` of the tree's own `ctest -N` order (the last line `unit-select` prints), never a `-R` alternation of names: ctest compiles `-R` into a cmsys regular expression of at most 32 KB, and about 800 item names overflow it. (P51)
- A label is read by its role, never by its place in the list: ctest sorts an item's `LABELS`, so `tla;CBRD-27430-A3` comes back as `CBRD-27430-A3;tla` and `fold;test_fold_ha` as `fold;test_fold_ha`; `unit-select` takes as an item's bundle the label fewest items carry. (P52)
- A selected run shows only that the items which execute the changed code passed; a defect no assertion observes passes the selected run and the whole suite alike, so a fix still needs its own test failing before the fix (Proof of a fix). (P21)

- A changed function with no line counts of its own is looked up through its call sites before it is called uncovered: an inlined static function keeps no counts under `-O2` (gcov 8) while the line that calls it does, so the items that executed a call site (code-index `callers`, up to three levels) are its items. (P22)

- A macro line repeated in many functions, differing only in its arguments, counts as covered when an item executes the macro's body and a mechanical check shows every site's arguments are right; a changed function nothing calls is only reported. The check's output goes into the change's report, with the uncalled functions listed. (P57)

## When the whole suite runs

At a ticket's last commit, once at the start of a map's final gate (not again for each fix round inside it, P59), on exit 3, when a map is made (`just unit-map` after
`just unit-test`), and when a full run is the only evidence a reviewer will take. Otherwise the selected items are the
unit-test evidence of a commit.

## Boot path

A coverage hunk that more than `BOOT_SHARE` = 0.3 of the build's items reach runs on a sample: of the items it
selected, one per label (spec directory, fold test binary), an item that executed the changed lines (for an insertion,
a line around it) before the others, the fastest in the map before the slower, a `_mc` twin last. Every bundle that
reaches the code runs once; the full set waits for the ticket's last commit, which catches what the sample missed
(user 2026-12-15, #735: the point is to stop every commit from running nearly the whole suite).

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

## The fold lanes' gate (user 2026-12-10, from #697's landing on the fork; #735)

- at every commit: `just unit-select <base>`, and nothing else of the unit suite;
- at the ticket's last commit: the whole fold unit suite once;
- the whole shell gate chain and CTP only at #662's final gate;
- no `gate.lock`: the port-slot `RESOURCE_LOCK` of the fold items keeps lanes apart.

## The miss check

For a fix commit with its test: revert the commit's `src/` part, keep its test, select with the map, rebuild, run the
whole suite and the selected items; the selected failures must contain every failure of the whole suite (the
failures develop already has excepted). Script: `tools/unit-select/miss-check <worktree> <map.json> <fix commit>...`.
- Runs whose failures are compared (a selected run against the whole suite, before against after) each start with none of the fixture databases: `cubrid deletedb` each one before the run, because the OOS fixture reuses an existing `unittestdb` (a run that crashed hands its database to the next) and its fixture items carry the `CUBRID_DATABASES` of configure time, which a per-run directory does not reach. (P19)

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
