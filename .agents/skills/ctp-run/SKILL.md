---
name: ctp-run
description: >-
  Run any CUBRID CTP suite — sql, medium, shell, HA/shell — inside isolated
  rootless-podman containers: the whole suite in parallel shards, an arbitrary
  subset in one shard, or exactly the cases that failed in CI. Use when asked to
  run CTP / a regression suite / shell tests / medium / HA tests, to "run ctp in
  parallel", "shard the sql suite", "reproduce the CI failures locally",
  "ctp 병렬 실행", "shell TC 돌려", "CI 실패분 재현", or "딸깍 ctp". Host-side CTP is
  forbidden (its teardown pkills every cub_* of this user), so this is the only
  way CTP may run. Requires podman; without it use --dry-run to validate a split.
---

# ctp-run: the CTP runner

`(P<n>)` points to the incident in `PITFALLS.md`. `README.md` explains the design of the runner: read it before you change the runner, the split or the image.

```bash
just ctp <sql|medium|sql_by_cci|shell|shell_perf|ha_shell|ha_repl>  # whole suite (whole sql also runs whole medium beside it)
just ctp sql+medium                               # the same sql + medium pair, explicitly
just ctp <suite> <DIR> [<DIR> ...]                # subset (scenario-relative dirs)
just ctp-rerun <PR | CircleCI job | gha-ci run URL>   # exactly what failed in CI
```

## Terms

- **run**: one `just ctp` or `just ctp-rerun`. Its evidence is in one run dir under `~/ctp-run-out/<tooling-repo>/`.
- **shard**: one container that runs one slice of a suite on its own copy of the install.
- **gate**: a run whose verdicts decide a push or a merge. It is compared with a **baseline**: the last run of the reference build with the same build type.
- **build type**: `optdebug` (asserts on) or `release` (asserts compiled out). Never compare across them.
- **TC ref**: the testcases commit of the run (`PR=` gives `tc/pr-N`, or `TC_REF=`).
- **skew**: the engine and the TC ref come from different develop commits. It fails cases that the change does not touch.
- **stopped shard**: a shard that a watchdog ended. Its verdicts are only in its feedback.log.

## Always

- **Run CTP only in a container.** The teardown of CTP runs `pkill cub` and `kill -9` on every process of this user, on any port. Never run `ctp.sh` on the host. Never add a host-side recipe.
- **Name the TC ref**: `PR=<n>`, `TC_REF=<ref>`, or `WORKSPACE` (its branch gives the PR). Without one, the runner refuses. Host checkouts stay untouched: a ref becomes a git worktree.
- **Do not shard medium, shell_perf, ha_shell or ha_repl.** The runner refuses `SHARDS>1` and prints the reason.
- **Keep `data_buffer_size=512M`** on every server that you start on this host.
- When the runner refuses something, it prints the reason and the correction. Obey it; do not work around it.

Check the host one time: `podman run --rm --cgroupns=private docker.io/library/alpine true` exits 0. A one-off container of your own also needs `--cgroupns=private`.

## Choose the run

- **Open PR**: the whole suite runs in its CI (`/run all`), never here. Run only subsets here: the touched dirs, or `just ctp-rerun`. Work without a PR can run a whole suite here. (P27)
- **ha_shell**: never run the whole suite here. It has 394 cases in one shard, one after the other, and does not end in a day. Name the directories, 10 cases at most. (P29)
- **shell**: never run the whole shell suite here. Run a shell subset one time, directly after a crash fix, with the dirs that crashed. Take every other shell verdict from CI. (P2)
- **Local gate**: whole sql, which brings medium, plus the sql dirs of the change.
- **Small check**: run candidate and control at the same time. If you need the `.result`, set `CTP_KEEP_COPIES=1` in the first command. If the case is in `dirsplit_exclusions.txt`, set `EXCLUDE=''`. (P17)
- **Subset**: it uses 1 shard; `SHARDS=N` splits a large one. One flat `cases/` directory (`_13_issues/_26_2h`) always runs on shard 0. With more shards, the empty ones end `CRASHED` and the run prints `RESULT: FAILED`. Then read the counts of the shard table. (P25)
- **sql_by_cci**: the sql cases through the CCI driver. A case compares with its `.answer_cci` if there is one, else with its `.answer`. It refuses `EXCLUDE`. Failed cases are in `CTP/result/sql_by_cci/**/summary.info` (`:NOK:`).
- **ha_repl**: the sql cases on a master and slave pair. CTP adds a PRIMARY KEY to each table and checks the slave after each DML, so a case that passes in `sql` can fail here. Give case files or dirs: `just ctp ha_repl _13_issues/_13_2h/cases/bug_bts_11921.sql`.

