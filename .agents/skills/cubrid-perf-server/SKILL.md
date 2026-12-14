---
name: cubrid-perf-server
description: "Measure CUBRID performance on the team's two dedicated perf servers (perf-node0/1, 8 cores and 16 GiB each, 13:00-22:00 KST) through one script: reserve a free node in its schedule.txt, push a local install, run the benchmark, pull the results, and leave the node as it was. Use whenever a performance number decides something (A/B of a fix, a regression check, TPC-H timing), when the user says '성능 테스트', '성능 서버', '벤치 돌려', 'wall time 재', 'TPC-H 시간 재', or when this host is too loaded to time anything."
argument-hint: "<status|reserve|push|conf|exec|pull|release> ..."
---

# CUBRID perf servers

Performance is judged by wall time on these servers, TPC-H SF10 included: its buffer size and parallelism are cut to fit a node (16 GiB, 8 cores) rather than moved to the development host. The development host measures only what cannot run here, and then by wall time measured twice, each run recorded with the host load at that moment (`uptime` and `vmstat 1 5` beside it); its `perf stat -e instructions:u` counts serve only serial execution. (P16)

## Terms

See `GLOSSARY.md` → "성능 서버": **성능 서버**, **예약**, **빈 성능 서버**, **예약 연장**, **공용 SF10 DB**.

- **run**: one reservation and everything it put on the node, all under `/home/cubrid/perf-runs/<run-id>/`
  (installs, run DBs, outputs, `cleanup.sh`, `watchdog.sh`). Its local evidence lives in
  `/home/cubrid/perf-run-out/<run-id>/`.

## The servers

| node | address | cpuset | memory |
|---|---|---|---|
| `perf-node0` | `cubrid@192.168.1.248` | 0-7 (NUMA 0) | 16 GiB cgroup |
| `perf-node1` | `cubrid@192.168.1.249` | 8-15 (NUMA 1) | 16 GiB cgroup |

Both are podman containers on one Xeon Silver 4110 host and share the disk `/dev/sda5`. They run 13:00-22:00
KST (the start moved from 12:00 to 13:00 on 2026-11-14) and are stopped outside that window; `/home` survives the restart. Login is by this host's SSH key
(installed 2026-11-06); the password is never written down. Rocky 8.10 matches this host, so a release install
built here runs there as is (the RPATH points at the local prefix, `exec` sets `LD_LIBRARY_PATH`).

## Steps

All commands are `S=.agents/skills/cubrid-perf-server/scripts/perfsrv.sh`, run from the tooling repo.

1. **Reserve first.** `$S status` shows both schedules and any foreign processes; `$S reserve <minutes> [node-ip]`
   takes the first free node (248 before 249) and prints `RUN=<run-id> NODE=<ip>`. Reading `schedule.txt` and
   the process list is the only thing done on a node without a reservation; `push`, `conf` and `exec` refuse
   unless this run's line is in `schedule.txt` and its end has not passed.
   - Minutes = the planned measurement time plus margin; the end is capped at 21:55 so servers stop cleanly
     before the 22:00 shutdown, and a run that would end after 21:50 is not started.
   - A node is free when no line of its `schedule.txt` overlaps [now, end] — a `송일한` line of another session counts as occupied — and no process outside root, dbus and ssh/bash runs in the container (P2).
   - Both busy: stop and tell the user, in Korean, the earliest free time from `status`; ask before waiting.
2. **Push each install to compare.** `$S push <run> <install>` sends it to `install-<sha12>/`, checks the
   libcubrid sha256 on the node and writes the standard conf; it prints `SHA=<sha12>`.
