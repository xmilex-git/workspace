# Layers, fixtures and timing: what to copy

`SKILL.md` leads here before you write a test. The files are those of develop `c5d82b8d42` (`unit_tests/oos`) and of the fork `cas-fold-v2` (`unit_tests/fold`). The benchmark is `docs/research/unit-tests-oos-benchmark-2026-12-10.md`.

## Layers

Pick the lowest layer that reaches the code.

| Layer | Environment | Fixture | Copy |
|---|---|---|---|
| pure logic | none | none | `oos/test_oos_record_flags.cpp` |
| `SA_MODE` storage | `ServerEnv` | shared `unittestdb`, `RESOURCE_LOCK OOS_SHARED_UNITTESTDB` | `oos/test_oos_delete.cpp` |
| `SERVER_MODE` (MVCC, threads, vacuum) | `ServerModeEnv` | shared `unittestdb`, `RUN_SERIAL TRUE` | `oos/test_oos_server.cpp` |
| SQL through the SA client | `SqlServerEnv` | shared `unittestdb`, `RUN_SERIAL TRUE` | `oos/sql/test_oos_sql_crud.cpp` |
| `CS_MODE` client library | none | none | `oos/test_oos_sql_log_cache.cpp` |
| own database (crash, no logging, damage) | none; a forked child boots | `setup_isolated_db.sh <db>` pair, `RESOURCE_LOCK OOS_DATABASES_REGISTRY` | `oos/test_oos_server_crash_recovery.cpp` |
| installed programs, server and broker | `fold_test_env.hpp` | a CUBRID root of its own for each binary, a port slot `RESOURCE_LOCK` | `fold/test_fold_thin_csql.cpp` (fork) |

## Environments

| Environment | Header | Boots | Notes |
|---|---|---|---|
| `ServerEnv` | `oos/test_oos_common.hpp` | `db_restart ("unit_test", TRUE, "unittestdb")` in `SA_MODE`, `er_init (<prefix>, ER_NEVER_EXIT)` | checks the boot with `assert` (optdebug only, P2); `StopServer` removes the files the test created, commits, `db_shutdown` |
| `ServerModeEnv` | `oos/test_oos_server_common.hpp` | `boot_restart_server (thread_p, false, "unittestdb", ...)` in `SERVER_MODE`; vacuum and the daemons run | `er_init (NULL, ...)`: the default error log; a global `thread_p` |
| `SqlServerEnv` | `oos/sql/test_oos_sql_common.hpp` | the SA client with SQL (`db_execute`) | every `sql/` binary, `RUN_SERIAL TRUE` |
| none, forked child | `oos/test_oos_server_crash_recovery.cpp`, `oos/sql/test_oos_sql_crash_recovery.cpp` | each child boots its own database; the parent kills and restarts | owns an isolated database |
| `fold_test_env.hpp` | `fold/fold_test_env.hpp` (fork) | the installed `cubrid` programs on a CUBRID root of its own per binary | conf, var, log, tmp and databases real, the rest symlinks into the install; ports from the item's slot |

## Fixtures: OOS against fold

| | unit_tests/oos (develop) | unit_tests/fold (fork) |
|---|---|---|
| where the database lives | `$CUBRID_DATABASES` of the unit install | the binary's own root under `FOLD_TEST_RUN_DIR` |
| conf | `scripts/setup_unittestdb.sh` removes old fixture sections from `$CUBRID/conf/cubrid.conf`, backs it up, appends its section, restores the backup on exit | the root's own `conf/`, written by the environment; the install is never written |
| sharing | one `unittestdb` per run (`FIXTURES_SETUP OOS_DB`), reused if it exists; isolated databases `oosnologdb`, `oosrecoverydb`, `oosservercrashdb`, `oosserialdb` (4K pages), `oosformatdb`, `oosconcurdb` | one root per binary, created per run |
| what serializes | `RESOURCE_LOCK OOS_SHARED_UNITTESTDB` (SA), `RUN_SERIAL TRUE` (SERVER, sql/, and every fixture user: the loop at the end of `oos/CMakeLists.txt`), `OOS_DATABASES_REGISTRY` around `databases.txt` | `RESOURCE_LOCK fold_port_slot_<n>`: as many items at once as port slots |
| cleanup | `cleanup_*` scripts stop and delete only databases their setup created (a receipt file) | the root is the run's; nothing outside it is touched |
| memory check | not built in | an `_mc` twin per item |

A new module that needs a server or installed programs follows fold. A module that boots an in-process server follows the environments of OOS. When it changes the conf, it keeps its databases in a root of its own.

## CMake patterns

- OOS: `SA_MODE_TESTS` / `SERVER_MODE_TESTS` lists with a `foreach` that only creates executables; registration is
  separate (`add_test`, then `set_tests_properties` with the fixture and `TIMEOUT`); `sql/` globs
  `test_oos_sql_*.cpp`. One binary is split into several items with `--gtest_filter` lists built by
  `string(CONCAT ...)` (`test_oos_real_vacuum_*`, `test_oos_update_reuse_*`, `test_oos_workspace_*`,
  `test_oos_sql_deferred_write_*`).
- `cmake_language(DEFER CALL oos_check_test_timeouts)`: any item without a TIMEOUT from 1 to 60 stops configure.
- `set_property(TEST ${oos_tests} APPEND PROPERTY ENVIRONMENT "CUBRID_CALL_STACK_DUMP_ON_ERROR=no" ...)`: no call
  stack dumps in the logs.
- fold: `fold_binary (<name> [CCI])` and `fold_item (<item> <binary> <timeout> <filter>)` which also registers
  `<item>_mc` and assigns the port slot round-robin.

## Timing patterns

- **Hold a point**: a function-pointer hook in the engine (`static std::atomic<void (*) (THREAD_ENTRY *)> oos_Test_reclaim_postpone_hook`), which `oos_test_set_reclaim_postpone_hook ()` sets. The hook of the test waits on a condition variable until the test releases it.
- **Parameters**: `ENVIRONMENT "CUBRID_PAGE_LATCH_TIMEOUT_IN_MSECS=2000;CUBRID_FAULT_INJECTION_IDS=800000;CUBRID_VACUUM_WORKER_COUNT=1"` (`test_oos_real_vacuum_latch_timeout`). The server reads `CUBRID_<PARAMETER>` at each parameter load. Fault injection works only in debug and optdebug (`FI_TEST`).
- **Poll until a deadline**: `wait_for_vacuum (pred, timeout_sec)` in `test_oos_real_vacuum_server.cpp` checks every 100 ms. For an event that must not happen, use a short poll that stays false (`drained_early = wait_for_vacuum (..., 3)`, then `EXPECT_FALSE`).
- **Crash**: fork. The child boots and gets `SIGKILL` at the point under test. The next child restarts and checks the recovery.
- **Many sessions**: use C++ threads or the CCI driver (`fold_test_cci.hpp`). A Python driver exists only where many client sessions must run at the same time (`scripts/test_oos_concurrent_insert.py`).
