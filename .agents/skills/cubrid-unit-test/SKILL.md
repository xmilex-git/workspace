---
name: cubrid-unit-test
description: "Write, build and run CUBRID unit tests in the engine's unit_tests/ as GoogleTest (C++) in the shape of unit_tests/oos and unit_tests/fold: pick the layer, name and register the ctest items, use the fixtures, make timing-dependent cases deterministic, prove fail-before then pass, run the memory check variant, run only the items a change touches (selective run), and turn a TLA+ spec into path tests. Use when writing or running a unit test for an engine change, when a TLA+ model of our change is verified (its path tests come with it), when asked for \"유닛테스트\", \"unit test 써\", \"ctest 돌려\", \"바뀐 것만 테스트\", \"선택 실행\", \"TLA 스펙을 테스트로\", and for the unit build recipes (just unit-build, unit-test, unit-map, unit-select)."
argument-hint: "<engine worktree> [<module or change>]"
allowed-tools: Bash(just *), Bash(tools/unit-select/*), Bash(tools/tla/*), Bash(tools/code-index/*), Bash(ctest *), Bash(git *), Read, Write, Edit, Glob, Grep
---

# CUBRID unit tests

This file is the route. `LAYERS.md` holds the fixtures and the patterns of each layer with the develop and fork
files to copy, `SELECT.md` the selective run (coverage map, selection rules, measurements), `TLA-PATHS.md` the
turning of a TLA+ spec into path tests. The run behind every `(P<n>)` is in `PITFALLS.md`; a new lesson goes there
as a case under its rule, or as a new rule whose sentence goes into this file (or the reference file it belongs to)
in the same commit (`tools/skills/check-pitfalls-drift.sh .agents/skills/cubrid-unit-test`).

Unit tests add to the release and optdebug builds, the containerized CTP suites and the task-specific runtime
checks; they never replace them (AGENTS.md, CUBRID validation policy). gha-ci does not run them.

## Terms

- **Item**: one ctest test (`add_test`); the unit the selective run picks, `ctest -R` runs and a report counts.
- **Layer**: what an item boots — nothing (pure logic), an in-process server (`SA_MODE`, `SERVER_MODE`, SQL through
  the SA client), a client library (`CS_MODE`), or installed programs on a database of its own.
- **Fixture**: what an item needs before it runs (a database, tables, a CUBRID root), as ctest
  `FIXTURES_SETUP`/`FIXTURES_REQUIRED` items or as a GoogleTest environment.
- **Selective run**: running only the items the change touches, as `unit-select` decides from the diff: the build
  graph and the labels for test files, the recorded coverage for engine functions.
- **Boot path**: a changed function (or engine header) that more than 30 % of the items execute; the selective run
  takes one item of each label from them.
- **Coverage map**: per item, the functions (file, lines, name) it executed on a coverage build at one commit.
- **Changed function**: a function whose code lines differ between `<base>` and the change; comments and blank
  space are not code.
- **Path test**: an item that drives engine code along one TLC path of a TLA+ spec and compares the code's state
  with the model's after every step.
- **Step site**: a `UNIT_TEST_STEP` call at the code point where a model step's atomic section ends; the test
  parks the thread there. **Choice**: a `UNIT_TEST_CHOICE`, a branch the model leaves open that the test decides.

## Format: GoogleTest, the shape of unit_tests/oos

- A new unit test is GoogleTest C++ in the shape of `unit_tests/oos` and `unit_tests/fold`: one case is one `TEST`,
  the server, broker or database comes up in a fixture or a `::testing::Environment`, and a script runs only as a
  fixture or a driver; only what C++ cannot drive (a JDBC driver's own behaviour) stays in its language as a ctest
  item. A module that already uses Catch2 or its own `main` keeps its framework (`unit_tests/AGENTS.md`). (P1)
- A check is `EXPECT_*`/`ASSERT_*`, never `assert`: release builds define `NDEBUG` and the test passes whatever
  happens. (P2)
- Files `test_<module>_<feature>.cpp`, each with its own `main ()` calling `::testing::InitGoogleTest` and
  installing the environment of its layer; link `GTest::gtest`, not `gtest_main`. Guard the GoogleTest
  `FetchContent` with `if(NOT TARGET GTest::gtest)` so modules can be enabled together.
- A file-static engine function is reached through a `bridge_<name> ()` in the engine source under
  `#if defined (CUBRID_UNIT_TEST_ENABLED)`; a class's private state through a `bridge_*` member under the same guard.
  The bridge calls the code, never a copy of it: code the test needs to call separately is extracted into one
  function that both the engine and the bridge call. (P3)

## Layers and fixtures

Pick the lowest layer that reaches the code. `LAYERS.md` has the environment classes and the files to copy.

| Layer | Environment | Fixture | Copy |
|---|---|---|---|
| pure logic | none | none | `oos/test_oos_record_flags.cpp` |
| `SA_MODE` storage | `ServerEnv` | shared `unittestdb`, `RESOURCE_LOCK OOS_SHARED_UNITTESTDB` | `oos/test_oos_delete.cpp` |
| `SERVER_MODE` (MVCC, threads, vacuum) | `ServerModeEnv` | shared `unittestdb`, `RUN_SERIAL TRUE` | `oos/test_oos_server.cpp` |
| SQL through the SA client | `SqlServerEnv` | shared `unittestdb`, `RUN_SERIAL TRUE` | `oos/sql/test_oos_sql_crud.cpp` |
| `CS_MODE` client library | none | none | `oos/test_oos_sql_log_cache.cpp` |
| own database (crash, no logging, damage) | none; a forked child boots | `setup_isolated_db.sh <db>` pair, `RESOURCE_LOCK OOS_DATABASES_REGISTRY` | `oos/test_oos_server_crash_recovery.cpp` |
| installed programs, server and broker | `fold_test_env.hpp` | a CUBRID root of its own per binary, a port slot `RESOURCE_LOCK` | `fold/test_fold_thin_csql.cpp` (fork) |
| in-process threads along a TLA+ path | none | none | `tla_paths/test_slot_lend_paths.cpp` (fork) |

- A test that writes its CUBRID installation (OOS fixtures edit `$CUBRID/conf/cubrid.conf` and register databases)
  runs only on a unit install of its own; a new module gives each binary a CUBRID root of its own instead
  (`fold_test_env.hpp`: conf, var, log, tmp and databases real, the rest linked into the install), so the install
  is never written and items run side by side. (P4)
- A test that turns logging off, kills a writer, or damages its database owns its database (`FIXTURES_SETUP` /
  `FIXTURES_CLEANUP` pair); everything else shares one fixture database per module.

## Items: small enough to be selected

- One ctest item covers one feature: a binary per feature, or one binary registered as several items by
  `--gtest_filter`; an item that runs every case of a large file is picked by every change to that file and defeats
  the selective run. A fixture's boot cost is shared by putting the cases that need the same booted state in one
  item, not by merging features. (P5)
- Every item has a `TIMEOUT` from 1 to 60 seconds, checked at configure by a deferred function
  (`oos_check_test_timeouts`, `fold_check_test_timeouts`), and a `LABELS` naming its module and its bundle (the
  spec directory of a tla item, the test binary of a fold item; the configure check refuses an item with fewer than
  two labels), which `unit-select` samples by: of an item's labels, the one fewest items carry (ctest sorts labels).
- Every item of a new module has an `_mc` twin: the same command under `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`
  (and `CUBRID_USE_SYSTEM_MALLOC=yes` / `use_system_malloc=yes` in its own root when it starts a server).
- A skipped case is a failure: no `GTEST_SKIP` for a missing prerequisite; the fixture provides it or the item
  fails.
- `ctest` always runs with `--no-tests=error`: a regex that matches nothing prints "No tests were found!!!" and
  exits 0. (P6)

## Timing-dependent cases, deterministically

In this order (`LAYERS.md` has the code of each):
1. A hook in the code under `CUBRID_UNIT_TEST_ENABLED` that holds or fails the interleaving point
   (`oos_test_set_reclaim_postpone_hook`), or the step sites and choices of a path test.
2. A parameter through the environment: the server reads `CUBRID_<PARAMETER>` at every parameter load
   (`CUBRID_PAGE_LATCH_TIMEOUT_IN_MSECS=2000`, `CUBRID_VACUUM_WORKER_COUNT=1` in `ENVIRONMENT`), and fault
   injection ids (`CUBRID_FAULT_INJECTION_IDS=800000`).
3. A crash in a forked child, the restart in the next child.
4. A poll of the observable outcome until a deadline (`wait_for_vacuum (pred, timeout)`), never a bare `sleep`
   followed by an assertion.

A fold test that holds statements to observe them (long `sleep`s) ends them itself with `cubrid killtran --kill-transaction-index` of the indexes `tranlist` shows for the statements' own user, or `KILL TRANSACTION`: a signal ends a `csql -c` process (it has no SIGINT handler) and leaves its statement running, and `--kill-user-name` matches the OS login, not the database user. (P56)

A test that types into a program on a terminal of its own types once the terminal is in the mode the program reads it in (`tcgetattr` on the pty's master: ICANON off for a pager's key), not when the prompt shows, and ends its input (VEOF) once the program reads a line; a program prints its question before it switches the mode. (P58)

## Build and run

The unit build is a tree and an install of its own (cubrid-build: any `UNIT_TEST*` option compiles
`CUBRID_UNIT_TEST_ENABLED` hooks into every engine library and stays in the cache):

| Recipe | Does |
|---|---|
| `JOBS=8 WORKSPACE=<wt> [FOLD_PORT_BASE=… FOLD_BROKER_BASE=… FOLD_PORT_SLOTS=…] just unit-build [optdebug\|release\|coverage] ["OOS TLA_PATHS FOLD"]` | configure + build + install `build_unit_<mode>` into `~/<mode>/CUBRID-<wt>-unit`; no modules: an existing tree keeps the modules it was configured with, a new one gets `-DUNIT_TESTS=ON`; a module list sets `-DUNIT_TESTS=OFF` and those modules; fold roots go under `~/fu/<wt>/<mode>` |
| `WORKSPACE=<wt> just unit-test [mode] [ctest args]` | `ctest --no-tests=error` with the unit install's environment; `MEMCHECK=1` adds the glibc checks and the system malloc |
| `WORKSPACE=<wt> just unit-map` | the coverage map of every item (`build_unit_coverage`) → `.git_ignored_dir/unit-map/<wt>/<commit>.json` |
| `WORKSPACE=<wt> just unit-select <base> [mode]` | runs the items the change `<base>..HEAD` touches (`SELECT.md`); `-j`/`UNIT_JOBS` auto-throttle by host load (`tools/load-jobs`) |
| `WORKSPACE=<wt> just gate-plan <old-base> <new-base> [head]` | after a pre-landing rebase, prints `[RERUN]` and `[REUSE + EVIDENCE]` (`diff --stat`, `libcubrid` fingerprint) to paste into the landing report (#739/#740) |

- A unit build that has `unit_tests/fold` items gets the ports its lane claimed, `FOLD_PORT_BASE=<first cubrid_port_id> FOLD_BROKER_BASE=<first broker port> [FOLD_PORT_SLOTS=<n>]` before `just unit-build` (slot k uses `cubrid_port_id` base + k and the broker ports from base + 100 k, each a row of the port registry, all outside `net.ipv4.ip_local_port_range`); the recipe refuses a fold build without them or without their claim rows, and the ports stay in the tree's ctest items, so `unit-test`, `unit-select` and `unit-map` need nothing more. (P26)
- A lane runs its unit items in parallel: it claims 4 consecutive port slots (`just port-claim` four times, `cubrid_port_id` base..base+3 with broker blocks base+100 k, which `port-claim`'s 20000 + 100 × index layout gives for consecutive ports), builds with `FOLD_PORT_SLOTS=4`, and runs `just unit-test` / `unit-select` at the default `UNIT_JOBS=8`; `ctest -j 1` and a single slot are only for reproducing one item, and an item that fails only under `-j` is fixed (its fixture, its lock or its timeout, #710), never run serially to pass. (P36)
- An item that makes a socket named by its database (the PL server's `sp_<db>.sock`, the adoption socket `CUBRID_adopt_<db>` of the broker's dial and of csql's wire, cub_master's `CUBRID<port>`) gets a `CUBRID_TMP` of its own lane: `$CUBRID/tmp` of the unit install for the path items (`tla_path_items`), the fold root's `tmp` for the fold items (`fold_test_env.hpp`); the user's `CUBRID_TMP` is one directory for every lane, whose items use the same database names. (P42)
- A path test whose servers or stubs make an adoption socket takes its `CUBRID_TMP` from `tla_tmp::set_cubrid_tmp` (`unit_tests/tla_paths/tla_tmp.hpp`: `$HOME/fu/tla/<hash of its CUBRID_DATABASES>`, `-<pid>` added when its items run side by side with no `RESOURCE_LOCK`) and ends with `tla_tmp::remove`, never a directory under the unit install: the install's path grows with the worktree's name, and past the 108 bytes of `sun_path` `cubconn::adoption::start` fails before `socket ()` and every item diverges at step 1 (Init). On a fork base before `07240c2f7c` a worktree name longer than 15 characters still hits this, and a run whose tla items all diverge at Init is read as this, never as the change. (P50)
- A fold root's conf has `auto_restart_server=no`, so a server that dies stays dead and the test's next request fails; the root also fails at its end on any record in its `log/coredump` (`er_print_crash_callstack`: server, CAS, csql, master, PL and the utilities write one), which catches a crash outside the server or after the last request; a binary whose tests crash a program on purpose sets `crashes_expected` on its root in `main`, and a test that kills the server on purpose starts it again itself. (P53)
- A fold item that times out only under `-j` is diagnosed from the dump every fold binary prints when it still runs after `FOLD_TEST_STACKS_AFTER` seconds (50; `stacks_on_hang` in `fold_test_env.hpp`): the binary's children and every program of its slot's roots with their wchan, the stacks of the binary and its children, and 4 s later those of the roots' daemons, cub_server first, read with `set sysroot /` because an HA node runs in a namespace of its own; the daemons come last because gdb stops a process while it reads it, and a dump of every program at 50 s pushed loaded HA items, which pass in 48 s, to 53-59 s. A loop that hunts such a stall runs the binary itself on every slot with `FOLD_TEST_STACKS_AFTER` below the item's normal time plus a margin and a kill later than 60 s, and keeps the output of every slow run, not only of the failed ones. (P45)
- A fold lane builds its unit tree with the modules it runs (`just unit-build <mode> "FOLD TLA_PATHS"`): no modules means `-DUNIT_TESTS=ON`, which also builds develop's own unit tests, and on 2026-12-13 `unit_tests/string_buffer/src/test_string_buffer.cpp:127` stopped it under `-Werror=format-security`; the cache keeps `UNIT_TESTS=ON`, so a tree configured that way is removed by its literal path before the modules' build. (P47)
- A file a test keeps in the repository (a golden file, a fixture's data) is checked with `git status --short --ignored <dir>` before its commit: the engine's `.gitignore` ignores `*.out` among others, and an ignored file passes in the author's worktree and is missing in every other one. (P27)
- OOS needs an assert-enabled mode for its environments (`ServerEnv` checks the boot with `assert`): run the OOS
  items on `optdebug`; a release unit build runs the other modules. (P2)
- Before judging a failure as yours, run the same items on the develop worktree's unit build: four develop items
  fail (`test_packing`, `test_oos_reference_errors` InlineReferencesUseZeroHeapAllocations and `test_radix_sort`
  since 2026-12-10, `test_oos_vacuum_server` RejectsShortFieldBeforeAnotherAttribute since c1d6e687bf). (P7)
- A change to a file that the server, SA and CS libraries all compile (`src/base/*`) is compiled for all three
  before the commit (`cmake --build <tree> --target sa/CMakeFiles/cubridsa.dir/__/src/base/<f>.o` and the `cs/`
  one): a test target builds only the library it links. (P8)
- A unit tree is configured only through `just unit-build` (and `just unit-select` / `unit-map`, which call it): never a bare `cmake .` or `cmake -S/-B` in `build_unit_<mode>`. The recipe's environment (`CUBRID`, `CUBRID_DATABASES` and `PATH` of the unit install, the fold ports) is written into every ctest item when cmake runs, and every recipe that builds the tree (`unit-build`, `unit-select`) exports the same one; a bare cmake writes the shell's `CUBRID` instead, and the items' fixtures run another install's `cubrid` or none. After a CMakeLists change, rerun `just unit-build` (it reconfigures), or build one target with `ninja <target>` when the CMakeLists did not change. A `ninja` that `mutant-paths` (or any other command outside the recipe) runs re-runs cmake when a CMakeLists changed since the last configure, with that command's environment: no CMakeLists is edited while such a run is alive. (P40)

- A unit run stopped before its end (`TaskStop`, Ctrl-C) leaves the `tla_paths` databases whose cleanup items never ran, some without the receipt their setup writes after `createdb`: the next run's `*_setup_db` items refuse them ("this fixture did not create it") and every item of those modules is `Not Run`. Before the next run, `cubrid deletedb <db>` each leftover with `CUBRID_DATABASES=<unit install>/databases/tla/<db>` and remove a half-made data directory by its literal path; a run whose `*_setup_db` items failed is never read as the change's result. (P44)

- The cores a run of yours made are found by the executable path recorded in each core (`file <core>`, its `execfn`, inside your build tree or unit install) within the run's time, explained (develop's own failure, a mutant build, a reverted fix), and deleted by literal path before the work is reported done; the number of files in the shared `/data/core` is never the evidence, since other sessions write there too. (P18)

## Proof of a fix

- The test of a fix fails on the build without the fix and passes with it, by the same item: revert the fix's
  source in the worktree (keep the test), rebuild the unit tree incrementally, run the item, restore. The report
  names the item, both results and the commit.
- The revert of a fix keeps what the fix's test calls (a `bridge_*`, a hook, a new declaration): the fix's logic is reverted inside the functions, never by reverting its whole source diff, which leaves the test unable to build. (P20)
- A mutant or a revert made by hand is undone with a command that gives the restored file a new modification time (`git apply -R`, `git checkout -- <file>`, or a `cp` without `-p` followed by `touch`), and the unit tree is rebuilt before any item runs: ninja rebuilds by time, so a source restored with `cp -p` keeps its older time, the mutant object stays newer than it, and every later run of that tree, a full gate run included, tests the mutant. (P49)
- The memory check runs the change's items once more as their `_mc` twins (or `MEMCHECK=1 just unit-test`); in the
  CAS fold map (#618) the `_mc` twins are the memory check (no separate shell smoke harness under
  `tools/fold-v2/harness/`, #739); outside #618 it adds to the smoke's memory check (AGENTS.md), never replaces it.

## Selective run

The rules, the fold lanes' gate and the measurements are in `SELECT.md`. In short: `just unit-select <base>` decides
alone from the diff which items run and prints how many each case chose: a changed test file, header or spec selects
its items through the build graph and the labels, a changed engine function the items that executed it in the newest
coverage map of an ancestor commit, and a function more than 30 % of the items execute (the boot path) one item per
label. The agent runs that one line and takes its result; no rule outside the tool adds items to it.
- After a pre-landing rebase (`<old-base>` → `<new-base>`), follow `WORKSPACE=<wt> just gate-plan <old-base> <new-base>` verbatim (rerun only what `[RERUN]` lists and paste `[REUSE + EVIDENCE]` into the landing report, #739/#740).
- A develop merge into the fold runs `tools/fold-v2/statics-census.sh <pre-merge tree> <merge tree> <worktree> <develop ref>` on two optdebug trees and judges every line before landing: a NEW SHARED variable is safe only when nothing writes it after server boot or it is synchronized, a NEW TLS one ends each session as the thread began it or goes into `tls_Kept`, and an UNLISTED file goes into `test_fold_statics` SOURCES; develop's `CUB_THREAD_LOCAL` is empty, so a variable develop marks with it is a process variable in the fold until the merge makes it `thread_local` or the session's. (P55)
- A full run of the unit items (`just unit-test`, then `just unit-map` for a new map) happens: at a ticket's last
  commit, once at the start of a map's final gate, when the change touches a build file outside a `unit_tests` module (exit 3), and
  when the map is rebuilt; otherwise the selected items are the unit-test evidence of the change. (P59)
- Rule: A fix round inside a map's final gate (a CI failure fixed, a review finding fixed) runs the selected items of its own commits (`just unit-select <last pushed head>`) and goes on to sync, push and `/run all`; the whole suite ran once when the gate started and is not run again per round.
- A changed function that no item executes, in a file some item executes, stops the selective run (exit 2): add a
  test that executes it in the same change, commit, measure that test's items with `just unit-map -R '<items>'` (a
  partial map of HEAD, laid over the full map) and select again; it is never covered by running everything. A changed
  file no item executes (broker, cas) is reported and left to CTP. A macro line repeated in many functions, differing only in its arguments, counts as covered when an item executes the macro's body and a mechanical check shows every site's arguments are right; a changed function nothing calls is only reported. (P57)
- A lane's first `just unit-select` finds a map only under `.git_ignored_dir/unit-map/<its own worktree>/`: a new worktree copies the newest map of an ancestor commit from another worktree's directory (`git merge-base --is-ancestor <map commit> <base>`) into its own before it selects; without one the recipe stops ("no unit map of an ancestor") and runs nothing. (P46)

## TLA+ spec to unit test

Unit tests and TLA+ path tests are written only for a large program that already carries its own unit-test suite (the CAS fold map #618: `unit_tests/fold`, `unit_tests/tla_paths`). Any other change (a CBRD fix or improvement) is verified by its builds, smoke, CTP and memory check and ends with CTP testcases (`cubrid-tc-author`): no unit test, no path test, no unit-test framework in its PR. A spec written while reviewing another author's PR gets no path tests and no suggestion of them (`cubrid-pr-review`). (P9) In the fold program, a verified TLA+ model of our change gets its path tests in `unit_tests/tla_paths/<spec dir>/`, committed with the change: one item per witness, mutant, trace-witness and reject cfg, and one per liveness cfg through a `witness-finished-*` cfg. The method, the driver and the mutant proof are in `TLA-PATHS.md`.
- A `tools/tla/mutant-paths` run patches the engine worktree's source: no other build of that worktree (the other mode's `just unit-build`, a gate build) runs while it is in flight, and a build that overlapped one is run again through `just unit-build` after it, whose incremental pass recompiles the files the tool touched on its revert; a run stopped before its end leaves its current mutant applied, which `git apply -R` of that `mutants/<Mutant>.patch` removes before anything else builds or runs. (P48)
- A path-test session checks `/data/core` after every `tools/tla/mutant-paths` run and deletes the cores whose executable (`file <core>`, `execfn`) is a test binary of its own unit build: a mutant item that ends in an abort or a segmentation fault leaves one of about 3 GB per run. (P28)
- A test file is built on the release unit build before its ticket's gate: release compiles with `-Werror`, so a file that builds on optdebug can fail there; the CAS headers go last in a test that includes them, after `#undef FREE` and inside `#pragma GCC diagnostic ignored "-Wredundant-decls"`. (P29)
- Arguments of `just unit-test` carry no `|` and no parentheses: both labels of a whole run are `-L '^[ft][ol][la]d?$'` (fold and tla), and a run whose log has no `tests passed` line ran nothing. (P30)
- A struct of libcubrid with `std::string` members (`BOOT_CLIENT_CREDENTIAL`) is filled inside the library, through a bridge that takes `const char *`: assigned in the test binary, the member is freed with the binary's own empty-string storage and glibc aborts with `free(): invalid pointer`. (P31)
- A unit tree is configured again only through `just unit-build`, never by a bare `cmake <tree>`: the tla fixture items take `CUBRID` and `CUBRID_DATABASES` from the environment of the configure, so a configure from another shell points their database setup at another install; and a `tools/tla/mutant-paths` line counts only when the item ran (`NOTRUN` is a failure). (P32)
- A process a test left behind is killed only as a descendant of the test's own pid (`ps --ppid <pid>`, the pid a `run_in_background` or `$!` gave), never by `pkill -u`, `pkill -x <name>` or a name pattern: every session of this user runs `cub_server`, `cub_pl` and `cub_master` under the same names, so a kill by user or name reaches their processes. It is the class of the CTP teardown incident (root `AGENTS.md`, CTP execution rule: `pkill cub` over `ps -u $USER`). (P33)
- Before a unit run on a tree, no other run of the same tree or port slot is alive (`ps -u $USER -o pid,etime,args`, the tree's path): a selective run left in the background reruns on binaries rebuilt under it, and each fold binary's slot sweep kills the other's servers and namespace holders, so both report failures that are not the code's. (P34)
- An in-process path driver ends a connection (rollback, `boot_unregister_client`) by whether the connection began, never by the error of its last request: a transaction left active at `xboot_shutdown_server` is aborted through `css_push_external_task`, which with no worker pool runs on the main thread and leaves the main entry `TS_FREE`, and only the checkpoint's double write buffer wait then asserts (`thread_prepare_suspension`). A unit install's conf is the engine's own `conf/cubrid.conf` (double write buffer on), which `just unit-build` installs and every incremental install keeps, so one commit gives one result; a value a test needs is appended in the recipe with a one-line reason, never the campaign conf, whose `double_write_buffer_size=0` hid this leak. (P35)
- A path test reads an engine object through a bridge only while the object lives: an object local to a request (`fn_csql_request`'s `csql_tool_wire wire`) is gone once its actor parks at `cmd.done`, so the driver reads the state it ended with (a destructor under `CUBRID_UNIT_TEST_ENABLED` keeps it on its thread, read through `inject`), never the pointer it took at the start; a `_mc` item that alone diverges on such a read is read as this first. (P54)
