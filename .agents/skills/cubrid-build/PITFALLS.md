# PITFALLS — the rules in SKILL.md and the builds that produced them

Each `P<n>` is one rule. The **Rule** line is the exact sentence SKILL.md carries at the step named in
**Applies at**; keep the two byte-identical (`rg -F "<rule>"` finds both). **Case** is the build or
gate that paid for the rule. **Source** is where the lesson lived before it was folded in here
(auto-memory slugs are deleted once absorbed; kept for traceability only).

Adding a case: one `Case (YYYY-MM-DD):` line under the rule it confirms, in the session that hit it.
A new rule only when no rule fits — then add the sentence to SKILL.md in the same commit.

### P1 — two build types, two jobs
- Rule: A gate needs both: optdebug (assert and fault-injection detection, small smoke) and release (large data and performance measurement — a large database never goes on optdebug).
- Applies at: Build modes
- Case (2026-07-22, SSOT): plain debug builds were retired and `debug` remapped to the optdebug preset; a gate run only on release reported `NEW:0 GONE:0` for a branch breaking invariants, because `assert()` compiles out of release (wf268 #286, 2026-09-19). Large verification and performance measurement on optdebug mis-measure; optdebug is for asserts, fault injection and small smoke.
- Source: CUBRID_SSOT.md §3.2, §3.8

### P2 — `~/CUBRID` is a directory here
- Rule: Every `just build|rebuild` passes `INSTALL_PREFIX=<dedicated dir>` (a per-ticket or per-candidate path, never the shared default install), and `just incr` is the only recipe that may run without it.
- Applies at: Build modes
- Case (2026-09-21): `~/CUBRID` on the Rocky 8 host is a real directory (`CUBRID-develop -> ~/optdebug/CUBRID-develop` plus live `databases/`, `tmp/`, `var/` used by other sessions' servers). `ln -sfn <dest> ~/CUBRID` then creates `~/CUBRID/<basename>` inside it: the repoint silently does nothing, `$CUBRID` keeps the old install, and stray symlinks accumulate in a live directory. Since 2026-10-28 the `build`, `rebuild` and `use` recipes refuse to repoint a directory and name `INSTALL_PREFIX` instead. Campaign and branch builds must never overwrite the shared default install (SSOT §3.2).
- Case (SSOT §2 실수 7): a `just build` during a measurement run repointed `~/CUBRID` and collided with the shared master's port.
- Source: memory:cubrid-home-symlink-is-a-directory, CUBRID_SSOT.md §3.2

### P3 — the fingerprint is libcubrid
- Rule: Two builds are told apart by `sha256sum lib/libcubrid.so.11.5` (and `libcubridsa.so` for SA runs), never by `bin/cub_server` (a launcher) or by the version string (`just incr` never regenerates `version.h`, so `cubrid_rel` keeps the last configure's hash); a build report carries the fingerprint and the build log's `installed … -> <prefix>` line.
- Applies at: Build modes
- Case (dpin #338/#340): the counter harness hashed `bin/cub_server`, which only links `lib/libcubrid.so.11.5` (243 MB, all engine code); the hash was identical for the pre-fix and post-fix builds, and a worker reported "the crashing and the passing binary are the same".
- Case (2026-10-13, PR 8145 gate): an incr build of 003104e still printed 8f6c805 in `cubrid_rel`; a build criterion of "cubrid_rel names the new commit" failed the gate on a good build.
- Source: memory:cub-server-hash-not-build-fingerprint, CUBRID_SSOT.md §3.1

### P4 — a copy runs the original's libraries
- Rule: A `cp -a` copy of an install runs the original prefix's libraries on the host, because CUBRID binaries carry `DT_RPATH=<original>/lib`, which wins over `LD_LIBRARY_PATH`; so a host-side baseline copy is probed before the original is rebuilt, or its `lib` is bind-mounted over the RPATH dir inside the job namespace, or it is made a real install with `patchelf --remove-rpath && patchelf --force-rpath --set-rpath <copy>/lib` on every ELF under `bin/` and `lib/` — and `readelf -d <copy>/bin/csql | grep RPATH` is read before any "base = …" comparison.
- Applies at: Copies of an install
- Case (2026-09-28, #372): `cp -a install-release install-release-c2` kept `DT_RPATH=<build prefix>/lib`; every "c1"/"c2" job loaded whatever the prefix held, and #372 concluded "commit 1 has no measurable gain" from a build compared with itself. Sign of the trap: two builds whose machine code differs on a per-row path give equal exact counts (±0.05 %).
- Case (2026-10-12, PRs 8130/8133/8136/8137): four reflink copies made as pre-fix baselines, originals rebuilt in place; `cubrid_rel` of the copies printed the new build, and one lane's "pre" trace numbers were fix numbers.
- Case (2026-10-20, CBRD-27583 lane B): a hand-written gdb job on an install copy ran the new build and produced a phantom defect (S3-43, withdrawn). `patchelf` (`nix-env -iA nixpkgs.patchelf`) fixed 34 files in a release install; plain `--set-rpath` turns DT_RPATH into DT_RUNPATH, `--force-rpath` keeps it; `ldd <copy>/bin/cub_server` must list `<copy>/lib`. The same week an in-place rebuild while another session's `just ctp` was copying the install produced a shard with mixed builds.
- Case (2026-11-28, PR 8808): the "before" copy `CUBRID-cbrd28032rp-hf` still had `RPATH=<head prefix>/lib` after the head was rebuilt, so an old-vs-new run printed 0.00% on all three joins; `readelf -d` showed it, `patchelf --set-rpath <copy>/lib` over 35 ELF files made the copy run its own code (`cubrid_rel` printed the old stamp) and the same run gave -29.5%.
- Source: memory:install-copy-rpath-loads-original-libs, memory:bench-measurement-pitfalls

### P5 — `just build` has no SUPPORT_XA
- Rule: A DBLink DML check needs `cmake --preset optdebug -DCMAKE_INSTALL_PREFIX=<prefix> -DSUPPORT_XA=true` before `just build optdebug` (or a gha-ci archive build, which has XA), verified with `nm -D lib/libcascci.so | grep cci_xa_prepare`; a plain `just build` fails every remote-DML case with "N rows affected" and an unchanged remote; `just rebuild` wipes the build tree and with it the cached `-DSUPPORT_XA=true`, so configure again before it, for every build type the check runs on.
- Applies at: Commands
- Case (2026-10-07, CBRD-27365): the first candidate optdebug build had no `dblink_2pc_*` symbols and its libcascci lacked `cci_xa_prepare`; the remote CAS log showed `end_tran ROLLBACK` with no `xa_prepare`, so remote DML cases were NOK on the fixed engine. CI's build.sh passes `-DSUPPORT_XA=true`.
- Case (2026-10-20 and 2026-10-27, CBRD-27583 i1 / PR 8213 v36): a gha archive develop (XA on) was compared with a just-built branch (XA off), and later dblink shell cases were listed in a gate prompt on a reused `just incr` install — false NOKs both times (cbrd_27365, cbrd_26851 #16, cbrd_26921, cbrd_24501). In SA gdb: after the sink, `log_commit` never calls `dblink_2pc_get_participants`.
- Source: memory:just-build-lacks-support-xa

### P6 — a build resets the conf
- Rule: every build reinstalls `conf/cubrid.conf` from the source template; `build` then re-applies `just conf` (the campaign conf: `double_write_buffer_size=0`, `parallelism=24`, `log_buffer_size=256M`), `rebuild` and `incr` do **not** — after any build, read `cubrid_port_id`, `parallelism`, `data_buffer_size`, `stored_procedure` and `max_plan_cache_entries` in the install's conf before using it, and restore a gate install's conf to the reference state.
- Applies at: Commands
- Case (workspace#157): CMake's install step reinstalls `conf/cubrid.conf` on every build, silently reverting whatever was there; `just build` now re-derives it, `just incr` does not.
- Case (2026-10-07, PR 8022 review #389): a develop install and its `-pc0` hardlink variant shared one `conf/cubrid.conf` (same inode), so the base ran with `max_plan_cache_entries=0` and a plan-reuse probe looked like a PR-only defect. Before an A/B: `rg -n '^(max_plan_cache_entries|plus_as_concat|return_null_on_function_errors)' <install>/conf/cubrid.conf` on both, `ls -i` the two conf files, and break a hardlink (`cp -p` to a temp name, `mv` back) before editing one.
- Case (2026-11-06, CBRD-24094 TLA+ repro): after `just incr` the install conf was the template again (`cubrid_port_id=1523`, no `parallelism`); the next server start brought up a master on the default port 1523 before the conf was read. Stopped it by pid, re-applied the session conf with `just conf`, restarted on the claimed port.
- Case (2026-11-10, PR 8198 review): the same after three `just incr` of a trace build: the second start ran on 1523 while the first run's master still held the claimed 1701 with the same `CUBRID_TMP`, and the server took a shutdown request from it mid-scenario; the rule now names `cubrid_port_id`, read before every start that follows a build.
- Case (2026-12-05, PR 8855 review r2): `INSTALL_PREFIX=<scratch install> just build debug <ver>` over a trace install re-applied the campaign conf, not the session conf `just port-claim` wrote, so the install read `cubrid_port_id=1523`; the next start brought up a master on 1523. Stopped through the wrapper, re-applied `CONF=.git_ignored_dir/conf/<db>.conf just conf`, restarted on the claimed port. `build` re-applying a conf does not make it the session's conf.
- Source: CUBRID_SSOT.md §3.3, memory:ab-install-conf-check-plan-cache, memory:gate-install-conf-must-match-reference

### P7 — a comment-only change gets no build
- Rule: A comment-only change gets no build: verify that only PR-added lines changed, that the code is identical with comments stripped, and that the CI formatters (`indent -l120 -lc120 -st`, astyle with the codestyle.sh options) leave it unchanged.
- Applies at: Smoke before the build
- Case (2026-09-29, PR 8022): after scrubbing workspace references from about 850 comments, a compile check was about to go to a worker; the user: "주석만 바뀌었는데 컴파일을 왜해. 그거 하지말고 마저 진행해." If a tiny non-comment change slips in (an unused table's id strings did), say so and let the PR's CI compile it; commit messages of a squash-merged PR need no cleanup.
- Source: memory:comment-only-change-no-build

### P8 — syntax-only with both compile commands
- Rule: For every changed TU, run the optdebug compile command from `build_preset_optdebug/compile_commands.json` with ` -fsyntax-only -fmax-errors=0` and the release command from `build_preset_release/compile_commands.json` with `-o /dev/null` (a real `-c` compile, not syntax-only), because `-Werror=maybe-uninitialized` needs the optimizer and only the release flags carry it; and when inserting a check into a long function, read the lines above it to confirm every variable it reads is assigned there.
- Applies at: Smoke before the build
- Case (2026-10-23, PR 8213 gate v16): a check read `statement->xasl_id` about 30 lines before `statement = session->statements[stmt_ndx]`; the optdebug syntax-only pass was clean, the release build stopped with `-Werror=maybe-uninitialized`, and the optdebug install crashed every CAS at the first statement of every CTP case (16 shards stalled, one gate lost).
- Case (2026-10-28, dry run): GCC's `-fsyntax-only` does not run the optimizer, so the release command as syntax-only cannot raise `-Wmaybe-uninitialized`; the rule now compiles the release command for real into `/dev/null`.
- Source: memory:syntax-compile-with-release-command

### P9 — the compiler is the census
- Rule: To find every reader of a field, rename it in the header (`<field>_CENSUS_<tag>`), syntax-compile every TU of the tree (`xargs -P`, ~1200 TUs in about a minute), parse the `has no member named` errors with their struct name and `in expansion of macro` notes into a sites table, then undo the rename and check the tree hash — a grep census misses sites.
- Applies at: Smoke before the build
- Case (dpin #355): a grep census missed `qdata_get_dbval_from_constant_regu_variable` and the diagnostic CTP died on it; the compiler census found 493 sites in 24 files (1214 TUs in 63 s with `xargs -P 48`). GCC's "did you mean" hint is not a matching signal (it suggested `domain_plan` for `arith_list_node::domain`); match on the struct name. Inline accessors that return the field (`REGU_VARIABLE_GET_TYPE`) need their callers checked too.
- Case (2026-09-30, PR 8022 C4, unused-member census): `private: … public:` wrapping reports nested accesses a rename stops at; GCC's message is `‘T X::m’ is private within this context`; skip C TUs, anonymous-union members and uses inside the class's own methods; GCC 8 reports unused-but-set for variables used only in a discarded `if constexpr` branch (false positives); removals cascade (wrapper → macro → next wrapper), so rerun until the reference count is empty.
- Source: memory:compiler-census-field-rename

### P10 — no source edits during a build
- Rule: While a build runs on a worktree, nobody edits, checks out or patches its sources: check `ps` for a running build on that worktree first, and stage a mid-build decision as a patch file to apply after the `installed` line.
- Applies at: Builds
- Case (2026-10-17, CBRD-27583): a peer reversed decision D-27 while build 26 was compiling; `system_parameter.c` was restored at 01:11:28 but its three objects had compiled at 01:11:08 from the reverted text. The install had `plus_as_concat` out of the plan key: 28 extra `_15_host_variable` failures and 4 `qdata_assert_arith_planned` cores the committed source would not produce, and the run was repeated. Also: keep the Bash tool's cwd out of smoke DB dirs (run scripts in a subshell), since removing the current directory is refused.
- Source: memory:no-source-edits-during-delegated-build

### P11 — one build per worktree at a time
- Rule: Two builds of one worktree (optdebug and release) run one after the other, never at once: both rebuild the JDBC jar inside the `cubrid-jdbc` submodule directory, and a build that copies it mid-rewrite into `build_preset_<mode>/pl_engine/lib` fails `pl_server:compileJava` with `package cubrid.sql does not exist`.
- Applies at: Builds
- Case (2026-10-29, CBRD-27679): a worker ran `just incr optdebug` and `just incr release` on one worktree in parallel after a JDBC change; the optdebug tree copied a 1203-byte jar written while the release build was rebuilding it, and `pl_server:compileJava` failed on every `cubrid.sql`/`cubrid.jdbc` import. The release build passed, and the optdebug build alone passed afterwards. The first fresh builds of the same tree had run in parallel without failing, because the jar was only built once.
- Case (2026-10-30, CBRD-27819 #568): the lead's gate workflow started the optdebug and release builds of one worktree as parallel agents; the rule was read before either build reached the JDBC step and the workflow was relaunched with release chained after optdebug.
- Case (2026-11-02, CBRD-27679 review round): the lead's gate workflow again started the two builds as parallel lanes; release failed at `pl_server:compileJava` (`package cubrid.sql does not exist`) while optdebug ran, and passed when rerun after it. The next workflow put both builds in one lane, release after optdebug.
- Case (2026-12-12, #710): the rule holds for `just unit-build` too: ws-710 started the release unit build while the optdebug unit build of the same worktree was still running, then an incremental optdebug unit build while release was linking; the optdebug one failed at `pl_server:compileJava` (`cannot find symbol CUBRIDCommandType`, `CUBRIDDriver`) and passed when rerun alone.

### P12 — a CMakeLists change gets a real target build
- Rule: When a commit changes a `CMakeLists.txt`, build one real target of the changed list in the optdebug tree (`ninja -C <ws>/build_preset_optdebug -j 32 cubridsa`) before the full build, because `-fsyntax-only` on the changed TUs never sees the source lists; a `.i` file that another TU includes goes into `*_HEADERS` (beside `like_match_lockstep.i`), never `*_SOURCES`, which compiles it as its own TU.
- Applies at: Smoke before the build
- Case (2026-10-30, CBRD-27819 #568): `numeric_shortest_decimal.i` (included by `numeric_opfunc.c`) was added to `QUERY_SOURCES` of cubrid/sa/cs; the syntax-only compiles of `numeric_opfunc.c` were clean, and the delegated release build failed with `'uint64_t' does not name a type` at the `.i` compiled alone. Moved to `QUERY_HEADERS`; `ninja … cubridsa` then built 377/377.

### P13 — a 3rdparty download outage is bridged from another worktree
- Rule: When a fresh build fails with `downloading 'https://github.com/CUBRID/3rdparty/...' failed` (HTTP 504), copy `build_preset_<mode>/3rdparty/Download/<pkg>/<tarball>` from another worktree's tree with `cp -f` (the failed download leaves an empty file, which `cp -n` keeps), check each tarball's sha256 against the `expected:` hash in the build log, and rerun the build.
- Applies at: Builds
- Case (2026-11-09, PR 8431 review): two `just build optdebug` runs of a fresh worktree failed on GitHub 504 for `tbb/v2021.11.0.tar.gz` and `rapidjson/v1.1.0-250205.tar.gz`; the first copy with `cp -n` kept the empty files (sha256 `e3b0c442...`), `cp -f` from `develop/build_preset_optdebug/3rdparty/Download` matched all eight hashes, and the third build installed.

### P14 — a copied install runs the original prefix's libraries
- Rule: A copy of an install directory runs the libraries of the prefix it was built for: `cub_server`, `csql` and `libcubrid.so` carry `RPATH: <prefix>/lib`, which wins over `LD_LIBRARY_PATH` while that directory exists, so two builds are compared from two prefixes each built in place, or by copying one build's `lib/` and `bin/` into the prefix before its run, and each side is identified in the log by a symbol only it has (`strings <prefix>/lib/libcubrid.so.11.5 | grep -c '^<function>'`).
- Applies at: Builds, measurements that compare two builds
- Case (2026-11-19/20, CBRD-28032): the release install of the branch was copied to `CUBRID-CBRD-28032-ordered` before a variant was built into the original prefix, and both were timed "interleaved" with `CUBRID` and `LD_LIBRARY_PATH` pointing at each directory. Both servers loaded the variant's `libcubrid.so` from the original prefix (`readelf -d bin/cub_server`: `RPATH [/home/cubrid/release/CUBRID-CBRD-28032/lib]`), the comparison came out equal, and the user withdrew the variant on it. Found a day later from a counter that was 620,000 on "both" builds and 1,320,000 on the branch built in place, and from gdb showing the other build's function in the "copy". Remeasured by copying each build's `lib/` and `bin/` into the prefix before its runs.

### P15 — builds use the PR CI compiler
- Rule: `just configure|build|incr|rebuild` build as upstream PR CI does — devtoolset-8 `gcc (GCC) 8.3.1 20190311 (Red Hat 8.3.1-3)`, binutils `2.30-55.el6.2` and flex 2.5.35 of the `cubridci/cubridci:develop` image, compiling and linking against the image's CentOS 6 glibc 2.12, kernel, ncurses and libelf headers as a `--sysroot`, with `build.sh`'s `-DSUPPORT_XA=true` — all el6 RPMs pinned in `tools/ci-gcc/devtoolset8.nix` (GC root `.git_ignored_dir/ci-gcc`) and set by `tools/ci-gcc/env.sh`: CMake gets the store path with the `ccache` launcher, and the ccache wrappers on PATH hand bare `gcc`/`cc` (the 3rdparty builds) to the sysroot wrappers; a tree configured with another compiler is removed and configured fresh once (one full build). A build binds `memcpy@GLIBC_2.2.5` and nothing above `GLIBC_2.12` (`objdump -T lib/libcubrid.so.11.5`), `strings -a lib/libcubrid.so.11.5 | grep '^GCC: '` shows 8.3.1 plus el6's 4.4.7 as a CI archive does, and only bison (host 3.0.4, CI 3.0.5) still differs. (P15)
- Applies at: Builds
- Case (2026-11-29): the user asked for local builds with the compiler of PR CI. SKILL.md said the host's GCC 8.5.0 was the CI compiler, but gha-ci.yml's build job runs in `cubridci/cubridci:develop` (CentOS 6.10, `/opt/rh/devtoolset-8`, GCC 8.3.1 20190311, glibc 2.12); the Rocky 8.10 `test_rl8.10` image with GCC 8.5.0 only runs the tests. nixpkgs never had this Red Hat build (its gcc8 are FSF 8.3.0/8.4.0/8.5.0), so the el6 RPMs from vault.centos.org are pinned and patchelf'd (cc1/cc1plus/lto1 need el6 `libgmp.so.3`/`libmpfr.so.1`); the RPM's `bin/ld` is a copy of gold, while the image's alternatives point `ld` at `ld.bfd`. The 3rdparty autoconf/make builds read `CC`/PATH, not CMake's cache, so without the PATH and `CC` they stay on 8.5.0. A first version compared `CMAKE_CXX_COMPILER:FILEPATH=`, but a compiler passed by `-D` without a type is stored as `:STRING`, so every `just incr` removed the tree and recompiled 1533 objects on a no-op.
- Case (2026-11-30): a compiler A/B on TPC-H found a local 8.3.1 build and the CI archive of one source (`8d8d353f99`) still 95,372 bytes apart over 512 functions of libcubrid, with `expr_batch_run` 299 instruction lines apart and q13 5% more CPU on a perf node. The host glibc 2.28 headers and libraries bound `memcpy@GLIBC_2.14` (the AVX-512 evex copy) where CI binds `memcpy@GLIBC_2.2.5` (SSE2), and the presets leave `SUPPORT_XA` off while `build.sh` defaults it on, so CCI_XA's dblink 2PC code was missing. With the image's el6 RPMs as a sysroot, flex 2.5.35 and `-DSUPPORT_XA=true`, the glibc symbol versions match the archive exactly, libcubrid is 4,285 bytes apart over 47 functions (bison's cubload parser and a `__FILE__`-length template), and the hot functions `expr_batch_run`, `expr_batch_agg_sum_rest`, `pgbuf_fix_release`, `eb_raw_kid` disassemble identically. The first sysroot builds stopped at `curses.h` (src/base/porting.c) and `nlist.h` (dynamic_load.h), and gcc's own `libgcc_s.so`/`libstdc++.so` ld scripts name `/lib64/...` absolutely, so the host's libraries were linked until they were rewritten to `=/lib64/...`.
