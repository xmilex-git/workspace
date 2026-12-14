# PITFALLS — the rules in SKILL.md and the incidents that produced them

Each `P<n>` is one rule. The **Rule** line is the exact sentence SKILL.md carries at the step named in
**Applies at**; keep the two byte-identical. **Case** is the incident that paid for the rule. **Source**
is where the lesson came from.

Adding a case: one `Case (YYYY-MM-DD):` line under the rule it confirms, in the session that hit it.
A new rule only when no rule fits — then add the sentence to SKILL.md in the same commit.

### P1 — a backgrounded `&&` chain holds the ssh pipe
- Rule: Detached work on a node is a simple command with its own redirection, never a backgrounded `&&` chain (P1).
- Applies at: Steps 3 (Run)
- Case (2026-11-06, SF10 load): `ssh node "cd X && setsid nohup bash load.sh > log 2>&1 < /dev/null & sleep 20; …"` never returned: the `&` backgrounds the whole `cd && setsid …` list as a subshell that keeps the ssh stdout open until the load ends. The loop over both nodes stalled on node0, and node1's load started ~2 minutes late.
- Source: this session

### P2 — `/proc/loadavg` in the container is the host's
- Rule: A node is free when no line of its `schedule.txt` overlaps [now, end] — a `송일한` line of another session counts as occupied — and no process outside root, dbus and ssh/bash runs in the container (P2).
- Applies at: Steps 1 (Reserve first)
- Case (2026-11-06, skill design): both nodes reported the identical load average `0.27 0.62 1.61` and 761 tasks; a load gate would call node0 busy while someone benchmarks on node1. The container's own process list is the signal.
- Source: this session

### P3 — `cubrid server start` over an ssh pipe hangs
- Rule: Server start/stop go inside the command with their output redirected to a file — `cubrid server start` holding the ssh pipe hangs the call (P3).
- Applies at: Steps 3 (Run)
- Case (2026-11-06): the same daemon-inherits-the-pipe hang the `cubrid-server-control` wrapper exists for; `exec` sends the command's output to a file on the node and streams it with `tail --pid`, so the daemons hold a file, not the pipe.
- Source: cubrid-server-control "The one rule"

### P4 — 16 GiB cgroup, not the QAHome machine
- Rule: `push` writes it: QAHome values with `data_buffer_size=12G` instead of 15G, because the containers are capped at 16 GiB (P4).
- Applies at: Standard conf
- Case (2026-11-06, user decision): QAHome runs `data_buffer_size=15G`; the containers' `memory.max` is 17179869184, leaving ~1 GiB for the server's threads, sort buffers and eight concurrent loaddb clients — an OOM kill during the load. The user approved 12G and kept `parallelism=32` for plan parity with QA.
- Source: this session

### P5 — the exec group holds `cub_master`
- Rule: The run's servers stop first, through `cubrid server stop` while their `cub_master` still runs, then the exec process groups, then every process whose exe lies under the run dir (P5).
- Applies at: Steps 4 (Release) and the watchdog's cleanup
- Case (2026-11-06, TPC-H 99fa309 vs develop): killing the exec's process group to restart a pass also killed `cub_master` (it does not leave the group), so `cubrid server stop` answered "Could not connect to master server" and the server on the shared SF10 DB was left to a signal; `timeout` puts `csql` in its own group, so the csql survived the group kill too. SIGTERM ended the server in 3 s; cleanup.sh now stops servers first and falls back to SIGTERM, and the exe-path kill catches what `timeout` moved out of the group.
- Source: this session

### P6 — `perf record` writes a build-id cache into `~`
- Rule: `perf record` on a node runs with `--no-buildid-cache`, and `perf report` reads the data inside the run dir before release (P6).
- Applies at: Measuring
- Case (2026-11-06, q18-q21 analysis): eight `perf record -p` runs left `/home/cubrid/.debug` (1.3 GiB of build-id and kallsyms copies) outside the run dir; release printed `CLEANUP DIFF` with `> .debug` and the directory was deleted by hand.
- Source: this session

