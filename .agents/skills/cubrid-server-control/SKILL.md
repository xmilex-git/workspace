---
name: cubrid-server-control
description: "Start, stop, or restart a local CUBRID database server safely via a bundled wrapper script. ALWAYS use this skill (never the raw `cubrid server ...` command) whenever you are about to start/stop/restart/bounce a CUBRID server or a specific database — because the raw command HANGS forever when its output is captured by a pipe (the agent Bash tool, CI, `$(...)`, `| tee`). Use when the user says 'start/stop/restart the server', 'bounce cubrid', 'cubrid server start|stop|restart <db>', '서버 켜/꺼/재시작', 'demodb 띄워/내려', or whenever a task requires the CUBRID server to be running or stopped."
argument-hint: "<start|stop|restart|status> [db_name]"
---

# CUBRID server control

**Start, stop and restart a server only through the wrapper.** Never run `cubrid server start|stop|restart` yourself, not even with `> log`, `2>&1`, `| tee` or `$(...)`. The daemons inherit a captured pipe and hold it open, so the call hangs for ever. `(P<n>)` points to the incident in `PITFALLS.md`.

```bash
CUBRID=<install> PATH=<install>/bin:$PATH CUBRID_DATABASES=<db dir> \
  .claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh <start|stop|restart|status> [db_name]
```

- Name the install of the checkout that you work on in every call: the wrapper drives what `$CUBRID` and `PATH` give, and the profile can point to another install. Check `command -v cubrid` one time.
- Without a name, it acts on all databases. `status` only reads.
- Read the `RESULT: OK | FAILED | TIMEOUT` line. On a failure, open the file of the `[log: ...]` header. The exit code is that of cubrid.
- The logs are in `.claude/scratch/cubrid-server-ctl/` (`CUBRID_SERVER_CTL_LOGDIR`). The limit is 120 seconds (`CUBRID_SERVER_CTL_TIMEOUT`).

## Before a start

1. **Claim a port** (P1): `just port-claim <db> <effort>`. It selects a `cubrid_port_id` in 1700–1799 and a broker block from 20000, records them, and writes `.git_ignored_dir/conf/<db>.conf`.
2. **Apply the conf**: `CONF=.git_ignored_dir/conf/<db>.conf CUBRID=<install> just conf`. Never edit the installed conf by hand.
3. **Read the conf of the install** (P2): `data_buffer_size=512M` on every server of this host, and the claimed port. The claimed conf has `double_write_buffer_size=0` and `parallelism=24`. When the run needs the engine defaults, use a conf with only `cubrid_port_id`. The wrapper refuses port 1523 and a conf without a port.

- `just ports` shows the claims and the listeners. Also read `ss -ltn`: a claim does not protect against the servers of people. Never claim 1523, 1568, or the broker ranges 30000 and 33000. Put a port that is used without a claim into `.git_ignored_dir/port-registry/reserved.txt`. (P1)
- **A harness with fixed ports**: look each one up in `ss -ltnp`, and give each an override (`PORT=${X_BROKER_PORT:-<default>}`). (P9)
- **A parameter set only for csql changes nothing in the server.** Give it to the start of the server (`CUBRID_*` or the conf). Read it back with `cubrid paramdump -C <db>`. (P6)
- **An interactive utility in automation** gets its answers by a flag or stdin; else its prompt fills the disk. Give logs a size limit. (P7)

## Stop and restart

- **The wrapper's `stop` also ends the `cub_master` of the install** and prints `MASTER: stopped|kept|none`. It does this also after a failed start. (P4)
- **To stop a master by hand** (P4): first `server stop`, and see that no `cub_server` is left. Then send SIGTERM to the exact pid whose `/proc/<pid>/exe`, or `CUBRID=` in `/proc/<pid>/environ`, is under the install. End an orphan with SIGTERM too, not `kill -9`. **Never use `pkill cub` or `cubrid service stop` on this shared host, and never touch the master of `~/CUBRID`.**
- **After `kill -9` of a `cub_server`**, its master starts it again within seconds. Before you change the conf, stop through the wrapper. A server that dies again within 120 seconds stays down: start it yourself. After the start, read the parameters with `cubrid paramdump -C <db>`; it does not show hidden ones (`test_mode`, `parallel_sort_page_threshold`). (P3)
- **"Could not connect to master server" with a live server** is a different `CUBRID_TMP`, not a hang. Read the value of the master with `tr '\0' '\n' < /proc/<pid>/environ | grep CUBRID_TMP` and export the same. Keep it short: `$CUBRID_TMP/cubrid_tcp_setup_server<pid>` must fit in 107 bytes. (P5)
- **At the end of the effort** (P8): stop its servers through the wrapper. `MASTER: kept` means that a server is still up. Run `just port-release <db|port>`, and restore each install conf that a smoke changed. Leave no server running.
