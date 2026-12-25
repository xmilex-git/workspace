# Recipes for special probes

`SKILL.md` names the situation for each section. `(P<n>)` points to the incident in `PITFALLS.md`.

## 1. HA

**One node** is sufficient for a branch on `HA_DISABLED ()`, such as the multi-row UNIQUE check that raises -975. `csql -S` reads `ha_mode` as off, so use a heartbeat server (P25):

1. `cubrid.conf`: `ha_mode=on`. `cubrid_ha.conf`: `ha_port_id=<free port>`, `ha_node_list=<group>@<hostname>`, `ha_db_list=<db>`.
2. `setsid cubrid heartbeat start > <file> 2>&1 < /dev/null`, then `cubrid changemode <db>@localhost` until it says active.
3. After `cubrid heartbeat stop`, the `cub_master` still has its port. Stop it by its pid with SIGTERM. Restore both confs.

**Several nodes** (a standby with two peers, a failover): run each node as a rootless podman container (P30).

- Network: `podman network create --subnet <free /24>`, then `--ip` and one `--add-host` line for each node. This CNI network does not resolve `--hostname`.
- Container: `--init --entrypoint /bin/sleep <cubridci image> infinity`, `--ipc=private --cgroupns=private --ulimit core=-1`. Mount the node's own install copy at `/home/CUBRID` and a host directory at `/data/core`.
- Drive it with `podman exec`. Send the output of `cubrid heartbeat` to a file.
- Build the state of the server from `er_log_debug=yes` lines (optdebug only), separately for each server start. A server that restarts in the same minute appends to the same log file.
- A release build can finish the work before the effect shows. Then make the lag yourself (SIGSTOP of the process under test) and name it in the report.

## 2. Vacuum

- **Vacuum must remove deleted keys while a long query runs.** Vacuum cleans a log block only when each transaction in it is older than each snapshot. (P20)
  - Fill the log block of the deletes before the query takes its snapshot: a bulk statement directly after the deletes, while a held snapshot still blocks vacuum.
  - Log the lag during the window: the Current_append page of `show log header` minus "First log page ID referenced" of `cubrid vacuumdb -C --dump`.
- **Vacuum must deallocate heap pages.** `vacuum_heap_page` removes a page only when its status is `HEAP_PAGE_VACUUM_ONCE`: one MVCC operation since its last vacuum. (P22)
  - Put one row on each page: records over half a page, with `enable_string_compression=no` in the server conf.
  - Hold the parallel scan workers before their first page fix, not after `scan_open_parallel_heap_scan`.

## 3. Crash and recovery

- `auto_restart_server` (default yes) starts a crashed server again with the same environment, and it crashes again. Count one core for each start and read the first core by its pid. When no `cub_server` of the install is left, stop its master by pid (`cubrid-server-control` P4). (P21)
- **Recovery of a path that runs only in CS** (a commit postpone, a SERVER_MODE branch): use an instrumented build of the same sha. (P28)
  1. A hook behind an environment variable counts the hits of a named point, forces the log to disk (`logpb_force_flush_pages`), and calls `_exit`.
  2. Start the server with the variable, with `auto_restart_server=no`, and with its database outside each volatile overlay.
  3. Start it again without the variable. That recovery is the test: read the log between "Log recovery is started" and "Log recovery is finished".
  - `log_btree_operations` and `er_log_debug` exist only in non-release builds. Judge a release run by query results and `checkdb`.

## 4. Inject a failure

- **An allocation failure: use a preload, not gdb.** (P47)
  - The `LD_PRELOAD` shim defines the allocation function under its mangled name.
  - It counts the calls whose `backtrace ()` holds the caller that you want.
  - It sets the error of the real function (`er_set`; `ER_OUT_OF_VIRTUAL_MEMORY` is -3) and returns NULL one time. The same `csql -S` then runs the statement again.
- **A refusal that the engine gives on purpose** (memory limit, quota, interrupt): inject everything that the real one does. (P48)
  - A breakpoint shim on the function that decides sets the state that makes it refuse. The engine's own code continues, so the undo of the refusal also runs. Example: scratch `rtmem-gate/src/trapabort.cpp`.
  - Use values above the size from which the engine refuses.
  - Count the places that each statement reached. Report a statement with 0 places as not tested.
  - Judge the result, the tables and the next statement: a value that could not be copied is a NULL without an error.
- **Every allocation of a standalone utility** (`loaddb -S`, thousands of runs): compare exit code and data with a run without a refusal. (P49)
  - Stop when that reference run does not end with 0 and the expected number of rows. Else each refused run "equals" a broken reference.
  - Mount the database in `unshare -Urm` as an overlay: lower layer = the snapshot, upper layer = a tmpfs of its own, option `volatile`.
  - Copy a volume with `rsync --checksum`. The default skips a file with the same size and second.
- **An error return on a release build with gdb**: `return` does not work in an inlined function, and `commands` ignores everything after `finish`. (P24)
  - Set a flag at the breakpoint of the inlined function. Then make its first out-of-line callee fail: `break pgbuf_fix_release if $flag == 1` with `return (PAGE_PTR) 0`.
  - Trace the frees after it with a conditional breakpoint on `db_private_free_release`.

## 5. A core of a container or of gha-ci (P13)

