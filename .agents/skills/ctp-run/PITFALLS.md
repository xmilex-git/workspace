# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

## Gates and baselines

### P1 — gate build type
- Case (2026-09-19/20, wf268 #286): three release-only gates reported `NEW:0 GONE:0` while the branch broke invariants — `assert()` compiles out of release and the answers stayed correct; the first optdebug run showed 365 failures and 74 cores against a baseline of 50 and 1. The same week a "crash regression" was bisected to a commit and then to a fix: every 1-core measurement had used an optdebug install and every 0-core measurement a release one. The defect (a tuple read past the end from `mq_rewrite_order_dependent_query`) was pre-existing on develop — a silent NULL in release, a clean abort in optdebug.
- Source: memory:ctp-gate-optdebug-only, memory:ctp-list-comparison-pitfalls

### P2 — shell is CI's
- Case (2026-09-23, map #312): the user, on seeing a full local shell run: "shell suite 를 전부 로컬에서 돌리고있어..? 그거 하지마 엄청오래걸림.. 나중에 upstream pr 생기면 거기서 CI/CD로 돌릴거야." A full local shell run ties up the host for hours.
- Case (2026-10-20, CBRD-27583 b186/b187): a 2,022 s shell subset ("union 124") sat on the critical path of every push although CI's `/run all` runs the whole suite after the push anyway; the user: "shell을 왜 자꾸 쳐 돌릴까?". The subset earned its time once, confirming the b185 crash fix (CI-1 kinds A1–A4).
- Source: memory:no-local-full-shell-suite, memory:shell-ctp-local-only-for-crash-confirmation

### P3 — engine ↔ testcases skew
- Case (2026-09-21, CBRD-27465): full sql 17465/17466; the one failure (`19_user_cursor_system_view.sql`, DBA counts 550→549) was an engine base that predated #7976 (db_histogram). An A/B run was spent proving it "environmental" before the user named the skew; rebasing was the fix.
- Case (2026-09-29, PR 8034 / #8051): gha-ci cuts `tc/pr-N` from the current TC develop while the engine branch sat on an older develop; `_13_shard_command` (`CACHE_USER_INFO` removed by #7941) and cbrd_27485 (debug assert partition.c:903, whose abort failed the next 4 cases) failed for that reason alone. Fix = `/cubrid-pr-sync` then `/run all`.
- Case (2026-10-17, CBRD-27583): `cbrd_27379/02_hash_join_mode.sql` "hung" (300 % CPU, parallel heap scan workers in `mr_cmpval_char`) on branch and baseline alike — the TC and its engine PR #8001 (SEMI/ANTI hash join) both landed after the base commit. First called "develop common"; the user: "저 엔진 수정을 넣고 돌려야지, 다 최신화하고 진행해".
- Case (2026-10-15, PR #8145): a PR merged green and still broke develop — gha-ci builds the PR head as-is against a `tc/pr-N` tip nobody re-syncs; TCs #3747/#3696 landed after the last sync and went NOK on develop after the squash merge. Before merging a PR that changes shared output (trace, plan text, catalogs), re-sync and `/run all` on the synced head.
- Source: memory:ctp-engine-tc-develop-skew, memory:ctp-shell-false-nok-sources (develop-install skew)

### P4 — install confs are gate inputs
- Case (reason): The accepted states are the factory template of the install's own build commit (what `just incr` leaves) and the campaign conf (what `just build` applies); `conf/cubrid_broker.conf` must be its factory template. Provenance records `CTP_INSTALL_CONF=any`.
- Case (2026-10-18, CBRD-27583 b110): a JDBC smoke runner copied a session cubrid.conf and a `%smoke27583` broker conf into the install two minutes before the gate; the whole CQT workload ran through that broker. Byte-equal results, but not a like-for-like comparison — discarded and rerun after restoring the templates. Shard CAS logs named `smoke27583_*.err` instead of `broker1_*.err` were the tell.
- Case (dpin #334): a counter bench's cleanup trap left `parallelism=0` in the install conf; the next CTP run failed every PX trace TC (18/156) — only the `(parallel workers: …)` lines were missing. One round-trip lost on a "PX regression" that was a conf line.
- Case (2026-10-29, CBRD-27679): a JDBC smoke `up.sh` wrote a `[%query_editor]`-only broker conf into the install and backed up `cubrid.conf` on every start, so its second start overwrote the backup with the smoke conf and `down.sh` restored nothing; the next gate's 16 sql shards and medium failed `Cannot connect to a broker … :30000` and sql_by_cci's ccqt dumped a core in every shard before any case (0 cases run in all three). Back up once (`[ -f bak ] || cp`), back up the broker conf too, and restore both from the untouched release install of the same build if in doubt.
- Case (2026-12-09, PR #8940 r4 review, CBRD-28349): the review's session conf (`supplemental_log=1` for a flashback probe) was in the optdebug installs when `just ctp shell _40_guava/cbrd_28349` ran on them; the shell suite takes `[common]` of the install conf, so the TC's log-size check 5 (threshold 575 bytes a row) read 608 on both develop and the PR head and failed on both. With the install confs back to `supplemental_log=0` the same runs gave 545 and 546, OK.
- Case (2026-12-17, CBRD-29037): an optdebug smoke script applied its conf (`sql_trace_slow_msecs=0`, `parallelism=8`, `stored_procedure=no`, DWB off) to the install with `just conf` and had no restore; the next `just ctp shell` subset failed `cbrd_20145_1` (`;.hist` lock counts 0 against 4, the slow query log ends the watch) and `cbrd_27151` (final checkdb) twice while develop passed, and sql failed `cbrd_27596`. With the factory conf copied back (`cmp` equal to the develop install) the same subsets passed; the smoke script now saves the conf and restores it from an EXIT trap.
- Case (2026-12-18, CBRD-29037, the rule made a runner check): `check_install_confs` in `ctp_run.sh` reads the build's commit from the install's library (`11.5.0.3555-7fd03fc`), takes `conf/<name>` at that commit from an engine clone (origin/develop's when a fork PR head is not fetched) and compares key lines. On the optdebug install of `7fd03fc550` with the smoke conf copied back in, `just ctp shell _06_issues/_17_1h/cbrd_20145_2` stopped before any container with the ten differing lines and the restore command; with `CTP_INSTALL_CONF=any` it ran and passed with `install-conf=any:cubrid.conf=differs,...` in provenance; with the factory conf back it passed as `factory@7fd03fc`. A dry pass over the host's installs classified gha CI builds, the 11.4.7 release line and `just incr` installs as factory, `just build` installs as campaign, and the measurement installs carrying a session conf as refused.
- Source: memory:gate-install-conf-must-match-reference, memory:counter-harness-leaves-parallelism-0, SSOT §3.3

### P5 — the campaign conf has the DWB off
- Case (2026-09-28, #348 triage): the repo's `cubrid.conf` has carried `double_write_buffer_size=0` since 2026-09-16 (with `parallelism=24`, `log_buffer_size=256M`), so every campaign CTP server ran with the DWB off; all the redo-assert observations came from such servers, while 13 kill -9 cycles on a default-conf release server recovered cleanly.
- Source: memory:campaign-conf-disables-dwb

### P6 — fingerprint the install the shards copied
- Case (2026-10-20, CBRD-27583 dev14-a): seven runs launched in the same second from one install; one shard copy carried b187's libraries and six carried b188's — another session had overwritten the install during the copy window. The install's mtime, ctime and `cubrid_rel` still named the old build; provenance.txt records only the install path.
- Case (2026-10-28, dry run): the rule named `shard_0` only, while its own case had one mixed shard among seven — hashing every shard closes that.
- Source: memory:ctp-install-swapped-mid-copy, SSOT §3.1

## Reading a run

### P7 — verdicts come from CTP's own log lines
- Case (2026-09-21, #285/#295): a "29 new regressions" claim came from a release list used as the baseline of an optdebug run, lists that disagreed on the `sql/` prefix (so every case looked new), and a raw answer/result diff that over-reported 16 whitespace-only differences in 17,466. An hour of bisect and two runtime tasks before the premise was checked.
- Case (2026-10-20, CBRD-27583 i1): a shard stopped by the crash-loop watchdog (rc=137) was missing from `failed.list` and the console — `bug_bts_14651` NOK was in neither; feedback.log had it. Its `HH:MM:SS----<case>/cases--- time=N` lines map a core's epoch to its case; CTP reruns a NOK case at the end, so a late core can belong to an early case.
- Source: memory:ctp-list-comparison-pitfalls, memory:ctp-shell-false-nok-sources

### P8 — shell NOKs a `just build` install cannot pass
- Case (2026-10-19/20, CBRD-27583 i1, 239 dirs): `cbrd_27365` 1/2/4 and `cbrd_26851` #16 (XA-less build, proof: remote CAS sql_log `execute … tuple 1` then `end_tran ROLLBACK`, 0 `xa_prepare`); `cbrd_25446`, `cbrd_26349`, `cbrd_24911`, `cbrd_24404/_03_setting` #12/#15 (runner environment, same NOK on develop and branch, OK on CI); `bug_bts_9337` #2 (`wait_until: command not found`); `itrack_1003147` ("Cannot find the proper file for I1003147.result"). Four i18n cases that force-rebuild the locale failed "make_locale failed" until dbc5324 stopped injecting `libcubrid_all_locales.so` into shell shards.
- Case (2026-10-28): the host CTP sat at db90747 (2026-09-16), so the seven cases #4427 moved onto `wait_until` (file_enc_07, hide_cubrid_replay, bug_bts_15156/14305/15489/6199, check_option) could not be judged locally; after fast-forwarding `~/cubrid-testtools` to 7dc9f41 (local conf edits re-applied) all seven ran.
- Source: memory:ctp-shell-false-nok-sources, memory:ctp-engine-tc-develop-skew (wait_until)

### P9 — one abort poisons the rest of the shard
- Case (2026-09-29, A/B of cubrid-testcases#3588): constant_errors, plcsql_slot_gate and parts of analytic_interpolation_keys looked NOK only because of an earlier crash; the rerun reached a second assert the first crash had masked.
- Case (2026-10-12, CBRD-27365, QA's cbrd_27510 report): a 4 GB optdebug core finished writing during the next case, so case 18's crash was charged to 19.
- Source: memory:develop-assert-poisons-later-cases, memory:ctp-engine-tc-develop-skew

### P10 — wall-clock cases
- Case (2026-09-27, #368): `_08_current_date_function/_02_functions/cases/_10_new_time.sql` fails 13:00–14:00 UTC on the day Pacific/Chatham enters DST (`Sep lastSun 2:45s`; next 2027-09-26): Error -495 twice, root ER_TZ_DURING_DS_LEAP -1166. The develop install fails it byte-identically in the same window; a host SA probe does not.
- Case (2026-10-01, PR 8034 gate 07:52 UTC): `_02_addmonths.sql` verdicts #10–#15 NOK — +1 month from Oct 1 02:52 CDT lands on the US DST end (Nov 1), shown as 01:52 CST, so `expect_value=1` while the month diff is 0. The rerun at 08:00 UTC was 26/26 OK. Window: Chicago 02:00–03:00 on the 1st of a month before a US DST change.
- Source: memory:ctp-chatham-dst-day-new-time, memory:ctp-addmonths-us-dst-window

### P11 — shard server logs carry the install's history
- Case (2026-10-18, CBRD-27583 4.6a): one old smoke statement was counted 48 times (16 shards × 3 files) as if CTP had run it.
- Source: memory:ctp-shard-logs-include-install-logs

### P23 — a csql switch one case leaves on
- Case (2026-11-30, PR #8525 review, run sql-20261130T023039Z-994330): develop's `_05_plcsql/_01_testspec/_05_bug_fix/cbrd-27500/cases/cbrd_27500.sql` (testcases #3968) sets `--+ server-message on` at line 6 and never resets it; every later case of shard 2 printed its error text twice and 273 failed. The same 126 dirs rerun in 8 fresh shards passed 1714/1714.
- Source: session 2026-11-30

### P12 — CTP's databases are utf8
- Case (2026-10-17, CBRD-27583 4.8): every SA smoke passed on an iso88591 DB, then 5 CTP cases with non-ASCII session-variable names failed -1386: a CHAR name built with precision = byte length is space-padded when packed for the network in utf8, so the server's byte compare missed it; on iso88591 bytes = characters, and SA mode does not pack at all.
- Source: memory:ctp-sql-db-is-utf8

### P13 — a gha-ci shard "hang"
- Case (2026-10-22, PR #8214, run 39696274206 shard sql 09): the user saw `cbrd_27299_java.sql` "never ends" because its 131,075 PARALLEL_ENABLE refusal lines were the last visible output; it had passed in 15 s. Case 415, `cbrd_27655` (REGEXP empty match), looped forever on an engine without 800d85f48. A hanging case's `Testing` line has no newline yet, so GitHub never shows it.
- Source: memory:ctp-engine-tc-develop-skew

### P24 — gha-ci runs four suites
- Case (2026-12-05, PR #8978, run 47481567937): `just ctp-rerun <run URL>` exited 1 right after "reading the failed shard logs". It grepped only the shell `[TESTCASE]` shape; the first failed job was `sql / shard sql 03`, so grep returned 1 and `pipefail` ended the script before the sql and sql_by_cci NOKs (cbrd_28177, cbrd_28239) or the shell one (cdc view03) were listed.

## Storage and cleanup

### P14 — provenance before rm
- Case (2026-10-08): `sql-20261008T063936Z-975762` / `medium-…-975761`, deleted as "my gate worker's leftover reruns", were another session's PR 7834 gate evidence (`install=…/pr7834/install/head-optdebug testcases=cubrid-testcases@tc/pr-7834`). Its console.log, verdicts and reports were lost; the user was told. `/home/cubrid/ctp-run-out/workspace/` is shared by every session on this host and gate timestamps overlap.
- Source: memory:ctp-run-dir-check-provenance-before-rm

### P15 — recipe parameters are positional
- Case (2026-09-27): `just ctp-prune KEEP=3` made `[ "$i" -le "KEEP=3" ] && continue` fail inside an `&&` list, so every run under `~/ctp-run-out/workspace` was deleted, including the #366 gate runs meant to be the next baseline. Commit 942c904 made ctp-prune refuse a non-numeric KEEP.
- Source: memory:just-recipe-params-positional

### P16 — analyze, then delete
- Case (2026-09-23 → 2026-10-17, four user reminders): "코어 분석된건 지우면서 진행좀" (one crash-looping shard: 170 cores, 393 G; the dpin store: 539 G of diagnosed cores); "CTP 결과도 분석끝났으면 좀 지우고!!" (≈100 analyzed run dirs, 400 G of NVMe); "core 랑 CTP 결과 분석바로바로 해서 정리/제거"; "코어 지워가면서 작업중이지? 디스크 얼마나 사용중이야" (432 smoke DB dirs, 89 G; two run dirs unpruned because 32 exited `ctprun_*` containers were still there; 65 G of cores from builds whose binaries were gone). Cores are sparse: `du`, not `stat`, gives the real size. A volatile workdir needs `podman unshare rm -rf`. Answer a "how much disk" question with a per-location `du` table.
- Source: memory:delete-analyzed-cores

### P21 — an interrupted run must not keep its copies
- Case (2026-11-18): /home held five dead runs (three 16-shard sql runs of 39-42 G, two medium) that stopped at `launched` and never reached the end-of-run prune: shard DB volumes (≈3.3 G each, the volatile overlay's upper) and full copies of the sql tree (232 M per shard, 17,832 answer files for 1,113 assigned cases). The install copies were not the cost: `cp --reflink` left 47 MiB per shard unshared. The user: "ctp한번당 잡아먹는 디스크가 너무많아서". After the fix a 1,425-case shard holds 17 M of testcases; SIGTERM pruned 1.7 G → 44 M with 0 containers left; a SIGKILLed run was swept 3.7 G → 14 M by the next run, and a `CTP_KEEP_COPIES=1` run kept its copies through the next run.
- Source: session 2026-11-18

### P22 — rootless podman transient scopes leak on cgroup-v1
- Case (reason): `ctp_run.sh` and `just` run podman with `DBUS_SESSION_BUS_ADDRESS=disabled:`, which prevents the scopes; the sweep keeps `systemd --user` below `MANAGER_MAX_NAMES` (131,072).
- Case (2026-11-25): `/run/user/350001/systemd/transient/` accumulated 131,025 transient `.scope` files (131,002 `podman-<pid>.scope`, 2 `rootless-netns-*.scope`, 20 `tmux-spawn-*.scope`, 1 `podman-pause-2504f9fb.scope`) because legacy cgroup-v1 inside a container never notifies `systemd --user` when a scope cgroup empties. Once `systemd --user` hit `MANAGER_MAX_NAMES` (131,072), `systemctl --user daemon-reload` stalled inside $O(N^2)$ `unit_get_members_mask()` over `user.slice` (PID 42 RSS 368 MiB) and wedged 20 active CTP `podman` commands plus `agy remote-control`. On Podman 4.9.4, `--cgroup-manager=cgroupfs` and `DBUS_SESSION_BUS_ADDRESS=""` still leaked `podman-<pid>.scope`, whereas `DBUS_SESSION_BUS_ADDRESS=disabled:` created 0 scopes on both `podman ps` and `podman run`.
- Source: session 2026-11-25

## Small runs

### P17 — the single-case fast path
- Case (reason): A single-case run costs about 45 s of container setup around a 1 s case; one arm after the other, or a repeat for a missing `.result`, makes one case take ten minutes.
- Case (2026-09-29, PR 7866 cbrd_26473): each single-case run took ≈45 s (the case: 1.3 s), yet the check took 13 minutes — the first attempt died on a jar-less install, the prompt omitted `CTP_KEEP_COPIES=1` so run A was repeated, and the runs went one after another. The user: "그 1건 돌려보는데 시간이 이렇게 많이걸려?".
- Case (2026-10-07, CBRD-27365): `_36_guava/cbrd_27485` is in `dirsplit_exclusions.txt`; the A/B on gha-ci develop archives needed `EXCLUDE=''` to run it alone.
- Source: memory:single-case-ctp-fast-path, memory:ctp-engine-tc-develop-skew

### P18 — `CONF=` is not for stored_procedure
- Case (2026-09-21, wf268 #285): a campaign `ctp-conf.conf` delta of `stored_procedure=yes` passed via `CONF=` was a no-op, which made candidate-only runs comparable with the cited upstream CI baseline.
- Source: memory:ctp-stored-procedure-default-and-ci-baseline

### P19 — release lines without PX refuse the pin
- Case (2026-10-30, TC backports cubrid-testcases#3948 / private-ex#4648 on release/11.4 `52d4301a2`): the first sql and shell runs died at server start with "The 'parallelism' parameter at line 58 in file '/home/CUBRID/conf/cubrid.conf' : Unrecognized keyword" (sql 0 of 2 cases ran, shell 3 NOK at createdb); copying the worktree's `conf/cubrid.conf` over the install's and rerunning with `CTP_PIN_PARAMS=0` passed 2/2 and 3/3.

### P20 — wait on the runner, not on a pattern
- Case (reason): `rc=` also matches `ref-src=` in the provenance line, and a zsh `( … ) &` pair reports its completion early.
- Case (2026-11-04, PR #8056 review): a `( just ctp sql … ; echo "sql rc=$?" ) & ( just ctp shell … ) & wait` pair under zsh reported completion within seconds while both runners kept going; an `until grep -q 'rc='` wait then matched `ref-src=--pr 8056` in the provenance line, and a duplicate shell run was started and had to be stopped and its container removed. The runners' `RESULT: PASSED` lines (sql 12/12, shell 1/1) were the real end.
- Source: session 2026-11-04

### P28 — podman gives up while its database is locked
- Case (reason): under load a podman command ends with `Error: database is locked`. This says nothing about the container. `podman wait` then gave rc 255, and `podman logs` wrote the error into `console.log`, so the counts of the shard became 0. The runner now repeats both commands (`CTP_PODMAN_TRIES`, `CTP_PODMAN_PAUSE_SECS`).
- Case (2026-12-28, CBRD-28986): `sql-20261227T195431Z-3371565` said "one or more shards crashed" with 18,320 of 18,320 cases passed and no core: shards 0 and 1 had rc 255. `sql-20261227T200039Z-3690985` lost shard 0 (1,050 cases), and `medium-20261227T200037Z-3690984` lost all its cases.
- Source: work sessions cbrd-28986-dates and cbrd-28986, 2026-12-28

### P27 — a PR's whole suite runs in its CI
- Case (2026-12-06, user decision with the orchestration skills, ADR 0081): one work session per issue now shares this host with the others, and a 16-shard whole suite of one session starves the builds and smokes of the rest, while the PR's gha-ci `/run all` runs the same suites off this host. The user: "pr이 있는경우 여기서 테스트하지말고 ci run all 에 맡기라고 적어놓자."
- Source: cubrid-orchestrate grilling session, 2026-12-06

### P25 — a flat cases directory is one shard's unit
- Case (2026-12-08, CBRD-28680 TC parent-directory run): `SHARDS=4 just ctp sql _13_issues/_26_2h` put all 240 cases on shard 0 (240 success, 0 fail, 0 cores) and left shards 1-3 empty; each ended rc=1 with "no summary_info under /home/cubrid-testtools/CTP/sql/result; nothing was tested", the table marked them CRASHED, and the runner printed `ERROR: one or more shards crashed.` / `RESULT: FAILED`.
- Source: work session cbrd-28680, 2026-12-08

### P26 — the host CTP checkout fell behind the CI's
- Case (2026-12-11, cubrid-testcases#4979 review): both host checkouts sat at 8af4f3b, 14 commits behind origin/develop (before CUBRIDQA-1704's consolidated answers, #820); a local sql/medium run on a TC branch after bfe6a0dcd printed NUMERIC and FLOAT text the answers no longer hold. The daily pull timer covers only the engine and TC checkouts. The user: "ctp 테스트 전에 항상 받아오게 레시피 해둬. just로."
- Source: the user, to the orchestrator session

### P29 — the whole HA suite does not end here
- Case (2026-12-30, PR 9605): `just ctp ha_shell` without a directory held the test lane of the host. After 32 minutes 4 of 394 cases were done (734, 59, 224 and 168 seconds), on a build that was already out of date. Nobody had looked at the speed. The user saw that the work was slow.

### P30 — rootless containers refuse ICMP sockets when ping_group_range includes gid 0
- Case (2026-12-30, CBRD-28848, `ha_shell` `cbrd_25651_2`): the host has `ping_group_range = 0 0`, so `ping` as `qa` (gid 1000) returned `Operation not permitted`, and `master_hb.err` looped on `PING failed for host 10.89.3.1` / `Datagram socket error` without restarting `cub_server`. Passing `--sysctl net.ipv4.ping_group_range='0 2147483647'` failed with `crun: Invalid argument`; `0 65535` and `0 1000` clamped to `65534 65534` because `gid_map` maps `0 -> 350000` and `1..65536 -> 100000..165535`. `--sysctl net.ipv4.ping_group_range='1 65536'` maps contiguously inside the subgid range and lets `qa` ping (`1 received, 0% packet loss`).
