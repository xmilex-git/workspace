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

`just unit-select <base>` compares `<base>` with the working tree:

| Changed | Selected |
|---|---|
| a function of an engine source | the items that executed a line of it, or a line the change removed |
| a function with no counts of its own (inlined) | the items that executed one of its call sites (P22) |
| a macro, type or static variable of a `.c`/`.cpp` file | every item that executed the file |
| an engine header outside a function body | full run (exit 3) |
| `CMakeLists.txt`, `*.cmake`, `CMakePresets.json`, `unit_tests/**/scripts/*`, a shared test header | full run (exit 3) |
| a test source in `unit_tests/<dir>/` | the items that executed a file of that directory |
| comments or blank space only | nothing |
| a function no item executed, in a file items execute | exit 2: the change adds a test that executes it |
| a file no item executes (broker, cas, utilities) | reported; CTP covers it |

Then it builds and installs the unit tree incrementally and runs the selected items (`just unit-test <mode> -R <regex>`),
or the whole suite on exit 3.
- A selected run shows only that the items which execute the changed code passed; a defect no assertion observes passes the selected run and the whole suite alike, so a fix still needs its own test failing before the fix (Proof of a fix). (P21)

- A changed function with no line counts of its own is looked up through its call sites before it is called uncovered: an inlined static function keeps no counts under `-O2` (gcov 8) while the line that calls it does, so the items that executed a call site (code-index `callers`, up to three levels) are its items. (P22)

## When the whole suite runs

At a map's final gate, on exit 3, when a map is made (`just unit-map` after `just unit-test`), and when a full run is
the only evidence a reviewer will take. Otherwise the selected items are the unit-test evidence of a commit.

## The fold lanes' gate (user 2026-12-10, from #697's landing on the fork)

Tickets that started before #697 landed keep the old rule (the whole shell gate chain once per ticket). From the
landing on, a fold lane runs:
- at every commit: `just unit-select <base>` and every `tla_paths` item; until fold items are in a coverage map,
  the whole fold unit suite instead of the selection;
- at the ticket's last commit: the whole fold unit suite once;
- the whole shell gate chain and CTP only at #662's final gate;
- no `gate.lock`: the port-slot `RESOURCE_LOCK` of the fold items keeps lanes apart.

To check after #697's landing, before fold items enter a map: fold items start the installed `cub_server`, so a map
holds their server-side lines only if the coverage build's server writes its `.gcda` files at a normal shutdown
(a server killed by a signal writes none); check it on one fold item (`.gcda` timestamps of `src/` objects in
`build_unit_coverage/` before and after the item), then `just unit-map` the fold items.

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
