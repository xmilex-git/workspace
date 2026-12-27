# Selective run

The tool is `tools/unit-select/unit-select`; the recipes are `just unit-map` and `just unit-select <base>`. It selects by a coverage map, because a table by file or the call graph selects nearly all items. The measurements are in `docs/research/unit-tests-oos-benchmark-2026-12-10.md` (section 8) and `docs/research/unit-select-measurements.md`.

## The map

- `JOBS=8 WORKSPACE=<wt> just unit-build coverage` makes `build_unit_coverage`: optdebug code with `--coverage -fPIE`. Do not use the coverage preset: its `-O0` makes items time out, and a killed item writes no counters. (P17)
- `WORKSPACE=<wt> just unit-map` runs `UNIT_JOBS` (8) items at a time. Each item writes its counters under its own `GCOV_PREFIX`. A fixture setup counts for each item that needs the fixture. (P39)
- `just unit-map` counts a clone of GCC (`f.isra.0`, `f.part.0`) as its source function `f`. A map without the key `counted` is older and lost the clones: make a new full map. (P67)
- A map stays usable for later commits: `just unit-select` takes the newest map of an ancestor of `<base>` and moves its line numbers through the diffs.

## The selection

The tool compares `<base>` with the working tree and prints the count of each case (`cases: test N, data N, cmake N, coverage N, boot N, unknown N, unmapped N`):

| Case | Changed | Selected |
|---|---|---|
| test | a compiled file under `unit_tests/` | the items whose binary compiles or includes it (`compile_commands.json`, `ninja -t deps`) |
| cmake | a hunk of `unit_tests/<module>/CMakeLists.txt` | the items whose `add_test` call chain goes through the statement or its innermost block, or whose name the hunk has; else the items of the module |
| data | any other file under `unit_tests/` | the items whose command or fixture names it; else those of the label in its path; else those whose sources name it; else the items of the module |
| coverage | a function of an engine source | the items that executed a line of it, or a line that the change removed |
| coverage | a function without counts of its own (inlined) | the items that executed one of its call sites, up to three levels (P22) |
| coverage | a macro, type or static variable of a `.c`/`.cpp` file | every item that executed the file |
| coverage | an engine header outside a function body | the items that executed a file that compiles the header, and the test binaries that include it |
| boot | a hunk that more than `BOOT_SHARE` (30 %) of the items reach | one item for each label: one that executed the changed lines first, then the fastest, a `_mc` twin last |
| unmapped | an engine change while the build has items that the map lacks | those items |
| - | comments, blank space, `.md` | nothing |
| unknown | `NOT KNOWN`: a function without a count in the map and without an executed call site (newer than the map, not compiled), or one that no item of a map without `counted` executed | every item of the modules that execute the file (P67) |
| exit 2 | a function with the count 0 in every item and without an executed call site | add a test |
| - | a file that no item executes (broker, cas, utilities) | reported; CTP covers it |
| exit 3 | a `CMakeLists.txt` outside a `unit_tests` module, `*.cmake`, `CMakePresets.json` | the full suite |

- `NOT KNOWN` does not prove a test. Run `just unit-map -R '<items>'` on the commit and select again: the function then has its items or exit 2.
- Exit 2 has two exceptions (P57):
  - Many functions can repeat one macro line with other arguments. That line is covered when an item executes the body of the macro. A mechanical check must also show that the arguments of every site are correct. Put its output into the report.
  - A changed function that nothing calls is only reported. List it.
- A selected run shows only that the items which execute the changed code passed. No item can see a defect that no assertion observes. A fix still needs its own failing test. (P21)
- The full set of a boot-path change runs at the last commit of the ticket (user 2026-12-15, #735).

## When you change the tool

- Give a list of items to ctest as `-I 0,0,0,<test numbers>` in the order of `ctest -N`, never as a `-R` alternation: ctest takes a regular expression of 32 KB at most. (P51)
- Read a label by its role, never by its position: ctest sorts them. The bundle of an item is the label that the fewest items carry. (P52)
- Check for misses with `tools/unit-select/miss-check <worktree> <map.json> <fix commit>...`: it reverts the `src/` part of a fix and keeps its test. The selected failures must contain each failure of the full suite, except those of develop.
- Before each run that you compare, `cubrid deletedb` each fixture database. The OOS fixture uses an existing `unittestdb` again, also after a crash. (P19)
