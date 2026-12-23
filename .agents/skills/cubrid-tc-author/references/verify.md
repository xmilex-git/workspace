# Verify on three optdebug builds

You run everything here yourself. Use only optdebug (user, 2026-10-30): release hides asserts. The PR table names optdebug. CBRD keys in parentheses name the case in `PITFALLS.md`.

## §0 Rules for every run

- Run CTP only with `just ctp <sql|medium|shell|shell_perf|ha_shell> [DIRS...]`, from `/home/cubrid/dev/workspace`. Never run `ctp.sh` on the host.
- Name the TC ref: `PR=<n>`, `TC_REF=<ref>`, or `CTP_ARGS="--testcases-as-is --testcases <dir>"` for a worktree that is not pushed.
- Builds and CTP go through `tools/heavy/heavy build|test` with `run_in_background`.
- Match a core to the pid of your own server (core.<thread>.<pid>), never by its time.

## §1 The three builds

| point | merged mode | open mode |
|---|---|---|
| **pre** (직전) | `git -C ~/dev/cubrid-worktree/develop rev-parse <merge_commit>^` | `git -C ~/dev/cubrid-worktree/develop merge-base origin/develop <head_sha>` |
| **fix** (직후) | `<merge_commit>` | `<head_sha>` — build the PR head (before the PR exists: the local engine branch head) locally |
| **dev** (최신) | `git -C ~/dev/cubrid-worktree/develop fetch -q origin develop && git rev-parse origin/develop` | same |

Record the three **full** shas in `results.md`. Use an install again that is already under `~/optdebug/`.

**First the archive** of gha-ci:

```bash
SHA=<full sha>; URL=http://192.168.1.48:30080/builds/develop/$SHA/debug/CUBRID.tar.gz
curl -sfI "$URL" | head -1            # HTTP/1.1 200 OK → archive exists
D=~/optdebug/CUBRID-cbrd<N>-<pre|fix|dev>; mkdir -p "$D"
curl -sf "$URL" | tar -xz -C "$D" --strip-components=1   # tarball root is CUBRID/
ls "$D/bin/cub_server" "$D/jdbc/cubrid_jdbc.jar"       # both must exist; no jar = CTP refuses sql
```

**A local build** when the archive does not have the sha:

```bash
WT=~/dev/cubrid-worktree/cbrd<N>-<pre|fix>
git -C ~/dev/cubrid-worktree/develop worktree add "$WT" <sha>        # open mode fix: the PR branch instead
cd /home/cubrid/dev/workspace
INSTALL_PREFIX=~/optdebug/CUBRID-cbrd<N>-<pre|fix> WORKSPACE="$WT" just build optdebug cbrd<N>-<pre|fix> \
  > .git_ignored_dir/scratch/tc-author/CBRD-<N>/build-<pre|fix>.log 2>&1
tail -3 .git_ignored_dir/scratch/tc-author/CBRD-<N>/build-<pre|fix>.log   # ends with "installed optdebug (...) -> <dir>"
```

The CTP runner refuses an install whose conf is not a reference state; `just build` leaves one.

**A sha before 2026-07-15 has no `optdebug` preset** (CBRD-27049). Port only the build files, in the same way on pre and fix, and say so in the verification section of the PR body (CBRD-26930):

```bash
git -C ~/dev/cubrid-worktree/develop show dab6cf7c3 -- CMakePresets.json CMakeLists.txt > "$R/optdebug-port.patch"
git -C "$WT" apply --3way "$R/optdebug-port.patch"
git -C "$WT" diff HEAD --stat -- src                      # must print nothing: engine sources unchanged
```

## §2 Generate the answer on fix (sql)

```bash
TC=~/dev/cubrid-tc-worktree/cbrd_<N>            # or the tc/pr-<PR> worktree
DIR=<scenario-relative case dir, e.g. _36_guava/cbrd_<N> or _13_issues/_26_2h>
RUN=$DIR                                        # _13_issues: RUN=$DIR/cases/cbrd_<N>.sql (see below)
echo PLACEHOLDER > "$TC/sql/$DIR/answers/cbrd_<N>.answer"      # no answer = case skipped but PASSED
cd /home/cubrid/dev/workspace
CTP_ARGS="--testcases-as-is --testcases $TC" CTP_KEEP_COPIES=1 BUILD=~/optdebug/CUBRID-cbrd<N>-fix \
  just ctp sql $RUN 2>&1 | tee .git_ignored_dir/scratch/tc-author/CBRD-<N>/gen.log
```

The result is `<run dir>/shard_0/testcases/sql/$DIR/cases/cbrd_<N>.result`. The case is NOK here because of the placeholder. Then:

1. `grep -c '^=====' <result>` equals the number of statements. If not, a statement did not run, or a `;` in the header became one.
2. Read **every** block against the intent of the case: twin blocks are identical, each promised trace token is there, and no `Error:` block except the designed ones (no `-493`, no `-1071`).
3. For `_13_issues`, give the case file as `RUN`, never the flat directory: another case there can core the pre or fix build (CBRD-27327).
4. `cp <result> "$TC/sql/$DIR/answers/cbrd_<N>.answer"`.