1. Without the glibc of the image, the stack is `?? ()`. Extract the image rootfs one time: `podman create --name x docker.io/cubridci/cubridci@sha256:<digest>`, `podman export x -o rootfs.tar`, `tar -xf … -C <scratch>/rootfs`, `podman rm x`. The digest is in `provenance.txt`.
2. Read the core:
   ```bash
   gdb -batch -ex "set sysroot <rootfs>" -ex "set solib-search-path <run>/shard_0/CUBRID/lib" -ex "file <run>/shard_0/CUBRID/bin/cub_server" -ex "core-file <core>" -ex "bt 40"
   ```
   The crashing thread is current. An assert shows as `abort_handler → __assert_fail → <CUBRID frame>`; its text is not in the core.
3. gdb 8.2 can print another line of that function. Take the line from `addr2line -i -e <lib> <offset>`, or from the `(discriminator N)` frame in the server's `log/coredump/*.coredump`.

- **The binary of a pruned CTP run** is the install of the run (`install=` in `provenance.txt`). Use it only if the sha256 of `lib/libcubrid.so.11.5` is still the recorded one. If not, run the case again with `CTP_KEEP_COPIES=1`.
- **gha-ci shell**: the core, the install, the case directory and `CUBRID/log/server/*.err` are in `http://192.168.1.48:30080/runs/<id>/shell/shard/<nn>/artifacts/ERROR_BACKUP/AUTO_<build>_<time>.tar.gz` (about 1 GB). List it as a stream (`curl -sf <url> | tar -tzvf -`). Extract only `CUBRID/bin/<process>`, `CUBRID/lib/*`, `CUBRID/log/*` and the core.

## 6. A probe server that does not answer (P44)

The signs are a client that timed out, a `stop` that ends in TIMEOUT with `MASTER: kept`, or one thread near 100% CPU in `ps -L -o tid,stat,pcpu -p <pid>`.

1. Take `perf record -g -t <tid>` first. It names the function that spins.
2. Start the server from a shell with `ulimit -c unlimited`. Then `kill -QUIT <cub_server pid>` makes the kernel dump every thread, without `crash_handler`. Never use `gcore` or an attach.
3. Read the core offline with gdb.

Stop a batch of runs at the first stop that keeps the master: the master holds the claimed port, so the next start fails.

## 7. Defects between threads and sessions

- **One thread destroys the list, page or value that another thread uses**: use an instrumented build of the same sha. (P23)
  - Add a debug field with the thread that uses the structure; set it on entry and restore it on exit.
  - Abort with `er_print_callstack` where a different thread clears the structure. Read the stack of that thread from the core.
  - Before you write the fix, read `git log origin/develop` for the function. A fix can already be there.
- **A defect that needs concurrent sessions and goes away with `call_stack_dump_on_error=yes`**: first suspect state that a reused XASL clone kept. Parallel scan workers and the leaders of other sessions use one clone pool, and `qexec_clear_xasl` resets only what it knows. (P38)
  - Reproduce it with about six clients on optdebug. `ASSERT_ERROR ()` finds a callee that returned an error without `er_set` (a -495 with no root error).
  - An abort there can leave only the text `<install>/log/coredump/*.coredump`, and no OS core.

## 8. Waits and overlap

- **A lock or mutex wait** is off the CPU, so cycle samples do not show it. Use two `sudo perf record -p <cub_server pid>` processes (P39):
  - one on `syscalls:sys_enter_futex`, filtered to op 128 or 0, with `--call-graph dwarf`; one on `syscalls:sys_exit_futex`.
  - Pair each enter with the next exit of the same tid. Each wait has about 2.4 µs of tracer cost.
  - Write through `-o - | cat > <file>`. Start each recorder with `setsid` and stop it with SIGTERM.
  - bpftrace cannot read tracepoint arguments on this kernel, and its stacks lose the CUBRID frame.
- **"Work went down, wall time went up"**: read the threads of the server, not the totals. (P29)
  - `perf stat -e instructions:u -x, -p <cub_server pid> -- csql -C … -i q.sql` counts all server threads. A `select 1` run gives the floor.
  - `perf record -e instructions:u -c 2000000 -p <pid> -- csql -C …`, then `perf script -F comm,tid,time,period,ip,sym`. Add up for each tid and 100 ms: this shows which stages ran at the same time.
  - Name the stage by its top symbols and the trace of the query. Do not use a thread list from before the query. On a loaded host, the times show only the order.

## 9. Stop a tool in a network namespace (P43)

This is for a tool that you started with `sudo ip netns exec <ns> sudo -u <user> …` and hold with SIGSTOP.

- Signal the tool by its own pid: `sudo ip netns pids <ns>`, filtered by `/proc/<pid>/comm`. Never use the pid of the background job or `pgrep -x cub_admin`: that also finds the tools of other sessions.
- To continue, also `sudo kill -CONT` each sudo parent up to the subshell of the probe. A sudo stops itself with its command and does not wake up with it.
- sudo does not pass a `kill -9` on.

## 10. A message of a CAS fold tool (P33)

Code that runs in the server for a thin tool can print to the server's stderr instead of the tool's. Decide this on the build, never with a search for `fprintf (stderr`.

- `tools/fold-v2/stdio-census.sh <tree>` lists the relocations to `stderr`, `stdout`, `perror`, `printf` and `puts` with file:line and function.
- Or start the server with `cubrid-server-control`: its start log has the server's stdout and stderr. Compare the streams of the tool and that log with the same run on develop.
- A file with `UTIL_SERVER_TOOL_CONSOLE` or `UTIL_SERVER_TOOL_STREAMS` before its last include already prints to the tool. A shared file that it calls does not (load_common.cpp, file_hash.c).