3. **Run.** `$S exec <run> <sha12> '<command>'` runs the command on the node with `CUBRID` = that install,
   `CUBRID_DATABASES` = the run's own `databases/` (which also lists the shared SF10 DB), `OUT` = the run's
   `out/` as cwd, and streams its output into the local `exec.log`.
   A file the run needs beside its installs (a dump, a query kit, a script) goes into the run dir by `tar -cf - <dir> | ssh cubrid@<node-ip> 'tar -C /home/cubrid/perf-runs/<run> -xf -'` or `ssh … 'cat > file' < file`, and its sha256 is compared on both sides: the nodes have no `rsync`, and `reserve` takes the node's IP, not its name (P14).
   Server start/stop go inside the command with their output redirected to a file — `cubrid server start` holding the ssh pipe hangs the call (P3).
   Detached work on a node is a simple command with its own redirection, never a backgrounded `&&` chain (P1).
4. **Release.** `$S release <run>` pulls `out/`, stops the watchdog, sets the line's end to now, stops every
   process of the run, deletes the run dir with a literal `rm -rf`, and prints `CLEANUP OK` only
   when `ls -1A ~` equals the listing taken before the reservation and no run process is left. A
   `CLEANUP DIFF` is reported and fixed before the task closes.
   The run's servers stop first, through `cubrid server stop` while their `cub_master` still runs, then the exec process groups, then every process whose exe lies under the run dir (P5).

Completion: `RELEASED` printed, `CLEANUP OK`, and the run's results in `/home/cubrid/perf-run-out/<run-id>/`.

## The end time is enforced on the node

`reserve` starts `watchdog.sh` on the node (it survives this session). Ten minutes before the end, while the
run is busy (a command group or a process of its installs alive), it extends the line by one hour, up to the
next foreign reservation's start and 21:55; otherwise the run ends at the end time: the watchdog runs the same
`cleanup.sh` (stops everything, deletes the run dir). Output already streamed into the local `exec.log` stays;
anything only in the remote `out/` is gone, so pull after each measurement.

## Standard conf

`push` writes it: QAHome values with `data_buffer_size=12G` instead of 15G, because the containers are capped at 16 GiB (P4).
An SA-mode utility (`loaddb -S`, `csql -S`) allocates `data_buffer_size` (12G) in its own process, so a container runs one at a time and never beside a running server (P9).
`$S conf <run> <sha12> dwb-on|dwb-off` rewrites it. A measurement that needs other values edits `$CUBRID/conf/cubrid.conf` inside its
`exec` command and says so in the report.

```
[service]  service=server
[common]   data_buffer_size=12G  log_buffer_size=256M  sort_buffer_size=8M  parallelism=32
           max_parallel_workers=100  error_log_size=2000000000  max_clients=100  cubrid_port_id=1523
           log_max_archives=0  stored_procedure=no   (double write buffer on)
```

A run DB uses the QAHome volume layout: data 10G ×4 (`createdb --db-volume-size=10G` + `addvoldb -S -p data`
×3), temp 5G ×1, page 16K, log 512M. The DWB is on for `createdb`/`addvoldb`, off for the load (schema, data,
index, statistics), and on again before any measurement.

## Shared SF10 DB

