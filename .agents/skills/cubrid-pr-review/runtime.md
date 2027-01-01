# Runtime verification for a PR review

Step 3c of `SKILL.md` leads here. Use `curl --noproxy '*'` for the LAN hosts below.

## 1. Reuse CI evidence first

- `gh pr checks <N> -R CUBRID/cubrid` lists the gha-ci statuses (`build (debug|release)`, `test_sql`, `test_medium`, `test_shell`) and their run URLs.
- `/run rerun <run id>` runs only the cases that failed in that run (`plan/split.meta` shows `total=` the rerun count). Read the two runs together.
- The gha-ci artifact server keeps every run at `http://192.168.1.48:30080/runs/<run id>/`:
  - `<suite>/collect/verdict` and `<suite>/collect/failed.list` (one `shard<TAB>case` per line)
  - `<suite>/plan/split.meta`: `tc_branch` and `tc_sha` show whether the run used `tc/pr-<N>`
  - `<suite>/plan/shards/<NN>.list`: which shard ran a dir
  - `<suite>/shard/<NN>/build.read`: the engine `sha` and `mode` that the shard tested
  - `<suite>/shard/<NN>/summary_info`: `ok` / `nok` with ms for each case
- A case that passed with the PR head sha and `tc/pr-<N>` needs no local run.

## 2. Builds

- CI tarballs (with `build.meta`):
  - `http://192.168.1.48:30080/builds/pr/<head sha>/debug/CUBRID.tar.gz`
  - `http://192.168.1.48:30080/builds/develop/<merge-base sha>/debug/CUBRID.tar.gz`
- The "debug" slot is an optdebug build. Compare the head and merge-base tarballs of one slot; never compare across build types.
- Extract under `.git_ignored_dir/scratch/pr<N>/runtime/<label>/`. The install root holds `bin/cub_server`, `lib/libcubrid.so` and `jdbc/cubrid_jdbc.jar`; ctp-run refuses an install without the jar.
- Record `build.meta` and `sha256sum lib/libcubrid.so`. `cub_server` is a launcher and is no build fingerprint.
- When there is no tarball for the sha or build type, build with `just` per the `cubrid-build` skill.

## 3. Runs

- Run every CTP suite or subset from the tooling repo root with `just ctp <sql|medium|shell|ha_shell> [DIRS...]` or `just ctp-rerun <CI URL>`. Never run `ctp.sh` on the host. Run a subset in the foreground and a whole suite with `run_in_background`.
- Name the testcase ref: `PR=<n>`, `TC_REF=<ref>`, or `WORKSPACE`. A run with none of the three refuses.
- For a TC-only PR from a fork (no `tc/pr-<N>` branch), use `TC_REF=pull/<TC PR>/head`. Check that the `testcases=` sha on the `provenance:` line is the PR head: a ref that origin cannot fetch falls back to develop with only a warning.
- An A/B pair can run at once. Runs isolate their containers and lock the testcase checkout.
- Host gotchas: `/usr/bin/grep` for `-E`, inline `VAR=x cmd` instead of bare `env`, and multi-command logic in a script run as `bash <script>`.

**TC fail-before / pass-after**: run `BUILD=<install> PR=<N> CTP_HANG_SECS=<s> CTP_KEEP_COPIES=1 just ctp sql <dir>` for the merge-base and for the head.
- Each run starts a fresh server, which exposes temp-file and cache-dependent defects.
- CTP has no per-case timeout. The hang watchdog stops a shard that printed nothing for `CTP_HANG_SECS`, so set it above the case's normal time. It first saves the `cub_server` stacks and `tranlist`/`lockdb` in `shard_0/hang/`.