**Shell** has no answer: `CTP_ARGS="--testcases-as-is --testcases $TCEX" CTP_KEEP_COPIES=1 BUILD=<fix> just ctp shell <dir>` (or `shell_perf`).

- Read `<run dir>/shard_0/testcases/shell/<dir>/cases/<name>.result`: one line for each check, all `OK`.
- The measured values are in the xtrace: `<run dir>/shard_0/CTP/result/shell/current_runtime_logs/test_local.log`.
- When pre is expected to crash, set `NO_ABORT_ON_CORE=1`; else the shard stops at the first core and there is no `.result` (CBRD-26930). For a probe of many rounds, also raise `CTP_CRASH_LOOP_CORES` and `CTP_MAX_SHARD_CORES`.
- CTP runs a failed shell case a second time. `test_local.log` has both executions (`TEST START`), the `.result` only the last. Read every execution (CBRD-27293).

## §3 The three-point run

```bash
cd /home/cubrid/dev/workspace
R=.git_ignored_dir/scratch/tc-author/CBRD-<N>
for p in pre fix dev; do
  CTP_ARGS="--testcases-as-is --testcases $TC" CTP_KEEP_COPIES=1 BUILD=~/optdebug/CUBRID-cbrd<N>-$p \
    just ctp sql $RUN > "$R/run-$p.log" 2>&1 &
done; wait
for p in pre fix dev; do echo "== $p"; grep -E 'RESULT:|\[NOK\]|\[OK\]|core' "$R/run-$p.log" | head -20; done
```

**Look for cores yourself**: the local runner writes them to `/data/core` of the container, where the find of a case does not look. Read the `CORE` mark of the runner and `/bench/hdd/core/ctp/<run>/`. Each core is a failure of that run (user, 2026-10-12). Cite the `provenance.txt` of each run in `results.md`.

## §4 More runs on fix

1. **Determinism**: §3 with `for p in fix fix fix`. All three are `OK`. A difference is a nondeterministic output: go back to step 3 and never widen the answer. A case that depends on an estimate or a page count also runs 3 times on pre and dev.
2. **CCI** (sql; user, 2026-11-03): `CTP_ARGS="--testcases-as-is --testcases $TC" CTP_KEEP_COPIES=1 BUILD=~/optdebug/CUBRID-cbrd<N>-fix just ctp sql_by_cci $RUN`.
   - OK: no `.answer_cci`. NOK by a driver difference (float precision, plan on every result set): commit the `.result` as `answers/cbrd_<N>.answer_cci`. Any other difference is a defect of the case.
   - When the `.answer` changes later, make the `.answer_cci` again in the same commit.
3. **Parent directory** (sql): `just ctp sql $DIR` over the full directory of the TC (`_13_issues/_26_2h`, `_36_guava`).
   - This TC is NOK only here: its cleanup or its names collide. Go back to step 3.
   - Another TC is NOK: run it alone on dev. NOK there too: not ours; name it in the 검증 section. OK there: this TC disturbed it.

Before 58aa0eddf (CBRD-27287, 2026-10-07), a statement that calls an undeclared stored function tens of thousands of times can lose the CAS connection (`IOV_MAX` in the server log). Later `show trace` output is then null. Keep such calls near 1,000 for each statement (CBRD-27299).

## §5 Expected verdicts

`results.md`:

```markdown
| build | sha | case | verdict | cores | expected | matches? |
| pre | <sha> | cbrd_<N> | NOK | 0 | NOK | yes |
| fix | <sha> | cbrd_<N> | OK ×3 | 0 | OK | yes |
| dev | <sha> | cbrd_<N> | OK | 0 | OK | yes |
| fix cci | <sha> | cbrd_<N> | OK (answer_cci: none / added) | 0 | OK | yes |
| fix dir | <sha> | <parent dir> | OK (other NOKs: none / <case>: NOK on dev too) | 0 | OK | yes |
```

| verdict | pre | fix | dev (merged mode) | dev (open mode) |
|---|---|---|---|---|
| R1 / R2 / R3 | **NOK** | OK | OK | NOK, same diff as pre |
| R4 shell_perf | **NOK** by the ratio | OK | OK | NOK, same ratio as pre |
| R5 correctness | OK; **NOK** when the data triggers the defect on each run (CBRD-26799) | OK | OK | OK |

- **pre is OK where NOK is expected**: the case does not reach the corrected path. Go back to step 3 (data size, hint, twin). After **two** rounds that are still OK on pre: **STOP** and report; it can be R6, and the user decides.
- **fix is NOK**: the case or the answer is wrong, or a develop assert fired. Read `console.log` for `Assertion`. After a server abort, judge only the statements before it (-581/-669/-677 follow).
- **pre by directory after an abort**: the next file runs over the tables of the former one. Read pre from runs of one file (CBRD-27299).
- **dev differs from fix**: §6.