### P7 — a sequential pass times the previous query's footprint
- Rule: Per-query timing (TPC-H and the like) restarts the server before each query, then times one cold and one warm run of it and reports both (P7).
- Applies at: Measuring
- Case (2026-11-06, 99fa309 vs develop): one warm-up pass then one measured pass of q1-q22 on one server showed q19-q21 20-70% faster on develop, but their plans and fetch counts were identical; only ioread differed, because the old q18 plan read 847K pages and evicted what q19-q21 reuse (19.3 GB data, 12 GB buffer). The user set the per-query restart, cold then warm, on 2026-11-07.
- Source: user decision 2026-11-07

### P8 — two loads of the same SF10 DB are not the same disk workload
- Rule: A and B read the same DB files; a build that cannot open the shared SF10 DB is compared only against builds run on a DB loaded in the same run, never against the shared DB (P8).
- Applies at: Measuring
- Case (2026-11-07, TPC-H 4adcd4090 vs develop): 4adcd4090 cannot open the shared DB (catalog change 5a3e7a14b), so it ran on a DB loaded in the run and q21 showed +8.5% on develop. The same develop build then ran q21 at 18.2 s on the shared DB and 15.7 s on a fresh load with the same script (median of 15). Heap statistics, fetch and ioread were identical and evicting the page cache kept the gap; the fresh load needed ~5% fewer disk read requests for the same 12.2 GB at the same time per request (sda is an AVAGO SMC3108 MegaRAID virtual disk; its rotational=1 does not tell the media). Page placement from the eight parallel loaders differs per load.
- Source: this session

