# The development host

Facts about the container this repository is worked in. Everything that changes with time is given as the command that
reads it: read it when it matters, and never write a measured limit down as a fixed one. Addresses of other machines,
accounts and private data are not here (this repository is public); they are in the auto-memory file `private-references.md`.

## CPU and memory change with the time of day

- From 07:00 to 18:00 KST the container is held to a few CPUs and one memory node; outside those hours it may use more, by
  what is free. At weekends the whole host is ours: use all of its CPUs and memory. Read the state now: `nproc`, `/sys/fs/cgroup/cpuset/cpuset.{cpus,mems}`,
  `/sys/fs/cgroup/memory/memory.{limit,usage}_in_bytes`.
- `tools/heavy/heavy` sizes its lanes by that state at each start (`heavy status`): up to 4 on a weekday, up to 8 at a weekend. Numbers taken by day and by night are not
  compared with each other: both arms of a comparison run in one turn.
- `/proc/loadavg`, `/proc/stat`, `top` and `free` show the whole physical host, on which about 20 other containers run. Our
  own CPU use is the growth of `/sys/fs/cgroup/cpu,cpuacct/cpuacct.usage`.
- A cpuset below ours that is still open (a bench-env, a running container) on the extra CPUs makes the host's shrink at
  07:00 fail with EBUSY.
- When a run is unusually slow, read `nproc` first. Turning SMT off and on again leaves every cgroup v1 cpuset of the host at
  the smaller range: a benchmark with SMT off ends with SMT on and each cpuset written back, and its report says both.

## Limits for an experiment

- Rootless podman on cgroup v1 ignores `--cpus`, `--cpuset-cpus` and `--memory`. A real limit is a child cgroup made with
  `sudo -n mkdir` under `/sys/fs/cgroup/{cpu,cpuacct,memory}/`, given to this user with `chown`, whose `cgroup.procs` the
  starting shell enters. podman puts each container into a child of its own, so the limit the engine reads is written into
  that child before `cub_server` starts. Check that it holds (`nr_throttled` in `cpu.stat`; an OOM probe). `rmdir` it after.
- `taskset` in front of `podman run` does not reach the container, and one set after the server's boot does not hold (worker
  pools go back to the mask of the boot). CPUs are held with `tools/bench-env/bench-env`.
- Root podman inside this container needs a `--cgroup-parent` of its own with few CPUs, else `bench-env rest` goes empty.

## Disks, cores, network

- `/home` and `/data` are on the NVMe of the host, `/bench/ssd` on a SATA SSD, `/bench/hdd` on a disk. All are shared with
  the other containers.
- `core_pattern` is one value for the host and every container: `/data/core/core.%e.%p.%h.%t`; here `/data/core` is a link to
  `/bench/ssd/core` (`find /data/core/` needs the last slash). A reboot of the host can reset it.
- `/data/core` is no place to keep a core: every container uses it, and all files in it were deleted from outside on 2026-12-24 14:27.
  Keep a core with `mkdir -p /bench/ssd/core-keep/<task>` and `ln <core> <that directory>/` (same disk, no copy). Delete it with the task.
- ccache shares objects between all worktrees below `~/dev`: `~/.ccache/ccache.conf` has `base_dir = /home/cubrid/dev`, `hash_dir = false` and
  150G (since 2026-12-30; before, the absolute paths made each new worktree compile everything, 28 % hits). The price: the
  compile directory in the debug information can name another worktree with the same source. In gdb use `set substitute-path`.
- The container cannot reach the address of its own host (ipvlan), only its neighbours. A service that the others must reach
  gets an address of its own.
- The shell carries an `http_proxy`; local addresses take `curl --noproxy '*'`.

## Timers (systemd user units; there is no crond)

- 04:00 `cubrid-repos-pull`: fast-forwards develop in the three main checkouts (`~/dev/{cubrid-worktree,cubrid-tc-worktree,cubrid-tc-ex-worktree}/develop`),
  no submodules. Never take one of them for a fixed baseline: pin a worktree. `cubrid-repos-pull --dry-run` shows what would
  move; its log is `sudo -n journalctl _SYSTEMD_USER_UNIT=cubrid-repos-pull.service`.
- 05:00 `home-disk-prune`: deletes CTP runs over 7 days (their working copies over 2), CTP cores over 14, crash cores of this
  container in `/data/core` over 3, and scratch
  entries, TLA+ runs, `build_preset_*` directories and linked worktrees idle for 7 days (idle = no newer file in the tree). A
  dirty worktree is saved under `.git_ignored_dir/patches/` first. What must stay longer gets a line in
  `~/.config/home-disk-prune/keep`, with its reason and with what ends it. `DRY_RUN=1` lists only.
- `timeout` goes in front of `systemctl --user`.

## Cleaning the disk by hand

- Target: `/home/cubrid` under about 300 GB. Installs, databases and directories of merged PRs are cleaned by hand with the
  user's yes; age is the newest file of the tree, never its creation.
- Never deleted: `~/dev/TPC-H/scale10`, the data and the Ghidra project of the private comparison program, `.ccache`,
  `cubrid-nix/.scratch`, the stopped container `cbrd27819-oracle`, and a scratch directory an open map names.
- A directory plain `rm` cannot remove takes `podman unshare rm -rf <literal path>`.

## Shell and tools

- `/usr/bin/zsh` is a link into the nix profile `system-zsh` (upgrade: `nix-env -p /nix/var/nix/profiles/system-zsh -iA nixpkgs.zsh`).
- A script started without a login shell gets no `.venv`: `/usr/bin/python3` there is 3.6, so it calls `.venv/bin/python3`.
- A script that is running is replaced with `mv` of a new file, never edited in place: bash reads it as it goes.
- An unattended decompile of a very large binary runs in a memory cgroup of its own; the notes are private.

## Data for benchmarks

- TPC-H SF10: the unloaded files are in `~/databases/tpch-sf10/unload`, the generator's output in `~/dev/TPC-H/scale10`; no
  loaded database is kept here. JOB: `~/databases/job/{unloaddb,remote}`, queries and readme included; the public IMDB archive is not
  downloaded. A database loaded by an older build is refused by develop after a format change: reload it.
- Existing results are cited before anything is measured again: CUBRID against PostgreSQL 19 on SF10 (2026-11-27) is in
  `/home/cubrid/perf-run-out/20261127-134907-248/`, its harness in `.git_ignored_dir/scratch/tpch-pg19/`.
