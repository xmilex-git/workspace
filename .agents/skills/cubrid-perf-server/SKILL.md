---
name: cubrid-perf-server
description: "Measure CUBRID performance on the team's two dedicated perf servers (perf-node0/1, 8 cores and 16 GiB each, 10:00-22:00 KST) through one script: reserve a free node in its schedule.txt, push a local install, run the benchmark, pull the results, and leave the node as it was. Use whenever a performance number decides something (A/B of a fix, a regression check, TPC-H timing), when the user says '성능 테스트', '성능 서버', '벤치 돌려', 'wall time 재', 'TPC-H 시간 재', or when this host is too loaded to time anything."
argument-hint: "<status|reserve|push|conf|exec|pull|release> ..."
---

# CUBRID perf servers

Two dedicated nodes measure wall time, TPC-H SF10 included. Cut the buffer and the parallelism to fit a node; do not move the run to the development host because of its size. `(P<n>)` points to the incident in `PITFALLS.md`.

**The development host** takes only what cannot run here. Measure wall time there two times, with the load beside each run (`uptime`, `vmstat 1 5`). Its `perf stat -e instructions:u` is valid only for serial execution. (P16)

Terms are in `GLOSSARY.md` "성능 서버": **성능 서버**, **예약**, **빈 성능 서버**, **예약 연장**, **공용 SF10 DB**. A **run** is one reservation with all that it put on the node (`/home/cubrid/perf-runs/<run-id>/`). Its local evidence is in `/home/cubrid/perf-run-out/<run-id>/`.

| Node | Address | cpuset | Memory |
|---|---|---|---|
| `perf-node0` | `cubrid@192.168.1.248` | 0-7 (NUMA 0) | 16 GiB cgroup |
| `perf-node1` | `cubrid@192.168.1.249` | 8-15 (NUMA 1) | 16 GiB cgroup |

Both are podman containers on one Xeon Silver 4110 host and share one disk. They run 10:00-22:00 KST; `/home` survives the restart. The login is the SSH key of this host. Never write the password down.

## Steps

`S=.agents/skills/cubrid-perf-server/scripts/perfsrv.sh`, from the root of this repository.

1. **Reserve.** `$S status` shows both schedules and foreign processes. `$S reserve <minutes> [node-ip]` takes the first free node and prints `RUN=<run-id> NODE=<ip>`. Give the IP, not the name.
   - Without a reservation, only read `schedule.txt` and the process list.
   - Minutes = the planned time and a margin. The end is 21:55 at the latest. Do not start a run that would end after 21:50.
   - A node is free when no line of its schedule overlaps, also no `송일한` line of another session, and no process runs except root, dbus and ssh/bash. Its load average is that of the host. (P2)
   - **Both are busy**: tell the user in Korean the earliest free time, and ask before you wait.
2. **Push** each install: `$S push <run> <install>`. It checks the sha256, writes the standard conf and prints `SHA=<sha12>`.
3. **Run**: `$S exec <run> <sha12> '<command>'`. `CUBRID` is that install, `CUBRID_DATABASES` the directory of the run, and the working directory `$OUT` is the `out/` of the run. The output goes into the local `exec.log`.
   - Start and stop the server inside the command, with the output in a file: `cubrid server start` on the ssh pipe hangs. (P3)
   - Detached work is one simple command with its own redirection, never a backgrounded `&&` chain. (P1)
   - Send another file with `tar -cf - <dir> | ssh cubrid@<node-ip> 'tar -C /home/cubrid/perf-runs/<run> -xf -'`, and compare its sha256 on both sides. The nodes have no `rsync`. (P14)
   - Pull after each measurement: `$S pull <run>`.
4. **Release**: `$S release <run>` pulls `out/`, stops all processes and deletes the run directory.
   - It stops the servers first, while their `cub_master` runs. (P5)
   - The work is complete when it printed `RELEASED` and `CLEANUP OK` and the results are in the local directory. Correct a `CLEANUP DIFF` before you close the task.

**A watchdog on the node enforces the end.** Ten minutes before it, a busy run gets one more hour, up to the next reservation or 21:55. Else the run ends and its directory is deleted, with all of `out/` that you did not pull.

## Conf

`push` writes the values of QAHome, with 12G of buffer in place of 15G (P4):