| suite | testcases repo | scenario | whole-suite shards |
|---|---|---|---|
| `sql`, `sql_by_cci` | cubrid-testcases | `sql/` | 16 |
| `medium` | cubrid-testcases | `medium/` | always 1 |
| `shell` | cubrid-testcases-private-ex | `shell/` | 7 |
| `shell_perf` | cubrid-testcases-private-ex | `shell_perf/` | always 1 |
| `ha_shell` | cubrid-testcases-private | `HA/shell/` | always 1 (2 containers) |
| `ha_repl` | cubrid-testcases | `sql/` | always 1 (2 containers) |

## Knobs

Write environment knobs before `just`. Write recipe parameters after the recipe name, by position: `just ctp-prune 3`. `just ctp-prune KEEP=3` does not set KEEP. (P15)

| Knob | Effect |
|---|---|
| `BUILD=<install>` | install to test (default `$CUBRID`). sql and medium need `<install>/jdbc/cubrid_jdbc.jar`; `just build` installs it |
| `SHARDS=<n>` | shard count |
| `CONF=<file>` | engine parameters that go over the pinned values, for example `parallelism=24` for a PX stress run |
| `CTP_PIN_PARAMS=0` | keep the parameters of the install (see below) |
| `CTP_INSTALL_CONF=any` | accept an install conf that is not a reference state (P4) |
| `EXCLUDE=<file>`, `EXCLUDE=''` | replace the default exclusion list, or use none |
| `CTP_WITH_MEDIUM=0` | whole sql without medium |
| `CTP_KEEP_COPIES=1` | keep the shard working copies |
| `NO_ABORT_ON_CORE=1` | do not stop all shards at the first core. `CTP_CRASH_LOOP_CORES` (5) and `CTP_MAX_SHARD_CORES` (20) still stop one shard |
| `CTP_HANG_SECS=<s>` | seconds without output before a shard counts as hung. The default is 300 for sql and medium, and off for shell and HA |
| `CTP_VOLATILE=0` | databases on a plain bind instead of the volatile overlay, and a container root that syncs at its end |
| `CTP_SYNC=0` | do not update the host CTP checkouts first |
| `TESTCASES_ROOT=<dir>` | root of the testcases checkouts |
| `CTP_ARGS="…"` | other runner options. Shell timeout and NOK reruns: `--env CTP_SHELL_TIMEOUT=<s> --env CTP_SHELL_RETRY=<n>` (default 720 and 1) |

- The runner pins `data_buffer_size=512M`, `parallelism=4` and `max_parallel_workers=100`, and `max_clients=20` for sql and medium. The first line of `provenance.txt` shows `pinned=`.
- For release/11.4 and older, use the branch's own `conf/cubrid.conf` in the install and `CTP_PIN_PARAMS=0`. That server does not start with the unknown keyword `parallelism`. (P19)
- The stock `CTP/conf/sql.conf` already sets `java_stored_procedure=yes` and `stored_procedure=yes`. A `CONF=` that adds only these changes nothing. (P18)
- Before each run, `just ctp-tools-sync` moves `~/dev/cubrid-testtools-worktree/develop` and `~/cubrid-testtools` to origin/develop. It warns when it cannot move one: correct that checkout, or its output differs from CI. (P26)

**Exclusions**: use `EXCLUDE=` and DIRS, not `--env TEST_SCENARIO` or `--env TEST_EXCLUDE`. Your list replaces the default, so copy the default entries that you need. Write a sql or medium entry without the prefix `sql/` or `medium/`. Write a shell entry with `shell/` and an HA entry with `HA/shell/`.