**A behavior that fix cannot run** gets a develop-only file `cbrd_<N>_<topic>.sql`. Its answer comes from dev, dev is OK ×3, and its pre and post rows say "해당 없음 (<reason>)". Run pre and fix with the path of the common file, not the directory. The two reasons:

- The syntax changed after the fix: "해당 없음 (<문법>이 수정 뒤 도입, <commit>)". Cite a run of an old-syntax copy on fix, compared block by block with the develop answer (CBRD-27100).
- fix asserts there, and a later develop commit corrected it: "해당 없음 (직후 assert, CBRD-<M>에서 완화)". Quote the assert line in the PR body (CBRD-26722).

**An R5 issue that also specifies changed results** has two files: `cbrd_<N>.sql` (pre OK) and `cbrd_<N>_spec_change.sql` (pre NOK) (CBRD-27181).

## §6 Regression of the latest develop

dev shows a core, an `Assertion` or a different result, while pre and fix are as expected:

1. Run dev alone one more time. Known false alarms are in `docs/ci-flaky-cases.md`.
2. If it repeats, keep the run dir. Copy `console.log`, the diff and `provenance.txt` into `<rundir>/regression/`. For a core, save `gdb <install>/bin/cub_server <core> -batch -ex bt`.
3. Do **not** open the PR. Go to step 7 with the regression comment. The ticket stays open; write "회귀 대기" into its body.

## §6b The fix itself changed a result

A shape gives another result on fix than on pre, dev agrees with fix, and the issue promised no change. **STOP** and report. The default (user, 2026-10-08):

- **The TC must pin that shape** (CBRD-27041, CBRD-27071): leave the shape out, push the branch to the fork without a PR, and file a workspace issue. Post one JIRA comment with the repro SQL and the three-point table, which links the branch and says that the TC PR follows. The ticket waits as 회귀 대기.
- **That shape is a defect outside a complete TC** (CBRD-26722): open the PR without it. STOP only for the decision how to file the defect. The PR body names the key; add the check after that issue is corrected.

## §6a Probe an install before you write a shell case

- **Through CTP**: copy a throwaway script into the TC worktree, run it with the command of §3, delete it. For many shapes, write one script with a `probe <tag> <query>` helper, or a directory `sql/<dir>_probe/cases` with a placeholder answer. Set `NO_ABORT_ON_CORE=1` and put shapes that can hit a known assert last (CBRD-27184).
- **On a host server**: make a symlink tree over the install with private `conf/`, `log/`, `tmp/`, `var/`, `databases/` and its own port. `CUBRID_TMP` is a short symlink (107 bytes at most for a socket). Stop the server with the wrapper of `cubrid-server-control`, and its cub_master with SIGTERM after you checked `CUBRID` in `/proc/<pid>/environ`. Never use `cubrid service stop` or pkill.
- **Fast draft**: run the case on the three installs with `tools/fast-gate/fast-sa.sh` (csql -S). It runs with --no-auto-commit, so add `commit;` after the setup. It does not know the locale-loaded collations.
- **Margins and order of predicates**: CTP masks digits. `;plan detail` in a fast-sa input prints each selectivity and the check order (CBRD-27100).
- **A path without a trace token** (for example CREATE INDEX): prove it. Use the parameter values that CTP pins, because a local build has `parallelism=24`.
  - Without gdb: count `er_log_debug` lines between markers. SA: `select * from mark_<x>;` leaves `Unknown class "dba.mark_<x>"` in csql.err. CS: a duplicate-key insert into `t_mark` leaves `key: N` in the server log. Parallel paths log one time for each worker (CBRD-27041).
  - With gdb on `csql -S` in a fast-sa namespace: set `dprintf` by `file:line` on the corrected branch and on the start of a worker. Print only `$_thread`, arguments or globals: an optimized-out local aborts the script. Separate queries with `select repeat('M', <case line>)` (CBRD-26799, CBRD-27181).
- **A specified limit where the old and the new path differ** is a path probe that stays in the TC: one for each dispatch condition (CBRD-27181).
- **Locks need two sessions**: for a new parallel read path, session 1 runs `SELECT ... FOR UPDATE`, session 2 runs `set transaction lock timeout 1` and an UPDATE of a selected row. It must time out on every point, as with the `no_parallel_scan` twin (CBRD-26722).

## §7 Clean up

- After `results.md` is written, read `provenance.txt` and delete your run dirs: `rm -rf /home/cubrid/ctp-run-out/<tooling-repo>/sql-<timestamp>-<pid> || podman unshare rm -rf <same>`. Write each path out in full. Keep the regression dir of §6.
- Delete the cores that you analyzed. Delete `~/optdebug/CUBRID-cbrd<N>-*` after the final report, unless another issue uses the sha.
