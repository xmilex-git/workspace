# fold-v2 — the smoke, gate and trace harness of the CAS fold re-port (CBRD-27430)

A tracked copy of the scripts the map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618)
runs at every stage gate. The scripts run from `.git_ignored_dir/scratch/fold-v2/` (their paths are written out);
this directory exists so a cleanup of the scratch disk cannot lose them again (2026-11-24 it did).

- `harness/` — the scratch tree's scripts as of `cas-fold-v2` `16916de659` (B4 gate, 2026-11-26): per-stage smokes
  (`smoke/`, `b1a/smoke/` … `b4/smoke/`), gate runners (`b*/gate-*.sh`, `b4/gate-all.sh`), TLA+ trace tooling per
  stage (`instrument.py`, `events*.py`, `trace/run.sh`, `trace/mk.py`, `trace/instrumented.diff`) and the commit
  attribution tables (`commit-stage.tsv`, `stage-range.tsv`, `overrides.tsv`).
- `recover/` — the tools that rebuilt the scratch tree from old session transcripts: `extract.py` (tool calls in
  time order), `replay.py` (each Bash call in a bwrap sandbox: read-only /, no network, own pid namespace, runtime
  binaries stubbed), `diverge.py` and `audit.py` (replay failures against the original runs' output).
- `stdio-census.sh <build tree> [<path regex>]` — every write of the server library to its own stdout or stderr
  (relocations to stdout, stderr, printf, vprintf, puts, putchar, perror) with file:line and function, to read
  against the code a thin tool's request runs on a server thread (#714 for the utilities, #715 for the client half
  under the thin csql); `unit_tests/fold/test_fold_statics.cpp` `FoldToolConsole` keeps the utilities' files at zero.

## Restore

```bash
rsync -a tools/fold-v2/harness/ .git_ignored_dir/scratch/fold-v2/
```

Not in the copy, made again after a restore:

- installs `~/optdebug/CUBRID-cas-fold-v2`, `~/release/CUBRID-cas-fold-v2` (`cubrid-build`, `INSTALL_PREFIX`);
- the port claim and session conf: `just port-claim foldv2s0 <effort>`, then append `session_state_timeout=60`,
  `update_use_attribute_references=yes`, `test_mode=yes` to `.git_ignored_dir/conf/foldv2s0.conf`; the memory-check
  confs are that file plus `use_system_malloc=yes` (`b2/foldv2s0-mc.conf`, `b4/foldv2s0-mc.conf`,
  `.git_ignored_dir/conf/foldv2s0-mc.conf`); the broker ports in the smokes (36701–36704, shm 3679x) are the
  claimed block's;
- install conf backups `b1a|b1b|b2/confbak/<mode>/{cubrid.conf,cubrid_broker.conf}`, copied from the fresh installs;
- the smoke databases: `bash b4/mkdb.sh` (`smoke/db`: foldv2s0; `b4/db`: foldv2s0 + foldv2b).

## Gate of the current head

```bash
bash .git_ignored_dir/scratch/fold-v2/b4/gate-all.sh <tag>
```

Both builds: wire 51, B1a 5, B1b 5, B2 13, login 4, B3 5, B4 11, thread-entry repro 3; then the memory check on
optdebug (B4, login, repro). A script changed in scratch is copied back here in the same commit as its stage's
MAP.md.