`/home/cubrid/databases/tpch_sf10` on both nodes (loaded by `scripts/load-sf10.sh`: SA mode, tables one after
another, logging index build; rows checked against TPC-H SF10; ~40 minutes per node) is the one thing a release
leaves behind; `$S status` prints the build that loaded it (`/home/cubrid/databases/tpch_sf10.loaded`). Measurements only
read it; a workload that writes copies it into the run first (`cubrid copydb` into the run's `databases/`).
The shared SF10 DB follows develop: when the develop build to measure cannot open it (a disk format change), it is replaced on both nodes in that reservation — `cubrid deletedb tpch_sf10` with `CUBRID_DATABASES=/home/cubrid/databases` and the build that loaded it, then `load-sf10.sh` with the new build into the shared path, not a run DB — and `load-sf10.sh` records the loading build in `tpch_sf10.loaded`, so the next run reuses it instead of loading again; only a build older than that one gets a run DB, deleted at release (P17).
Loading is `$S exec <run> <sha12> "$(cat scripts/load-sf10.sh)"` after the `deletedb` and the `rmdir` of the `lob/` and DB directories it leaves (`copydb -F` does not move a DB: the `_x00N` volumes stay in the source directory).
`deletedb` leaves the old archive logs (`tpch_sf10_lgar*`) in the DB directory, so they are removed by literal `rm` before the `rmdir` (P10). A build-specific
DB loaded in a run uses the same script's steps, so both sides of a comparison share one load method.

## Measuring

- Per-query timing (TPC-H and the like) restarts the server before each query, then times one cold and one warm run of it and reports both (P7).
- A and B run on the same node in the same reservation, interleaved (A B A B …), never A on one node and B on
  the other: the NUMA nodes differ and the disk is shared.
- A and B read the same DB files; a build that cannot open the shared SF10 DB is compared only against builds run on a DB loaded in the same run, never against the shared DB (P8).
- Two DBs that stand for one (a disk format change between A and B) take their heaps from a one-thread `loaddb -S` and are compared by `;info stats` of every table before anything is measured: a CS-mode load always has two or more workers (`loaddb_worker_count`) and its page counts differ from load to load (P11).
- A warm number is reported only when the query's trace shows `ioread: 0` on every node; data larger than the 12G buffer is measured with `data_buffer_size=13G`, which the 16 GiB container holds (P12).
- A and B are built by one compiler: a CI archive build (GCC 8.3.1) and a local `just build release` (GCC 8.5.0 until 2026-11-29, CI's GCC 8.3.1 on the host glibc on 2026-11-29, CI's toolchain on the image's el6 sysroot since 2026-11-30, cubrid-build P15) of the same source differ by up to 6% a query, so a build made on this host is compared only with builds made on this host by the same compiler, and the `GCC: ` lines of both libraries (`strings -a lib/libcubrid.so.11.5 | grep '^GCC: '`) go into the report (P13).
- Profiling: `perf_event_paranoid` is -1 in the containers and release installs carry debug_info, so `perf record -p <cub_server pid>` resolves engine symbols without sudo; `SET TRACE ON` + `SHOW TRACE` beside it separates a plan change (fetch counts differ) from buffer residency (same fetches, different ioread).
- Wall time is measured with no `perf` attached to `cub_server`: `perf stat -p` or `perf record -p` around a timed run reordered the builds of one source, so counters and profiles come from separate runs of the same query, and a per-thread view taken during a timed run reads `/proc/<pid>/task/*/stat` and `status` before and after it (P15).
- The nodes share one disk: a cold or I/O-bound measurement records the disk's bytes read and written (`/proc/diskstats`, device `sda`) before and after each timed run beside the server's own `read_bytes` (`/proc/<pid>/io`); a run during which the disk took 10 GB or more of writes that were not the run's is marked and left out of the median, and A and B stay interleaved so the remaining drift falls on both (P18).
- Data larger than memory is measured with the page cache held down by a touched anonymous-memory balloon started before the server (`mmap` with one write per 4K page, `oom_score_adj` 1000), because the container's cgroup memory files are read-only; with swappiness 1 it stays resident, and the report gives the balloon's `VmSwap` and the `cache` line of `/sys/fs/cgroup/memory/memory.stat`, and checks that the data a test must not cache is larger than that measured cache (P19).
- A feature turned off for the control run changes only that feature: before any timing, the control's trace is compared with the measured run's (result, fetch counts, SUBQUERY_CACHE and MEMOIZE lines, ioread) and its profile shows the feature's functions gone; when no parameter or hint turns it off, an environment switch in a scratch build of the same source is the control, never a query edit (P20).
- `perf record` on a node runs with `--no-buildid-cache`, and `perf report` reads the data inside the run dir before release (P6).
- The report names the node, run-id, both fingerprints, the conf if not standard, every repetition with
  median and spread, and whether the other node had a reservation during the run (shared-disk interference).