## Gate

A gate is evidence only when everything except the change equals the baseline run.

- Run it on the **optdebug** install. Compare it only with a baseline of the same build type. Give the build type with each failure count. (P1)
- Before the gate, fetch develop of the engine and of cubrid-testcases. Build from an engine tip that is paired with the TC ref. (P3)
- A failure that the branch and the develop baseline share is skew, until `git log <engine-base>..origin/develop` shows no engine PR paired with that TC commit. The same is true for a hang or a catalog count that is off by one. (P3)
- The runner accepts only an install with a reference conf: the factory template of its commit, or the campaign conf of `just build`. When it refuses, restore the conf. Use `CTP_INSTALL_CONF=any` only to test a conf on purpose. (P4)
- When a PX trace case fails, first read `parallelism` in the install conf. (P4)
- The campaign conf turns the double write buffer off. When a crash-recovery fault appears on such an install, reproduce it with a conf that has only `cubrid_port_id`. (P5)
- When another session can rebuild the install, set `CTP_KEEP_COPIES=1`. Report `sha256sum shard_*/CUBRID/lib/libcubrid.so shard_*/CUBRID/lib/libcubridsa.so` for every shard. Before you rebuild an install, warn the sessions that run CTP on it. (P6)
- Set `NO_ABORT_ON_CORE=1`, so that one assert does not end the run.
- Containers set `net.ipv4.ping_group_range=1 65536`, so `qa` can open ICMP sockets for `ha_ping_hosts` (P30).
- It is not a gate when `provenance.txt` shows `fallback` in `ref-src=` (`tc/pr-N` was missing), or when the runner printed `capping to N shards`. Run it again.
- The medium run beside sql has its own run dir and `failed.list`. Report both and clean both.
- A smoke that replaces CTP for strings, collations, names or client/server values runs on an `en_US.utf8` database through a CS client (csql -C or JDBC). The CTP databases are utf8, although the conf says `db_charset=en_US`. (P12)
- Run the counter lane and the SA lane through `tools/fast-gate/` (`fast-counters.sh`, `fast-sa.sh`, prompts `lane-b-fast-prompt.md` / `lane-c-fast-prompt.md`), not through CTP.

## Wait and report

- Run a CTP run as `tools/heavy/heavy test just ctp ...` with `run_in_background`.
- The run is finished when the runner prints `[ctp-run] RESULT:` or when its pid is gone. Do not wait on a loose pattern such as `rc=`. Start two parallel runs from one `bash <script>` that waits on each pid. (P20)
- When the runner says `podman did not answer`, the result of that shard is not known. It is not a crash and not a pass. Run the shard's cases again. (P28)
- Report these facts from the logs, not from a summary:
  - the run dir and the first line of `provenance.txt` (install, TC ref, `pinned=`), with the build type,
  - OK and NOK counts for each suite from the log lines of CTP (P7), and `failed.list`,
  - stopped shards, and core paths with pids.

## Read a run

| File in the run dir | Content |
|---|---|
| `provenance.txt`, `provenance.tsv` | install, image digest, CTP revision, testcases repo@ref(sha), how the ref was chosen |
| `failed.list` | failed cases, in the form that DIRS accepts |
| `timing.txt`, `timing.tsv` | time of setup and cases, for each shard |
| `plan.tsv`, `assignment.tsv`, `units.tsv` | the split |
| `shard_N/console.log` | the output of the container: the primary evidence |
| `shard_N/out/` | CTP result and log, `ctp-conf/` (the conf that CTP used), `cubrid-log/` |
| `shard_N/hang/` | stacks, jstack, `tranlist`, `lockdb` of a hung shard |
| `shard_N/cores/` | link to `/bench/hdd/core/ctp/<run>/shard_N/` |
| `shard_N/assigned_cases.txt`, `exclusions.txt`, `reports/` | cases, exclusions, JUnit |

Read in this order: `provenance.txt` (right install, right ref), `console.log` with its last `[scope]` line, `ctp-conf/`, `hang/`, `cores/`. For shell, the `.result` and `.log` files of a case are in `shard_N/volatile/_home_cubrid-testcases-private-ex/upper/...`.