```
[service]  service=server
[common]   data_buffer_size=12G  log_buffer_size=256M  sort_buffer_size=8M  parallelism=32
           max_parallel_workers=100  error_log_size=2000000000  max_clients=100  cubrid_port_id=1523
           log_max_archives=0  stored_procedure=no   (double write buffer on)
```

- `$S conf <run> <sha12> dwb-on|dwb-off` writes it again. For other values, edit `$CUBRID/conf/cubrid.conf` inside the `exec` command and say so in the report.
- An SA-mode utility (`loaddb -S`, `csql -S`) takes the full 12G. Run one at a time, never beside a server. (P9)
- A run DB has the QAHome volumes: data 10G ×4 (`createdb --db-volume-size=10G` and `addvoldb -S -p data` ×3), temp 5G ×1, page 16K, log 512M. The DWB is on for `createdb`/`addvoldb`, off for the load, on again before a measurement.

## Shared SF10 DB

`/home/cubrid/databases/tpch_sf10` is on both nodes and stays after a release. `$S status` prints the build that loaded it.

- Only read it. A workload that writes first makes a copy in the run (`cubrid copydb`).
- **It follows develop.** When the develop build to measure cannot open it, replace it on both nodes in that reservation (P17):
  1. `cubrid deletedb tpch_sf10` with `CUBRID_DATABASES=/home/cubrid/databases` and the build that loaded it.
  2. Remove the old archive logs (`tpch_sf10_lgar*`) with literal `rm`, then `rmdir` the `lob/` and DB directories. (P10)
  3. `$S exec <run> <sha12> "$(cat scripts/load-sf10.sh)"` with the new build, into the shared path. It records the build in `tpch_sf10.loaded`.
- Only a build older than that one gets a run DB, by the same steps of the script, deleted at release.
- `copydb -F` does not move a DB: the `_x00N` volumes stay in the source directory.

## Measure

**Compare the same thing**

- Run A and B on one node, in one reservation, interleaved (A B A B …).
- A and B read the same DB files. When a build cannot open the shared DB, load a DB in the run and compare only builds on that one. (P8)
- When two DBs must stand for one (a disk format change), load both with a one-thread `loaddb -S`. Compare `;info stats` of every table before you measure. (P11)
- Build A and B with one compiler. Compare a local build only with local builds, not with a CI archive. Put the `GCC: ` lines of both into the report (`strings -a lib/libcubrid.so.11.5 | grep '^GCC: '`). (P13, `cubrid-build` P15)
- **Before you call a difference below 5 % real, measure a second copy of each install** (`cp -a` to a new path, the same bytes). The page cache places the code of each copy in other physical pages, and one bad place costs 2 to 4 % at one session. Compare the copies of one build first: a difference inside their range is no result. Do not change code for it. (P21)
- **A control run turns off only the feature.** Before you time, compare its trace with the measured run (result, fetches, SUBQUERY_CACHE and MEMOIZE lines, ioread), and see in its profile that the functions are gone. Without a parameter or hint, use an environment switch in a scratch build, never an edit of the query. (P20)

**Time**

- Restart the server before each query. Then time one cold and one warm run, and report both. (P7)
- A number is warm only when the trace shows `ioread: 0` on every node. For data larger than 12G, use `data_buffer_size=13G`. (P12)
- Time with no `perf` on `cub_server`. Take counters and profiles in separate runs. For a view by thread, read `/proc/<pid>/task/*/stat` and `status` before and after the run. (P15)
- **Cold or I/O-bound runs**: record the bytes of `sda` in `/proc/diskstats` and `read_bytes` in `/proc/<pid>/io` before and after each. Leave a run out of the median when others wrote 10 GB or more during it. (P18)
- **Data larger than memory**: hold the page cache down with an anonymous-memory balloon started before the server (`mmap`, one write for each 4K page, `oom_score_adj` 1000). Report its `VmSwap` and the `cache` line of `/sys/fs/cgroup/memory/memory.stat`. The data must be larger than that cache. (P19)

**Profile**: `perf record --no-buildid-cache -p <cub_server pid>` finds the symbols without sudo. Read the data inside the run directory before the release. (P6) `SET TRACE ON` and `SHOW TRACE` separate a plan change (other fetch counts) from the buffer (same fetches, other ioread).

**Report**: the node, the run-id, both fingerprints, a conf that is not standard, every repetition with median and spread, and whether the other node was reserved during the run.
