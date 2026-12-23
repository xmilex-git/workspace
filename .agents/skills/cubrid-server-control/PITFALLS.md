# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

### P1 — claim the port first
- Case (reason): The broker blocks stay below the kernel's local port range 32768-60999. 1523 is the default master, 1568 the `~/CUBRID` install.
- Case (2026-09-20): `port-claim` handed out 1702 to an agent while another session's master on that port happened to be down; a stopped master frees the port but not the intent, and people running servers by hand write no claim lines — `reserved.txt` was added and 1700–1703 reserved.
- Source: CUBRID_SSOT.md §3.17, docs/agents/port-registry.md

### P2 — the conf before the start
- Case (reason): This is a 70 GiB host; two full gates at 16 × ~1 GB per lane ran it out. `just incr` reinstalls the template conf, which has port 1523.
- Case (2026-10-19, CBRD-27583): the host had 60.1 GiB of 70.4 GiB used by processes, mostly two lanes' full gate shards; the user set 512M for every server, no overlapping targeted and full CTP, and no smoke server during a gate.
- Case (2026-09-28, #348 triage): every campaign CTP server had run with the DWB off since 2026-09-16; the redo-assert observations came only from such servers.
- Case (2026-12-17, CBRD-29057): after a `just incr optdebug` the install conf was the template again (`cubrid_port_id=1523`); the session printed the port and started a server anyway, which registered with another session's master on 1523 (CUBRID-cf744-unit) until it was stopped two minutes later — the wrapper's port guard was added.
- Source: memory:data-buffer-512m-all-servers, memory:campaign-conf-disables-dwb

### P3 — the master respawns a killed server
- Case (2026-09-24, #350): after both kills the master relaunched `cub_server <db>` before the conf edit was applied, so the relaunched server ran the old parallelism. 2026-09-28 (#363): the `to_char` crash run twice within 2 minutes left the server down until a manual start (`SERVER_MONITOR_UNACCEPTABLE_REVIVE_TIMEDIFF_IN_SECS = 120`).
- Source: memory:cub-master-respawns-killed-server, CUBRID_SSOT.md §3.6

### P4 — `server stop` leaves the master; the wrapper's stop ends it
- Case (reason): `cubrid server stop` leaves the master holding the claimed port, and a rebuilt binary then fails to bind. The wrapper ends only a master of this user, in the caller's pid/net namespace, with the caller's `CUBRID_TMP`, never `~/CUBRID`. The stop comes first so that an in-flight stop is not lost.
- Case (SSOT §3.5, §3.14): stopping the master first lost a pending server stop and left `cub_server` orphaned; `cubrid master stop` does not exist in archive builds ("utility-name is invalid").
- Case (2026-08-28): CTP's host-side teardown ran `pkill cub` and killed every cub_* of the user on every port — the reason CTP runs only in containers and nothing on this host broadens a stop to a pattern.
- Case (2026-12-07, PR #8940 review): mixed.sh step 4 started the develop install on a log the PR head had written; the server refused to start (`log_rv_get_unzip_log_data` LOG FATAL ERROR -81), the wrapper's stop then failed with no server, and because the master cleanup ran only when the stop succeeded, that install's `cub_master` (pid 2885776) kept port 1709 until the next start on the port timed out and the master was ended by its pid; the cleanup now runs whatever the stop returned.
- Source: CUBRID_SSOT.md §3.5, §3.14, memory:host-repro-on-gha-archive-builds, docs/agents/port-registry.md

### P5 — `CUBRID_TMP` must match and be short
- Case (reason): The master puts its socket at a path derived from the environment that started it; a shared master here uses `$HOME/CUBRID/var/CUBRID_SOCK`. An 83-character path failed with `-359 Datagram bind error … Invalid argument`; 69 worked.
- Case (2026-08-14, SSOT): a stop issued from a shell with another `CUBRID_TMP` failed to connect; 2026-10-07 (#386): an extracted gha archive under a long scratch path would not start until `CUBRID_TMP` was shortened.
- Source: CUBRID_SSOT.md §3.14, memory:host-repro-on-gha-archive-builds, docs/agents/port-registry.md

### P6 — parameters are server-side
- Case (SSOT §3.7): a feature env exported in the csql shell was taken as "enabled" while the server ran without it.
- Source: CUBRID_SSOT.md §3.7

### P7 — no interactive utility without stdin
- Case (SSOT §3.10): a prompt re-asked on EOF filled the disk with repeated prompt lines.
- Source: CUBRID_SSOT.md §3.10

### P8 — leave the host as found
- Case (SSOT §3.9, §6): a tree left dirty and daemons left running were the first thing the next session tripped on; a leftover `xasl_debug_dump=yes` in an install conf pollutes the next CTP or smoke.
- Case (2026-11-08): six `cub_master` processes (ports 1708, 1711–1715; cbrd27819 smoke installs and `CUBRID-pr8398-trace`) had been listening for 2–5 days with no `cub_server` and no claim — the smoke scripts had stopped through the wrapper and released their claims, but the wrapper stopped only the server and `port-release` dropped claims on live ports; the wrapper's `stop` now ends the master and `port-release` refuses a live port.
- Source: CUBRID_SSOT.md §3.9, memory:server-stack-at-error-without-gdb

### P9 — a fixed port held by a process outside the registry
- Case (reason): A Claude Code or node process listens on a random port above 32768; the broker then fails to bind, or the probe talks to that process.
- Case (2026-12-08, workspace #693): the gate chain of the CAS fold map (`tools/fold-v2/harness/*/gate.sh`, broker block 36800) ended with `FINAL_GATE_FAIL=4` and a failure in six earlier gates that the same chain had passed on the commit before. `ss -ltnp` showed `127.0.0.1:36821 users:(("claude",pid=…))`: the work session's own Claude Code process, an ancestor of every shell it started. `smoke_b5.sh` and `smoke_b1a.sh` use broker port 36821 (`CASE 1 FAIL PROBE FAIL: broker ack expected 0, got 1213486160`, which is "HTTP" read as an int; `broker refused the connection`), and every gate's hygiene line counts listeners on `368[0-9][0-9]` (`LISTENER LEFT`). The chain was run again with `B5_BROKER_PORT=36822 B1A_BROKER_PORT=36822` (the second override added that day).
- Source: work session ws-693, 2026-12-08
