# ctp-run: design of the runner

Read this before you change the runner, the split, the exclusions or the image. [SKILL.md](SKILL.md) has the use and the rules, [PITFALLS.md](PITFALLS.md) the incidents.

## Files

| path | what |
|---|---|
| `scripts/ctp_run.sh` | the runner: split, mount, launch, aggregate, merge |
| `scripts/ctp_rerun.sh` | finds the failed cases of a CI run and runs them as a subset |
| `scripts/artifact_root.sh` | the run root, shared by all recipes (`CTP_ARTIFACT_MOUNT` moves it) |
| `scripts/sweep_podman_scopes.sh` | removes empty podman scopes on a cgroup-v1 host |
| `scripts/entrypoint.sh` | the upstream entrypoint plus two local HA hooks, bind-mounted over `/entrypoint.sh` |
| `scripts/volatile_entry.sh` | mounts the volatile overlay, then runs `/entrypoint.sh` |
| `scripts/harvest_weights.sh` | makes a timing table from a finished run |
| `baseline_weights.tsv` | measured seconds for each sql case |
| `colocate.tsv` | order-sensitive dirs that stay on one shard |
| `split.tsv` | sql dirs that are cut into contiguous chunks of equal weight |
| `dirsplit_exclusions.txt` | sql cases that only a dir-split run leaves out, each with its reason |
| `plan_pin.tsv` | the verified 16-shard sql plan (cases dir → shard) |
| `test/run_tests.sh` | all checks of the runner, with fixtures and without CTP |

## Checks after a change

```bash
bash .agents/skills/ctp-run/test/run_tests.sh
```

It covers the split, the runtime conf, the exclusions, invalid options and the HA hooks. `test/image_contract_test.sh`, `test/locale_staging_test.sh`, `test/crash_loop_watchdog_test.sh`, `test/podman_locked_test.sh`, `test/tc_worktree_repo_key_test.sh` and `test/ha_shell_test.sh` use fixtures only.

After an image update, fixtures are not sufficient. Also run small real sql, shell and HA subsets with `just ctp`:

- Compare the number of executed cases with the plan.
- Compare a sql run with `EXCLUDE=''` to one with a custom list: the excluded cases must be absent.
- The source conf must be unchanged. For HA, check both nodes, the query results, the generated conf and the DB owner.
- Inspect only the containers of that run.

## Image