Since the develop merge of map ticket #653 (`cas-fold-v2` `97c924ad3d`) the gate also runs
`m653/final.sh`'s last part: `m653/smoke/smoke_m653.sh <install> <dbdir> foldv2s0` with `EXPECT=1` on both builds
and under the memory check (a kept session's transaction settings, client parameters and `login ()` user after a
resume; a routine inside a statement; a routine's SQL as a deadlock victim). `FOLD=0` runs the same scenarios on
a develop install through a CAS broker, the baseline its output is compared with (0 lines differ).
`m653/ports.sh <from port> <from prefix> <to port> <to prefix> --write` moves every script to another claimed
port block (the copies here carry 1708 / 368xx); `m653/census-all.sh <build dir>` lists the writable non-TLS
objects of the server library, to diff before and after a merge; `m653/syntax.py` syntax-checks the changed TUs
of one target.
The smoke databases are recreated (`b4/mkdb.sh`) after a merge that changes the disk format.

Map ticket #648 (`cas-fold-v2` `f0c1b7fd49`) adds `m648/gate.sh`: `m648/smoke/smoke_m648.sh <install> <dbdir> foldv2s0`
with `EXPECT=1` on both builds and under the memory check (a driver's LOB create, write and read and LOB statements
through an RW and an RO broker, on a normal and on a `read_only=yes` server), its OBS lines against
`m648/smoke-develop.log` (the same script with `FOLD=0` on a develop install and a database that install created:
0 lines differ), then `b5/run-gate.sh` and `b5/verify-final-gate.sh`. B1a case 1 fails in that run by design since
B5 (an idle session's cancel answers -1019).

Map ticket #650 (`cas-fold-v2` `9121c6c3d0`) adds `m650/gate.sh`: `m650/smoke/smoke_m650.sh <install> <dbdir> foldv2s0`
with `EXPECT=1` on both builds and under the memory check (a JDBC and a CCI client with altHosts: a slave-only
broker first and a read-write broker behind it, a host whose server is stopped, the server started again; the
`m650cci.c` client is compiled against the install's `libcascci`), then `m648/gate.sh`. `FOLD=0` on a develop
install is the baseline (`m650/smoke-develop.log`): there neither driver goes to its altHosts after a failed connect,
the CAS went through the hosts of `databases.txt` itself. `m650/forms.sh` needs no server: `smoke/fake.py` answers a
connect in each refusal shape and the line says whether each driver dialed its altHost. Trace tooling of
`docs/tla/CBRD-27430-admission`: `m650/instrument.py <worktree>`, `m650/trace/run.sh <name> <rw|race|so>` (install
`~/optdebug/CUBRID-cas-fold-v2-tla650`), `m650/trace/mk.py rw race so`.

Map ticket #659 (develop merge `81da1ce21e`, `cas-fold-v2` `4df8dc8a64`) adds `m659/gate.sh`:
`m659/smoke/smoke_m659.sh <install> <dbdir> foldv2s0` on both builds and under the memory check (a local
`csql --sysadm --write-on-standby` registers; a sensitivity label grade is created and dropped; a prepared statement
across a rolled-back and a committed ALTER), the stream smoke on the same three with `SKIP_CASE5=1`, then
`m650/gate.sh`. `stream/probe_stream_full.py` case 5 (a cancel between the requests of an open upload) fails without
the knob since B5: a session takes a cancel only while a request executes (workspace #661 decides which side moves).
The MAPs were re-grounded with `m645/reground.py <worktree> 4df8dc8a64 <MAP.md> <old rev> --write` (old rev
`97c924ad3d` for A3-B4 and stream, `6a06b1e675` for B5); the tool also moves a coordinate that carries its own
revision (`cdb9da11e:file:N`), so restore those from the diff, and a line written at another revision (B3's LOB
row, `f0c1b7fd49`) is re-grounded on its own. Each MAP now names the revision of its coordinates in its second
paragraph: the next reground uses `4df8dc8a64` for all.

Map ticket #664 (develop merge `7ccb5bc867`, `cas-fold-v2` `7d3b5d5b5a`) adds `m664/gate.sh`:
`m664/smoke/smoke_m664.sh <install> <dbdir> foldv2s0` on both builds and under the memory check (the statement cache
of CBRD-28482 in a session: the server's plan cache lookups of 600 prepares of one text with the broker's
`MAX_CACHED_STMT_COUNT` at its default and at 0, counted by a `cubrid statdump -i 1 -c` running beside the loop —
the server counts only while one watches; another session's ALTER between the prepares; two sessions preparing at
once; a session with kept compilations that yields its slot and resumes on another thread), its OBS lines of cases
1-3 against `m664/smoke-develop.log`, then `m661/gate.sh`. The baseline is `m664/develop-baseline.sh`: the same
script with `FOLD=0` on a copy of the develop `7ccb5bc867` optdebug install (`m664/inst-dev`, made with `cp -a`
from `~/optdebug/CUBRID-develop-7ccb5bc867-gha`; it needs `LD_LIBRARY_PATH`) and a database that install created.
`m664/resolve.py <worktree>` and `m664/port.py <worktree>` are the merge's conflict resolution and the fold's
additions as scripts (a record, not to be rerun on the merged tree). `m662/` holds the final gate's helpers:
`memhdr.sh <worktree>` (the memory-monitor header check of CI), `build.sh` (both builds with the CI toolchain).
The MAPs are re-grounded on `7d3b5d5b5a` (old rev `fce42c80e7`): the next reground uses `7d3b5d5b5a` for all.

Map ticket #666 (U0, thin command tools for lockdb, tranlist, killtran, plandump, paramdump, statdump, acldb,
spacedb, memmon, changemode, rkcheck) adds `u0/gate.sh`: `u0/smoke/smoke_u0.sh <install> <dbdir> u0666` on both
builds and under the memory check (every moved utility with its options, a DBA password, a full `max_clients`, a
killed tool, a stopped server, a remote host, `/proc/<pid>/maps` of a running tool), its OBS lines through
`u0/obs.py` against `u0/smoke/base-<mode>.log` (the same script on the build before the move, `8450e07685`; those
installs were overwritten, so the logs are the baseline), the diff required to equal `u0/smoke/expected-diff.txt`
(38 lines: paramdump's client section, 6 parameters in 3 cases, and the remote host's error), then
`u0/smoke/other_user.sh` (a `DIRECT_CONNECT` as this user, as `nobody` and as root; the server runs with
`CUBRID_TMP=/data/ws666sock` because the home directory is 0700) and `m664/gate.sh` (`SKIP_CHAIN=1` leaves it out).
`u0/syntax.py <worktree> <optdebug|release>` compiles the changed translation units with each build's flags.

Map ticket #667 (U1, thin command tools for backupdb, addvoldb, checkdb, vacuumdb, cleanfiledb, tde, flashback,
checksumdb) adds `u1/gate.sh`: `u1/smoke/smoke_u1.sh <install>` on both builds and under the memory check (it
creates its own database `u1667` per run with `supplemental_log=1`; every moved utility with its options, the
backup's overwrite question, SIGINT and `kill -9` of a running backup, six `tde -n` at once, flashback's prompt and
pager on a pty, a second flashback while one holds the session, `/proc/<pid>/maps` of a running tool), its OBS
lines through `u1/obs.py` against `u1/smoke/base-<mode>.log`, the diff required to equal
`u1/smoke/expected-diff.txt` (2 lines: the remote host's error), then `u0/gate.sh`. The baselines are remade by
`u1/base.sh` from the installs before the move, `~/<mode>/CUBRID-cas-fold-v2-u1base` (`a8d042d57f`; `u1/mkbase.sh`
makes them real installs with patchelf); when those installs are gone, the logs are the baseline.
`u0/smoke/other_user.sh` creates `/data/ws666sock` itself.

Map ticket #668 (U2, thin command tools for compactdb, loaddb, unloaddb) adds `u2/gate.sh`, **paused 2026-12-07 before
its first whole-chain run** (the ticket has the state): `u2/smoke/smoke_u2.sh <install>` (`ONLY="cmp ld ul"`; its own
database `u2668` per run; every option of the three utilities, relative paths and the tool's umask, SIGINT and
`kill -9` of a running tool, two `--process` unloads at once, `--thread-count` with the server's `unload_*` threads
counted afterwards) on both builds and under the memory check, its OBS lines through `u2/obs.py` against
`u2/smoke/base-<mode>.log`, the diff required to equal `u2/smoke/expected-diff-<mode>.txt`, then `u1/gate.sh`. The
gate runs from a copy in `.git_ignored_dir/scratch/fold-v2/u2/`. `u2/tla/` holds the TLATRACE instrumentation
(`instrument.py`, add-only) and the recording script of `docs/tla/CBRD-27430-U2`; `u2/perf_*.sh` are the perf-server
rounds.

Map ticket #669 (U3, the log receiver and the log applier as HA thread groups of the server, applyinfo a thin command
tool) adds `u3/gate.sh`: `u3/smoke/smoke_u3.sh <install>` on both builds and under the memory check, on a two-node
HA pair of podman containers (`u3/ha/up.sh`, `start.sh`, `node.sh`, `down.sh`; each run has its own run directory
under `.git_ignored_dir/scratch/fold-v2/u3/runs/`, about 3 GB, deleted by hand with literal paths): replication,
applyinfo (local and `-r`), the error log files, hand stop and start of each group through `cubrid heartbeat`, the
hand-run `cub_admin copylogdb|applylogdb`, a failover, and after it no process mapping `libcubridcs` and no daemon
process. Its OBS lines against `u3/smoke/base-<mode>.log` (the installs before the move,
`~/<mode>/CUBRID-cas-fold-v2-u3base` of `8fe013239b`, kept by `u3/mkbase.sh`, remade by `u3/base.sh` whenever the
smoke changes), the diff required to equal `u3/smoke/expected-diff-<mode>.txt` (optdebug: the two "shut itself down by
signal" lines a hand-run process printed), then `u2/gate.sh` (`SKIP_CHAIN=1` leaves it out, `LANES=` picks lanes).
Until the unreachable-host ticket (#694) is closed the chain's U0, U1 and U2 gates each report 3 lines per lane
outside their expected diff. The gate runs from a copy in `.git_ignored_dir/scratch/fold-v2/u3/`. `u3/tla/instrument.py`
(add-only TLATRACE instrumentation of a scratch worktree) and `u3/trace/` (`record_all.sh <instrumented install>`
records the six runs, `build_traces.sh <Name>=<run dir>...` makes the data modules and cfgs) are the trace validation
of `docs/tla/CBRD-27430-U3`.