**Review-only SQL** (for example a linked ticket's repro):
1. Export a testcases tree: `git -C <tc checkout> archive origin/develop sql | tar -x -C <scratch>/tc-adhoc`.
2. Add `sql/_99_review_adhoc/<id>/cases/<id>.sql`, with an answer that contains `PLACEHOLDER`. With no answer file, CTP skips the case and still reports PASSED.
3. Run `TC_REF=develop CTP_ARGS="--testcases-as-is --testcases <scratch>/tc-adhoc" CTP_KEEP_COPIES=1 just ctp sql _99_review_adhoc/<id>`. Its NOK is the placeholder; the `.result` is the evidence.

**A case that the dir-split runs exclude** (`.agents/skills/ctp-run/dirsplit_exclusions.txt`): add `EXCLUDE=''`.

## 3a. Differential probing and path activation

Use this for BASE-vs-HEAD queries (representative and random shapes) on two CS optdebug servers with separate claimed ports and install copies.

- **Prove the target path first** (P32). SHOW TRACE, a counter or a `perf record -p <pid>` symbol band must show the PR's path, for example `SCAN (bitmap heap lookup)`, `parallel workers: N>1` or the spill path. A silent `TABLE SCAN`, tiny compressed pages or a serial scan proves nothing.
- **Compare `EXPLAIN` with `SHOW TRACE`** when a PR touches scan flags or plan selection. Equal rows can hide a plan mismatch, such as a key-order `iscan` in `EXPLAIN` and an iterative `SCAN (bitmap heap lookup)` in `SHOW TRACE`.
- **Compare full client rows plus robust aggregates** (P13), and count all differing lines (P10).
- **A comparison script must fail when no server runs** (P84). Before each statement file, read the pid of `cub_server` and stop if it is empty.
  After the run, count the files that show the expected result or error. "0 deaths" and "0 differing lines" are also the output of no server.
  - Put the install under a short path (`~/<name>/`): `<install>/var/CUBRID_SOCK/sp_<db>.sock` has 107 bytes at most.
  - Turn cores off with `ulimit -S -c 0`. A hard limit (`ulimit -c 0`) ends each CTP container before its first case.
- **Memory check**: for a C/C++ heap or buffer change, run the differential smoke again on an optdebug install copy. Set `use_system_malloc=yes` in `cubrid.conf`, and `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` in the server and `csql` environment.

## 3b. Test-data and CLI traps (P34)

- **LZ4 and B-tree prefix compression**: `REPEAT('x', N)` and low-entropy strings compress into few pages and prevent multi-page scans or spills. Concatenate distinct `MD5(...)` values.
- **`PARALLEL(N)` silent serial fallback**: the scan is serial when B-tree user pages are below `parallel_scan_page_threshold` (default `100`, server-conf-only). Size the index keys above it and confirm `parallel workers: N>1` in `SHOW TRACE` (P14).
- **High slot IDs (`slotid >= 640`)**: normal MVCC record headers cap live slots below 640 per page. Use `DONT_REUSE_OID` and several insert/delete cycles on the table.
- **`SHOW TRACE` returns `NULL`** in multi-statement `csql -c "..."` and in SA mode (`csql -S`). Run `SET TRACE ON; <query>; SHOW TRACE;` with `csql -i <file>` against a CS server.
- **`USING INDEX` with `GROUP BY`**: write `WHERE ... GROUP BY ... USING INDEX idx(...) ORDER BY ...`. `USING INDEX` before `GROUP BY` is a syntax error.
- **Non-dynamic parameters** such as `index_scan_key_buffer_pages` and `parallel_scan_page_threshold` fail `SET SYSTEM PARAMETERS`. Set them in the `cubrid.conf` of an install copy and restart with `cubrid-server-ctl.sh`.
- **OID or sector order**: csql prints an object column as its class name (`dba.t`), never the OID. `cubrid diagdb -d 1 -o <file> <db>` (SA) lists the heap's partial and full table entries in table order.
- **MVCC `REPEATABLE READ` in `csql`**: under default auto-commit, each `SELECT` is a new transaction and `SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;` has no effect across statements. Pass `--no-auto-commit`.

## 4. Record and clean up

- In Runtime Verification, name the build (sha, build type), the testcase ref and sha, and the verdict of each run. For a hang, add the stuck frames.
- Until the review is posted, keep the small evidence (stacks, provenance, `.result`) in `.git_ignored_dir/scratch/pr<N>/evidence/`. Delete run dirs and downloads as soon as you read them, by literal path (`rm -rf <dir> || podman unshare rm -rf <dir>` for kept copies).
- After the post, do the cleanup of SKILL.md Step 6 (P75).

## 5. Judge a TC
- A TC header can say that the case runs on a plan cached by an earlier run. Then check every earlier statement with the same text apart from `/*+ recompile */`. The XASL cache key leaves that hint out, so a recompile replaces the entry and its clones. Show the precondition on the pre-fix build, where the case must hit its defect; a pass on develop is no proof. (P62)
- When a later round adds a case for a defect of an earlier head, run it on that earlier head's CI tarball. It must fail there. Read its plan with trace, because an earlier `create index` or statistics update can change the plan and miss the defect. Run a fix that you propose the same way (adhoc tree, both builds) before you post it. (P63)
- When a TC PR changes how a shell case detects a failure, also run a copy that forces that failure. That copy is an unpushed commit with `TC_REF=<sha>` (`cubrid-tc-author` P5). Read the old and new behavior off its logs. A PR-body claim that the logs contradict is a finding. (P65)
- When a TC author asks whether the data can shrink, answer with a run. Run a smaller copy in an adhoc tree on a pre-fix and a develop build. Consent when all three hold (P66):
  - The same cases show the threshold path in their traces with a margin (`show heap capacity` pages).
  - The pre-fix build fails at least the same cases.
  - Every develop twin matches.

  The reply quotes pages, case sets and times of both sizes, and the per-case CI time from a gha-ci `summary_info`.
- When the gha-ci archive has no pre-fix tarball (it keeps develop builds from 2026-11-20 on), build the latest develop with only the fix's guard reverted. Use your own worktree, a release build, and the factory conf of the same sha; never an install of another session. The PR's file must fail exactly the queries that the guard covers, and every twin and positive control must match. (P67)
- An isolation TC PR has no `just ctp` runner. Run each case's statements in a two-session csql, on the CI tarballs of the engine commit and of its parent. Time how long the other client's DML waits. QA's failing list is not the full set, because retries (`testcase_retry_num=4`) hide races. Time every same-shape case of the suite. (P46)

## 6. Try a fix before you propose it
- Before you propose a fix with an expected effect, run it on the real values: a script over the table's data that reproduces the code's procedure and matches the current measured count. Quote the simulated numbers with that basis, never a prediction. Also run a proposed skip condition on the shape that the PR's goal names, with its action inside the load. (P45)
- To try a fix of one or two `.c` files without an engine build (P70):
  1. Compile those files with the release `cubridsa` flags of `compile_commands.json` and link them into one shared object.
  2. Preload it over the CI tarball's library: `LD_PRELOAD=<fix.so>:<install>/lib/libcubridsa.so.11.5 csql -S`. Set it for csql alone, never for `perf` or `bash`.
  3. Build the unmodified files the same way as the control.
  4. A preload into `cub_server` replaces no function that `libcubrid` calls itself (`-Bsymbolic-functions`). Only calls through a data object, such as the `tp_*` type tables, reach the new code. Show in the server log that the new file ran.
  5. Say in the comment that it ran serial only.
- Before you propose a fix that saves and restores state, find each reader of that state (`code-index references`). Run a long repetition
  that goes through each reader, against develop. Compare each sequence, never only the sum over many short ones. (P78)
- When you propose to move a check, list what the code between the two places adds or removes (a hidden column, a derived table). Run one
  statement for each on the trial build, against develop. A matrix that has the construct in one clause only does not show the loss. (P74)

## 7. Performance, sort, encoding and read-ahead PRs
- Count calls with one of these on the release SA run (P43):
  - `valgrind --tool=callgrind --toggle-collect=<function>`, or `--dump-instr=no` with `callgrind_annotate --inclusive=yes` and its `calls=` lines.
  - A counter compiled into a scratch build of the sha.
  - Uprobes on the release binary: `perf probe -x` with demangled names, and a global bpftrace probe started before the workload and stopped with SIGINT.

  Put the CUBRID environment on the workload's own command line. Take a split by caller (in-buffer sort, merge) from callgrind's caller lines.
- Before a whole-query delta becomes a fix request, split it by phase (P44):
  - Run `perf record -e instructions:u -c 10000000 --call-graph dwarf,32768` on the release SA run and class each sample by its stack. Release inlines `sort_inphase_sort` and `sort_exphase_merge` into `sort_listfile`. `sort_run_sort` below it is the in-buffer sort; a comparator outside it is the merge.
  - Give the part outside the PR's code its own number and its own name. Measure it against a base query that keeps everything but that work: a derived table kept by `/*+ NO_MERGE */`, with its two scans checked by `;plan detail`. A `LIMIT`-only derived table is merged and does not work as a base.
  - Request only what the PR's code can change.
- When a counter delta goes into a comment (`cubrid plandump` Fix/Unfix, perfmon), record every counter that feeds the same total (Lookups, Hits, Inserts). Quote runs where only the PR's path differs. (P47)
- A PR can replace comparator calls with a cheaper decision structure (offset-value codes, a tree of losers, a key prefix). Judge the instructions of the whole phase against a develop build on the same database (P50):
  - Count the structure's decisions with uprobes, and divide the self time of its functions by that count.
  - Compare that with develop's comparator call on the same key.
  - A PR build with the structure switched off is not develop.
- An increment can add a correctness fix to a shared decision path for one consumer. Then measure the queries that do not need it. Compare with a build that confines the fix to that consumer. (P52)
- When a PR rewrites a sort or merge path, find the existing sql directories that drive it through parallel worker runs, such as `_36_guava/cbrd_27802`. Run them with `just ctp sql` on the head's optdebug build before you post. (P53)
- When a writer picks one of two encodings by a cheap count, log the stored length of both for each record with an instrumented build. Use rows with sparse differences and rows with dense ones (numeric columns, strings), each misaligned by the header growth. (P49)
- When early returns of a writer decision skip its check, run one shape for each early return, read off the code's conditions. (P51)
- Measure the cold-cache gain of a read-ahead or prefetch PR on two layouts: contiguous pages (one large column, rows in insert order) and the author's layout. Compare with develop and with the feature off. Run a proposed fix on both layouts before you post it. (P64)