- Take verdicts only from the `[OK]` and `[NOK]` lines of CTP, never from a diff of `.answer` and `.result`. (P7)
  - sql, medium: `shard_N/out/log/sql_*.log`, or `shard_N/CTP/sql/log/sql_*.log` with kept copies. Pair each `Testing <path>` with the next verdict.
  - shell: `shard_N/out/result/shell/current_runtime_logs/feedback.log`.
  - Remove the prefix `sql/` before you compare two lists of cases.
  - The NOKs of a stopped shard are not in `failed.list` or on the console.
- After a debug assert, every later case of that shard fails with -581, then -669/-677. Find the `Assertion` lines in `console.log` and run the poisoned cases again alone. A core is charged to the case that ran when the write ended, so run that case alone on the same build. (P9)
- The NOKs of a sql shard can start directly after one case, with only extra message lines in `diff -B` (`Semantic: …`, `Execute: …`). Then that case left a csql switch on (`--+ server-message on`). Run the later dirs again in fresh shards. (P23)
- Compare a shell run only with a develop install that was built the same way (`just build`). These shell NOKs come from the environment (P8):
  - only on a local install from before 2026-12-19: DBLink 2PC cases (no XA), cases that read `cm.conf` or count `cubrid service` lines (no CUBRID Manager),
  - cases that edit `$CUBRID/databases/databases.txt` (the runner sets `CUBRID_DATABASES=/home/CUBRID_DB`),
  - `grep -wc 100` on the container IP, answer files named `*.result`,
  - `wait_until: command not found`: the host CTP is older than testtools af69c00. Move it to `origin/develop`.
- When a timezone case changes between two runs, compare the UTC time of the run with the DST changes of its zones. Run develop again in the same window before you suspect a commit. (P10)
- For a count over `shard_N/out/cubrid-log/server/*.err`, select files with `-newermt '<run start, from the run dir name>'` and skip `*_latest.err`. The old logs of the install are in every shard. (P11)

## Reproduce a CI failure

- `just ctp-rerun <URL>` finds the failed cases (CircleCI API, or the NOK lines of the failed gha-ci shards) and runs each in the suite that failed it. It runs the whole directory of a case, because the cases of a directory share state. (P24)
- When a gha-ci shard stops printing, read the last `Testing … (n/N) [OK]` line. Take case n+1 from the `tc/pr-N` tree and check its engine pair against the PR head. (P13)
- Case diffs of gha-ci: `http://192.168.1.48:30080/runs/<run id>/<suite>/shard/<nn>/artifacts/feedback.log` (shell) or `ctp_log.tgz` (sql, sql_by_cci: `.answer` and `.result` of each case).
- Before you classify a CI NOK, run `git log` on the case's answer file on TC develop after the PR base. (P3)

## Clean up

The run root is shared by all sessions. A finished or interrupted run deletes its own working copies and keeps the evidence. (P21)

- Directly after you read the evidence, copy what you need to scratch. Then delete the run and its cores, and keep only the latest passing baseline. (P16)
  - First record the backtrace or the assert text of each core.
  - First `podman rm` the exited `ctprun_*` containers of the run.
  - Do not touch the cores of another session: list them for the user.
- Delete only runs that you started. Find them by the `plan written to <OUT>` line of your own output (medium: `medium-beside-sql-*.log`), never by the time. Compare `install=` and `testcases=` in `head -1 <run>/provenance.txt` before the `rm`. (P14)
- Give `rm -rf` the literal absolute path of the run, and also of its `/bench/hdd/core/ctp/<run>`. When `rm` fails on a volatile `work/`, use `podman unshare rm -rf <literal path>`. Remove `tc-worktrees` with `git worktree remove`.
- `just ctp-runs` lists the runs. `just ctp-prune [KEEP]` deletes all but the newest KEEP of all owners. Do not use it while runs of other sessions are there. (P14)
- When `systemd --user` has many empty `podman-<pid>.scope` units, run `just ctp-clean-scopes`. A podman command of your own needs `DBUS_SESSION_BUS_ADDRESS=disabled:`. (P22)
