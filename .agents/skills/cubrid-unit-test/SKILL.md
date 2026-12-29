---
name: cubrid-unit-test
description: "Write, build and run CUBRID unit tests in the engine's unit_tests/ as GoogleTest (C++) in the shape of unit_tests/oos and unit_tests/fold: pick the layer, name and register the ctest items, use the fixtures, make timing-dependent cases deterministic, prove fail-before then pass, run the memory check variant, and run only the items a change touches (selective run). Use when writing or running a unit test for an engine change, when asked for \"유닛테스트\", \"unit test 써\", \"ctest 돌려\", \"바뀐 것만 테스트\", \"선택 실행\", and for the unit build recipes (just unit-build, unit-test, unit-map, unit-select)."
argument-hint: "<engine worktree> [<module or change>]"
allowed-tools: Bash(just *), Bash(tools/unit-select/*), Bash(tools/code-index/*), Bash(ctest *), Bash(git *), Read, Write, Edit, Glob, Grep
---

# CUBRID unit tests

`(P<n>)` points to the incident in `PITFALLS.md`. Read a reference file at its case:

- `LAYERS.md`: before you write a test. It has the environments, fixtures, CMake and timing patterns to copy.
- `SELECT.md`: when `just unit-select` or `just unit-map` gives a result that you must judge, or when you change the tool.
- `FOLD.md`: before you build, run or write items of `unit_tests/fold`.

**Only two programs have unit tests**: the CAS fold (`unit_tests/fold`) and the query executor EPIC CBRD-28929 (`unit_tests/exec`). Every other change ends with CTP testcases (`cubrid-tc-author`), without a unit test or a test framework in its PR. No change carries TLA+ path tests. (P9)

Unit tests add to the builds, CTP, runtime checks and the memory check of the smoke. They never replace them. gha-ci does not run them.

## Terms

- **Item**: one ctest test (`add_test`).
- **Layer**: what an item boots: nothing, an in-process server, a client library, or installed programs on their own database.
- **Fixture**: what an item needs before it runs, as ctest `FIXTURES_SETUP`/`FIXTURES_REQUIRED` items or a GoogleTest environment.
- **Selective run**: only the items that the change touches, as `just unit-select` decides from the diff.
- **Coverage map**: for each item, the functions that it executed on a coverage build of one commit.
- **Boot path**: a function that more than 30 % of the items execute.

## Write a test

- Write GoogleTest C++ in the shape of `unit_tests/oos` and `unit_tests/fold`: one case is one `TEST`. A fixture or a `::testing::Environment` starts the server, broker or database. A script is only a fixture or a driver. A module that already uses Catch2 or its own `main` keeps it (`unit_tests/AGENTS.md`). (P1)
- Check with `EXPECT_*`/`ASSERT_*`, never with `assert`: `NDEBUG` removes it in release. (P2)
- Name files `test_<module>_<feature>.cpp`. Each has its own `main ()` with `::testing::InitGoogleTest` and the environment of its layer. Link `GTest::gtest`, not `gtest_main`. Put `if(NOT TARGET GTest::gtest)` around the `FetchContent`.
- Reach a file-static function through a `bridge_<name> ()` in the engine source, under `#if defined (CUBRID_UNIT_TEST_ENABLED)`. Reach private state through a `bridge_*` member. The bridge calls the code, never a copy. If the test needs a part of a function, extract it into one function that the engine also calls. (P3)
- Pick the lowest layer that reaches the code (`LAYERS.md`).
- Give a test that writes its CUBRID installation a unit install of its own. A new module gives each binary its own CUBRID root (`fold_test_env.hpp`), so nothing writes the install. (P4)
- A test that turns logging off, kills a writer or damages its database owns that database (`FIXTURES_SETUP` / `FIXTURES_CLEANUP` pair). All other tests of a module share one fixture database.

**Items**

- One item covers one feature. Split a large binary into items with `--gtest_filter`. Put cases that need the same booted state into one item; do not merge features. (P5)
- Each item has a `TIMEOUT` from 1 to 60 seconds, which the configure step checks (`oos_check_test_timeouts`, `fold_check_test_timeouts`). Its `LABELS` name the module and the bundle.
- Each item of a new module has an `_mc` twin: the same command with `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`, and `CUBRID_USE_SYSTEM_MALLOC=yes` when it starts a server.
- Do not use `GTEST_SKIP` for a missing prerequisite. The fixture gives it, or the item fails.
- Always run `ctest` with `--no-tests=error`. (P6)

**Timing.** Use the first of these that works (`LAYERS.md` has the code):

1. a hook under `CUBRID_UNIT_TEST_ENABLED` that holds or fails the point,
2. a parameter through the environment (`CUBRID_PAGE_LATCH_TIMEOUT_IN_MSECS=2000`, `CUBRID_VACUUM_WORKER_COUNT=1`, `CUBRID_FAULT_INJECTION_IDS=800000`),
3. a crash in a forked child and the restart in the next child,
4. a poll of the visible result until a deadline (`wait_for_vacuum (pred, timeout)`). Never use a bare `sleep` before an assertion.

- A failure that comes one time in thousands: repeat the item in one boot (`--gtest_repeat=300`), 8 processes at once beside threads that use the CPUs. Do not boot a server for each try. Print the state behind the number, then force the order with a hook. (P68)
- An assertion that needs two threads at one moment makes that moment itself. That they run in the same round is not enough. (P68)

**Special cases**

- To change a system parameter in the test process, use `prm_set_<type>_value ()` and put the old value back. `sysprm_set_force ()` acts only at the next parameter load. (P63)
- To read a statement after it ran (`xasl_id`, plan cache), run it with `db_execute_and_keep_statement ()`. `db_execute_statement ()` frees it. (P64)
- Fill a libcubrid struct with `std::string` members (`BOOT_CLIENT_CREDENTIAL`) inside the library, through a bridge that takes `const char *`. (P31)
- To type into a program on a pty, wait until `tcgetattr` shows the mode in which the program reads. For the key of a pager, that is ICANON off. Do not wait for the prompt. Send VEOF when the program reads a line. (P58)
- To count allocations of code that can set an error, run the failing code one time before you count. (P61)

## Build and run

The unit build has its own tree and install, because `UNIT_TEST*` compiles hooks into every engine library. Unit builds and runs are heavy work (`tools/heavy/heavy`) and belong to the final check (`cubrid-engine-dev`).

| Recipe | Does |
|---|---|
| `JOBS=8 WORKSPACE=<wt> just unit-build [optdebug\|release\|coverage] ["OOS FOLD"]` | configure, build, install `build_unit_<mode>` into `~/<mode>/CUBRID-<wt>-unit` with the conf of the engine (P35) |
| `WORKSPACE=<wt> just unit-test [mode] [ctest args]` | `ctest --no-tests=error` with the environment of the unit install; `MEMCHECK=1` adds the malloc checks |
| `WORKSPACE=<wt> just unit-map` | coverage map of each item → `.git_ignored_dir/unit-map/<wt>/<commit>.json` |
| `WORKSPACE=<wt> just unit-select <base> [mode]` | runs the items that `<base>..HEAD` touches |
| `WORKSPACE=<wt> just gate-plan <old-base> <new-base> [head]` | after a rebase, prints `[RERUN]` and `[REUSE + EVIDENCE]` |

- **Name the modules** (`FOLD` or `EXEC`) in `unit-build`. Without a list, a new tree also builds the unit tests of develop, which have failed under `-Werror`. To change the list, configure the tree again; do not delete it. (P47)
- **Configure only through the recipes**, never with a bare `cmake` in `build_unit_<mode>`: it writes the wrong install into each item. After a change of a CMakeLists, run `just unit-build`. When none changed, `ninja <target>` is permitted. Do not edit a CMakeLists while a `ninja` outside the recipe runs. (P40)
- **One run at a time on a tree or port slot.** Look for another with `ps -u $USER -o pid,etime,args` first. (P34)
- Run OOS items on `optdebug`: their environments check the boot with `assert`. Run other modules also on release. (P2)
- Build each test file on the release unit tree before the gate, because release has `-Werror`. Include CAS headers last, after `#undef FREE` and inside `#pragma GCC diagnostic ignored "-Wredundant-decls"`. (P29)
- When you change a file that all three libraries compile (`src/base/*`), compile it for all three before the commit: `cmake --build <tree> --target sa/CMakeFiles/cubridsa.dir/__/src/base/<f>.o`, and the `cs/` one. (P8)
- After a rebase onto the landing of another lane, `just unit-build` must exit 0 at the new head before you read any item. A failed build leaves the old binaries, and ctest passes them. Look for these causes (P43):
  - a conflict at the end of a CMakeLists where git kept a shared `endforeach()` only once: compare the resolved file with the landed side,
  - a changed signature that landed tests declare `extern`: `rg -n '<function> \('` over `unit_tests` before the build.
- Write no `|` and no parentheses in the arguments of `just unit-test` (use `-L fold` for the full fold run). A log without a `tests passed` line ran nothing. (P30)
- Before the commit of a test's data file, run `git status --short --ignored <dir>`. The `.gitignore` of the engine ignores `*.out` and others. (P27)
- Before you call a failure yours, run the same item on the unit build of the develop worktree. Develop has failing items of its own (list in the incident). (P7)
- Kill a leftover process only as a descendant of your own test pid (`ps --ppid <pid>`), never by user or name: other sessions run the same programs. (P33)
- Find your cores by the executable path in the core (`file <core>`, `execfn`) and the time of the run. Explain each one, then delete it by literal path before you report. The number of files in `/data/core` proves nothing. (P18)

## Prove a fix

- The same item fails on the build without the fix and passes with it. Revert the source of the fix, keep the test, build incrementally, run, restore. Report the item, both results and the commit.
- Revert the logic inside the functions. Keep what the test calls (a `bridge_*`, a hook, a declaration). (P20)
- Undo a revert or mutant with a command that gives the file a new time: `git apply -R`, `git checkout -- <file>`, or `cp` and `touch`. Never use `cp -p`. Then build the tree before any item runs. (P49)
- Write a mutant that the compiler keeps: a pointer that escapes into a structure, a store through `volatile`. If a mutant passes, first check with `objdump -d` that it is in the code. (P60)
- Feed an input that only the check under test refuses. Prove it with a mutant that removes only that check. (P62)
- A script that runs mutants first runs the unchanged code through the same path. Its kills count only when that control passes. (P65)
- When you correct a defect, add a mutant that removes the correction. The test counts only when it kills that mutant. (P66)
- Run the changed items also as their `_mc` twins, or with `MEMCHECK=1 just unit-test`.

## Which items to run

- **On each commit**: `just unit-select <base>`, and nothing else. The tool alone decides; do not add or remove items.
- **Exit 2**: a changed function that no item executes. Add a test for it in the same change, commit, run `just unit-map -R '<items>'`, and select again. Never cover it by a full run. (P57)
- **`NOT KNOWN`**: the map has no count for a changed function, so all items of its modules run. Run `just unit-map -R '<items>'` and select again. (P67)
- **Exit 3**: a build file outside a `unit_tests` module changed. The full suite runs.
- **The full suite** (`just unit-test`) runs only at the last commit of a ticket, on exit 3, before a new map, and at the start of a final gate. A fix round inside the final gate runs only its selected items (`just unit-select <last pushed head>`), then goes to sync, push and `/run all`. (P59)
- **After a rebase before landing**: follow the output of `just gate-plan` word for word. Paste `[REUSE + EVIDENCE]` into the landing report.
- **A new worktree has no map.** Copy the newest map of an ancestor commit from the directory of another worktree under `.git_ignored_dir/unit-map/` (`git merge-base --is-ancestor <map commit> <base>`). (P46)