- The image is `docker.io/cubridci/cubridci:test_rl8.10`, pinned by its full digest in `scripts/ctp_run.sh`. It is never built here, and there is no local `Containerfile`. The install is mounted from the host. It has gcc for locale and helper compilation.
- Since 2026-11-18 the digest is `sha256:16034cb1f0965880f62b8b95477c7a6bf6561e28701cfb9c01dbef7131830608` (built 2026-11-12). Its `/entrypoint.sh` is equal to upstream test_rl8.10 `268cda005373a44583e45717e050244e779db4da` (`docker/ci/docker-entrypoint.sh`).
- These parts come from upstream: the DB directory of the node account ([#120](https://github.com/CUBRID/cubridci/pull/120)), testcase source pinning and provenance ([#121](https://github.com/CUBRID/cubridci/pull/121)), and `TEST_SCENARIO` / `TEST_EXCLUDE` with fresh runtime confs ([#123](https://github.com/CUBRID/cubridci/pull/123)). The verbs `cases`/`keep`/`results`/`evidence` (#127, #134) are not used here. The JDK is pinned (#141).
- `--image <ref>` overrides the default. To go back to an older image, also restore the entrypoint and the options of that time.
- `jdbc` accepts no scope option and `sql_by_cci` only `TEST_SCENARIO`. See [Running part of a category](https://github.com/CUBRID/cubridci/blob/452b7be0cee601b9efd59a1d9c9faf89886d255f/README.md#running-part-of-a-category).

## Scope and exclusions

The host selects and splits the cases before the launch. Each container gets `TEST_SCENARIO` with the materialized suite root and `TEST_EXCLUDE` with the staged list (`conf/ctprun_exclusions.txt`). An override inside the container would not agree with the planned count, so the runner rejects these `--env` names. It also rejects the retired names `CTP_SCENARIO`, `CTP_EXCLUDE`, `SHELL_SCENARIO`, `HA_SCENARIO` and `MEMORY_SCENARIO`, also when they are empty. Every other `--env NAME=VALUE` goes to each container.

```bash
TC_REF=develop just ctp sql _01_object/_01_type/_004_integer
TC_REF=develop EXCLUDE="$PWD/my-exclusions.txt" just ctp sql _01_object/_01_type/_004_integer
TC_REF=develop EXCLUDE='' just ctp sql _01_object/_01_type/_004_integer
TC_REF=develop CTP_ARGS='--dry-run' just ctp sql _01_object/_01_type/_004_integer
TC_REF=develop CTP_ARGS='--env CUBRID_WM_SORT_NEW=1' just ctp sql _01_object/_01_type/_004_integer
```

| List entry | Meaning |
|---|---|
| sql, medium: `_01_object/.../cases/example.sql` | path relative to the suite root, by the `containPath` rules of CTP |
| shell: `shell/_06_issues/.../cases/example.sh` | substring with the category prefix |
| ha_shell: `HA/shell/.../cases/example.sh` | substring with the HA prefix |

The default list of ha_repl is `sql/config/daily_regression_test_exclude_list_ha_repl.conf`.

## Runtime conf

- Upstream copies `sql.conf`, `medium_dev.conf` and `shell_ci.conf` to `sql_runtime.conf`, `medium_runtime.conf` and `shell_runtime.conf` (`conf/<suite>_runtime.conf`), and makes `ha_shell_ci.conf` from `shell_ci.conf`. Look at these files, not at the stock conf. The `[scope]`, `[pin]`, `[conf]` and `[provenance]` lines of `console.log` show the values.
- `CONF=<cubrid.conf>` goes into the shard's source conf before that copy. The host CTP is not edited.
- Shard copies have no `.git`, so upstream can print `unknown`. `provenance.tsv` of the host has the refs.
- The pinned parameters (user decision, 2026-09) go into `[sql/cubrid.conf]` for sql and medium, which CTP reads for both, and into `[common]` of the install conf for shell and HA. They are applied before `CONF=`. Without them, the campaign conf of `just conf` would give `parallelism=24`.
- `max_clients=20` applies only to sql and medium: 16 or more shards share a pids cgroup with `pids.max` 8192. 124 shell cases set `max_clients` themselves.

## Split

- **sql splits by cases dir** (user decision, 2026-09; ADR 0017 D9). Measured weights and greedy LPT balance the shards. `--by-category` gives the old bulk split, `--by-case` a finer one, `--no-split` ignores `split.tsv`.
- A dir enters `split.tsv` only after its chunks passed on their own. Today it is only `_005_reorganization`.
- shell and HA split by test dir, because the dir also has the answers, sources and helpers of the case. sql and medium copy only the assigned case files.
- medium changes one shared dataset, shell_perf measures time, and an HA shard is a pair of containers. Therefore they have one shard.
- **Cases that need the order of CI**:
  - Session state, such as `last_insert_id()`: `colocate.tsv` pins the dir with its CI predecessor.
  - Catalog order without ORDER BY (`_001_db_class/1003.sql`), or a hang that a fresh server causes (`_06_merge_statement/_20_adhoc_merge_1.sql`, xmilex-git/workspace#350): `dirsplit_exclusions.txt`. CI and `--by-category` keep these cases.
- The plan is computed before `dirsplit_exclusions.txt` is applied. A new entry therefore moves no dir.
- **The plan is pinned** (`plan_pin.tsv`, user decision 2026-09-24). A whole sql run on 16 shards keeps each known dir on its shard, and LPT places only the new dirs. A new dir of a colocate group goes to the shard of that group. A group whose pinned dirs are on different shards is placed as one.
  - Not pinned: subsets, `--by-category`, `--by-case`, `CTP_ARGS=--no-plan-pin`, and another shard count.
  - The runner warns when the heaviest shard is over 110% of the mean.
- **To pin again**: run with `CTP_ARGS=--no-plan-pin`, verify that plan with two full runs, and copy its `<out>/plan_pin.tsv` over the bundled one. A case that fails in the same way on each run of the new plan goes into `colocate.tsv` or `dirsplit_exclusions.txt`.
- The shard count is limited by free RAM (~3GB a shard) and by the pids cgroup (~400 a shard). When pids are short, the runner waits up to `CTP_PIDS_WAIT_SECS` (900) before it uses fewer shards.
- A check proves that each planned case has exactly one shard. The executed sql and medium totals must equal the plan. Shell and HA can skip cases by macro, but a run that executes nothing is refused.
- medium beside sql uses the same TC ref. It does not run with DIRS, `ctp-rerun` or `EXCLUDE`, because these are per suite. Its output is in `<artifact root>/medium-beside-sql-*.log`.
- A lock for each repository protects the creation of worktrees. Worktrees are keyed by repository (`tc-worktrees/<repo>/<ref>`).

## Volatile databases (sql, medium, shell)

CTP makes its databases in an overlayfs with the kernel option `volatile`, so each fsync returns at once. The shard and its database are thrown away, so only a crash of the host could lose data. `CTP_VOLATILE=0` (or `--no-volatile` in `CTP_ARGS`) uses a plain bind.

- The shard gets `--cap-add SYS_ADMIN` for the mount only. `scripts/volatile_entry.sh` mounts the overlay, looks for `volatile` in `/proc/self/mountinfo`, drops the capability with `setpriv --bounding-set=-sys_admin`, and runs `/entrypoint.sh`. A failed mount stops the shard.
- Evidence: a `[volatile] /home/CUBRID/databases: overlayfs volatile` line at the top of `shard_N/console.log`, and `volatile=` in the provenance.
- sql and medium: `/home/CUBRID/databases`. shell (user, 2026-10-20): the testcases copy (`/home/cubrid-testcases-private-ex`), `CUBRID_DATABASES` (`/home/CUBRID_DB`) and `$CUBRID/databases`. Writes are in `shard_N/volatile/<target with / as _>/upper/`.
- Not with ha_shell, ha_repl or `--overlay`: two nodes cannot mount one workdir.
- A used workdir refuses a second mount (`work/work/incompat/volatile`), so each run makes new dirs. Its `work/` has mode 000 and needs `podman unshare rm -rf`.
- The mount needs Linux 5.11 or newer. Podman's `-v src:dst:O` cannot pass `volatile`.
- On this host (2026-09-24), 5,000 autocommit INSERTs took 5.73 s instead of 9.08 s, with 59 device flushes instead of 5,642. `dd oflag=dsync` does not show the gain; CUBRID uses fsync and fdatasync (`fileio_synchronize`).

## Shell and HA locale

- CTP deletes the generated locale libraries before each shell and HA case. When `cubrid_locales.txt` equals `cubrid_locales.all.txt`, the runner clears its active entries in the private copy of the install. The built-in locales then work, and a case that needs more calls `do_make_locale`.
- Shell and HA shards get no prebuilt `libcubrid_all_locales.so`, and the runner removes the early exit of `make_locale.sh` that `just install-locale` adds. Otherwise a case that builds the library again fails with "make_locale failed".
- Both need a writable copy, so do not use `--overlay`. `--locale-dir` gives a library and a build script, not a locale conf.

## HA pair

- The master runs CTP. The slave runs the `node` mode of the image (sshd and a `qa` account). Each has its own copy of the install and of `CUBRID_DATABASES`.
- Mount `CUBRID_DATABASES` at `$CUBRID/databases` in each node: CTP cleans that path between cases, with the replication logs.
- `just ctp ha_shell ...` takes the thin-csql broker port from `default.broker2.BROKER_PORT` of CTP and gives it to both nodes. A missing, double or invalid port stops the run. For folded clients, the runner changes its private CTP copy to start the slave broker after the heartbeat. These two hooks are local until upstream has them.

## Watchdogs

- **Hang**: CTP has no timeout for a sql or medium case. When a shard prints nothing for `CTP_HANG_SECS`, the runner saves the `cub_server` stacks (`gdb thread apply all bt`), the jstack of CQT, `tranlist` and `lockdb`. Then it stops only that shard. The longest sql case takes 69 s.
- **Cores**: the first core stops all shards, because a crash loop once wrote 1.1T. With `NO_ABORT_ON_CORE=1` (`--no-abort-on-core`), one shard stops after `CTP_CRASH_LOOP_CORES` cores without a passed case between them, or after `CTP_MAX_SHARD_CORES` in total. The disk floor always stops all shards.
- The aggregate names a stopped shard (`STOPPED by a watchdog`, `STOPPED by the crash-loop watchdog`), and `<out>/.dead_shards` lists it.

## Storage

- Runs are on the NVMe home disk, because a run on the HDD spent most of its time in I/O. Cores are on the HDD (`CTP_CORE_STORE` moves them); `just ctp-prune` does not delete them.
- At its end, a run deletes `shard_N/{CUBRID,CTP,testcases,CUBRID_DB}`. `--keep-copies` or `CTP_KEEP_COPIES=1` keeps them.
- An interrupted run does the same in its EXIT trap (timing mark `interrupted_pruned`). The next run sweeps a killed one by its `runner.pid`, with its `ctprun_<run id>_*` containers. It does not touch a run that reached its prune step.
- Merged reports are in `<run>/webconsole/`. `--no-webconsole` skips the merge, `--merge-only <finished-run-dir>` does only the merge.