### P9 — an SA-mode process holds the whole buffer pool
- Rule: An SA-mode utility (`loaddb -S`, `csql -S`) allocates `data_buffer_size` (12G) in its own process, so a container runs one at a time and never beside a running server (P9).
- Applies at: Standard conf
- Case (2026-11-07, SA reload of the shared DB): two SA loads ran at once on perf-node0 (the shared `tpch_sf10` and the run's `tpch_e0`); the memory cgroup killed the `cub_admin` of the shared load at lineitem row 35.4M (anon-rss 8.4 GB, `FINISH rc=254`) and left the shared DB half loaded. The same load alone on perf-node1 finished. The node0 DB was deleted and reloaded alone.
- Source: this session

### P10 — `deletedb` leaves the old archive logs
- Rule: `deletedb` leaves the old archive logs (`tpch_sf10_lgar*`) in the DB directory, so they are removed by literal `rm` before the `rmdir` (P10).
- Applies at: Shared SF10 DB
- Case (2026-11-27, reload for develop 9dd488a1b): develop `9dd488a1b` refused the 11-07 DB ("Database is incompatible"); `cubrid deletedb tpch_sf10` returned 0 but left `tpch_sf10_lgar037`..`040` (2 GiB) on both nodes, so the `rmdir` failed and `load-sf10.sh` stopped at `test ! -e`. The four files were removed by literal `rm` and the load restarted.
- Source: this session

### P11 — two loads in CS mode are two different heaps
- Rule: Two DBs that stand for one (a disk format change between A and B) take their heaps from a one-thread `loaddb -S` and are compared by `;info stats` of every table before anything is measured: a CS-mode load always has two or more workers (`loaddb_worker_count`) and its page counts differ from load to load (P11).
- Applies at: Measuring
- Case (2026-11-28, JOB 113 queries, cbed1d5 vs 435b0b7 vs PR 8808): the disk compatibility level changed between the two builds (11.5 to 11.51), so each side had its own DB, both loaded with `loaddb -C`. cast_info came out at 149,498 and 149,502 heap pages, 57 of the 113 plans differed between the two DBs (0 between the two builds that shared one), and the ratios of 24a, 27c, 21c, 33c followed the plans, not the builds. Reloaded with the heap by `loaddb -S` (two loads side by side, `data_buffer_size=5G` each for the load) and the keys and indexes by `loaddb -C -i ... --no-logging-index`: 0 of 580 `;info stats` lines differ, and the 113 plans are the same on three builds.
- Source: user correction 2026-11-28 ("그게 플랜보다는 no logging index나 힙 차이일걸")

### P12 — a warm pass on a buffer smaller than the data still reads the disk
- Rule: A warm number is reported only when the query's trace shows `ioread: 0` on every node; data larger than the 12G buffer is measured with `data_buffer_size=13G`, which the 16 GiB container holds (P12).
- Applies at: Measuring
- Case (2026-11-28, JOB on perf-node0): the JOB data is 12.3G and the standard buffer 12G. After a discarded execution and three timed ones, the trace of 14 of the 113 queries still read pages (8c 100,273, 12c 162,483, 19d 21,054); 12a took 0.33 s where QA's 15G run takes 0.23 s. With 13G and a server restart per query every trace showed `ioread: 0`, 12a took 0.22 s, and 12c moved from +5.1% to -4.5% against the old build.
- Case (2026-11-28, the same run, all 113 queries in one server pass at 13G): the traces of 14 queries still showed `ioread` above 0 (the same 14 as at 12G: 7c 8c 8d 9d 12a 12c 13a 13d 15c 15d 18b 18c 19d 26b; 310,793 to 367,498 reads a pass), on every build alike. A server started for 13 queries (13a and 19d among them) showed 0 on all. The earlier queries' pages and the temporary files of a long pass fill the buffer, so a query whose trace is not 0 is timed again in a pass of its own.
- Source: user question 2026-11-28 ("warm으로 잰거맞아??")

### P13 — a CI build and a local build are two compilers
- Rule: A and B are built by one compiler: a CI archive build (GCC 8.3.1) and a local `just build release` (GCC 8.5.0 until 2026-11-29, CI's GCC 8.3.1 on the host glibc on 2026-11-29, CI's toolchain on the image's el6 sysroot since 2026-11-30, cubrid-build P15) of the same source differ by up to 6% a query, so a build made on this host is compared only with builds made on this host by the same compiler, and the `GCC: ` lines of both libraries (`strings -a lib/libcubrid.so.11.5 | grep '^GCC: '`) go into the report (P13).
- Applies at: Measuring
- Case (2026-11-28, JOB on perf-node0, PR 8808): the head of the PR as the CI built it (GCC 8.3.1, `c25afac126a1`) and as `just build release` built it here (GCC 8.5.0, `82b2da344887`) ran 13 queries three rounds side by side, 13G, `ioread: 0`: the local build was 0.9% to 5.8% faster (19d 5.22 s against 4.92 s, 13a 2.89 against 2.80), 4.25% in the sum. Against the CI build of the commit before the regression 19d was +7.8% as a CI build and +1.6% as a local build; against that commit built here (`29b6a7892769`) it was -1.1%. Three of the 14 queries that looked more than 5% slower were not slower at all between builds of one compiler.
- Case (2026-11-29, TPC-H SF10 on perf-node1, run `20261129-154035-249`): one source (`8d8d353f99`) built here by GCC 8.5.0 (`2d2af48e0779`), here by the pinned GCC 8.3.1 (`11b15f1622ac`) and by CI (`65ec67d6b150`): `instructions:u` on this host differed by 0.13% (8.5.0 vs 8.3.1) and 0.55% (vs CI) over 22 queries, yet warm wall time differed by up to 10% a query: q13 4.86 s (CI) against 5.29 s (8.3.1 here) and 5.38 s (8.5.0), and q1 2.43-3.10 s on the 8.5.0 build against 2.45-2.55 s on both 8.3.1 builds, whose parallel workers used less CPU but stood idle longer; two 8.3.1 builds differed by 8% on q13 because the CI build links CentOS 6's glibc (`memcpy@GLIBC_2.2.5`) and differs in code.
- Source: this session

### P14 — the nodes have no rsync and no node names
- Rule: A file the run needs beside its installs (a dump, a query kit, a script) goes into the run dir by `tar -cf - <dir> | ssh cubrid@<node-ip> 'tar -C /home/cubrid/perf-runs/<run> -xf -'` or `ssh … 'cat > file' < file`, and its sha256 is compared on both sides: the nodes have no `rsync`, and `reserve` takes the node's IP, not its name (P14).
- Applies at: Steps 3 (Run)
- Case (2026-11-29, JOB on perf-node0, PR 8808): `rsync` of the 2.6G JOB dump to the run dir ended with "connection unexpectedly closed (0 bytes received so far)", code 12, because the node has no `rsync` binary; `ssh … "cat > file" < file` copied it and the sha256 matched (`32708af4ca055768`). In the same run `perfsrv.sh reserve 480 perf-node0` ended with "Could not resolve hostname perf-node0"; `reserve 480 192.168.1.248` reserved the node.
- Source: this session

### P15 — `perf` attached to the server changes which build is faster
- Rule: Wall time is measured with no `perf` attached to `cub_server`: `perf stat -p` or `perf record -p` around a timed run reordered the builds of one source, so counters and profiles come from separate runs of the same query, and a per-thread view taken during a timed run reads `/proc/<pid>/task/*/stat` and `status` before and after it (P15).
- Applies at: Measuring
- Case (2026-11-29, TPC-H SF10 on perf-node1, runs `20261129-154035-249` and `20261129-180600-249`): six interleaved restarts per build of q1 with `perf stat --per-thread -e task-clock,cycles:u -p <pid>` around each timed run gave the GCC 8.5.0 build 2.63 s and the two GCC 8.3.1 builds 2.82 s and 2.81 s; the same loop without perf gave 2.60 s against 2.55 s and 2.49 s, with the 8.5.0 build at 2.43-2.92 s, and the earlier wall pass without perf had 2.81 s against 2.54 s and 2.50 s. q13 moved the same way (8.5.0 fastest under perf, 8.3.1 here slowest; without perf the CI build fastest by 10%).
- Source: this session

### P16 — wall time on the perf servers first, the development host only by exception
- Rule: Performance is judged by wall time on these servers, TPC-H SF10 included: its buffer size and parallelism are cut to fit a node (16 GiB, 8 cores) rather than moved to the development host. The development host measures only what cannot run here, and then by wall time measured twice, each run recorded with the host load at that moment (`uptime` and `vmstat 1 5` beside it); its `perf stat -e instructions:u` counts serve only serial execution.
- Applies at: choosing where and how to measure
- Case (2026-12-06, user decision with the orchestration skills, ADR 0081): until then the development host judged speed by `instructions:u` and wall time decided only here. With one work session per issue sharing that host, the user reversed the order: "성능테스트는 성능 테스트서버를 최대한 사용하고 최대한 wall time으로", "TPCH-SF10은 성능서버가 원칙이야. 버퍼크기 및 parallel 정도는 타협. 이 호스트에서 잴때는 그시점의 부하를 기록한 wall time으로 2번재는걸 원칙으로. instruction은 직렬실행인 경우에만 지표로 사용."
- Source: cubrid-orchestrate grilling session, 2026-12-06

### P17 — a run DB for a newer develop is loaded again by every session
- Rule: The shared SF10 DB follows develop: when the develop build to measure cannot open it (a disk format change), it is replaced on both nodes in that reservation — `cubrid deletedb tpch_sf10` with `CUBRID_DATABASES=/home/cubrid/databases` and the build that loaded it, then `load-sf10.sh` with the new build into the shared path, not a run DB — and `load-sf10.sh` records the loading build in `tpch_sf10.loaded`, so the next run reuses it instead of loading again; only a build older than that one gets a run DB, deleted at release (P17).
- Applies at: Shared SF10 DB
- Case (2026-12-07, CBRD-28459 Q3 cold re-check): develop `7ccb5bc867` refused the 11-27 shared DB ("Database is incompatible"), so the run loaded its own `tdev` (~40 minutes), which release would have deleted and the next session would have loaded again. The user: "적재할때 이전 db 지우던가, 이번에 이 커밋 기준으로 적재했으니 다음 작업에서 응용하던가, 할때마다 적재 안하게 처리해줘". On perf-node0 `tdev` was salvaged into the shared path: `cubrid copydb -F /home/cubrid/databases/tpch_sf10 -d tdev tpch_sf10` copied only the main volume and logs and left the four `_x00N` volumes in the run's `tdev/` (renamed, about to be deleted by release), so two `cubrid renamedb -E /home/cubrid/databases/tpch_sf10` renames moved them and the `lob-base-path` of the line was fixed by hand; perf-node1 was reloaded by `load-sf10.sh` into the shared path. `load-sf10.sh` now writes `tpch_sf10.loaded`, which `status` prints.
- Source: user instruction 2026-12-07

### P18 — the other node's writes land on the same disk
- Rule: The nodes share one disk: a cold or I/O-bound measurement records the disk's bytes read and written (`/proc/diskstats`, device `sda`) before and after each timed run beside the server's own `read_bytes` (`/proc/<pid>/io`); a run during which the disk took 10 GB or more of writes that were not the run's is marked and left out of the median, and A and B stay interleaved so the remaining drift falls on both (P18).
- Applies at: Measuring
- Case (2026-12-07, tpch-sf100 read-ahead on/off, perf-node1 run `20261207-174738-249`): perf-node0 was reserved 18:10-21:50 by another user running `dtest.sh`. During the two cold runs of q9 with read-ahead off the shared `sda` took 136.79 GB and 137.12 GB of writes (504.2 s and 536.2 s), and during two read-ahead-on runs 48.69 GB and 39.66 GB (157.8 s and 154.3 s against 123.1 s before 18:10); the q3/q7/q4 runs with under 6 GB of foreign writes kept their on/off ratio within 3% across repetitions. Without the diskstats columns the q9 rows would have read as "read-ahead off is 4x slower".
- Source: this session

### P19 — the page cache of a 16 GiB node holds most of SF10
- Rule: Data larger than memory is measured with the page cache held down by a touched anonymous-memory balloon started before the server (`mmap` with one write per 4K page, `oom_score_adj` 1000), because the container's cgroup memory files are read-only; with swappiness 1 it stays resident, and the report gives the balloon's `VmSwap` and the `cache` line of `/sys/fs/cgroup/memory/memory.stat`, and checks that the data a test must not cache is larger than that measured cache (P19).
- Applies at: Measuring
- Case (2026-12-07, tpch-sf100 SF100 imitation): a 1536M buffer alone left about 13 GB of page cache, which holds most of the 17 GB SF10 data, so buffer misses would have been memory copies instead of device reads. A 10G balloon kept the cache at 3.9-4.0 GB through every restart of the run (balloon `VmRSS` 10,489,xxx kB, `VmSwap` 0): orders (2.4 GB) fits, lineitem (11.2 GB) does not, as on the QA SF100 server. For the disk-level tests a 14G balloon held the cache at 1.9 GB; the first page set built "to exceed the cache" had 1.85 GB of distinct pages, fit, and showed no re-reads (device 1.86 GB random vs 1.87 GB sorted); the 1-in-2 set (4.63 GB) did.
- Source: this session

### P20 — a query edit that turns a feature off also turns off others
- Rule: A feature turned off for the control run changes only that feature: before any timing, the control's trace is compared with the measured run's (result, fetch counts, SUBQUERY_CACHE and MEMOIZE lines, ioread) and its profile shows the feature's functions gone; when no parameter or hint turns it off, an environment switch in a scratch build of the same source is the control, never a query edit (P20).
- Applies at: Measuring
- Case (2026-12-14, ws perf-q2-batch, CBRD-28887): the batched join has no parameter or hint, so the first control added `and random() >= 0` to TPC-H Q2 (a reuse-unsafe expression sets XASL_NO_ROW_BATCH). The trace showed it also turned off the subquery cache (hit 23,562 / miss 7,854 became 31,416 executions) and an outer MEMOIZE, so the control did four times the work. A scratch build with `CUBRID_NL_BATCH_OFF` at the start of qexec_nl_batch_arm gave equal fetch counts, cache and MEMOIZE lines, and a profile without qexec_execute_scan_batch / qexec_nl_batch_copy_lists; the develop install measured beside it (109.3 vs 108.0 ms) showed the switch cost nothing.
- Source: this session
