---
name: cubrid-build
description: CUBRID build and install workflow using the portable justfile (optdebug and release presets, incremental builds, dedicated install prefixes, build fingerprints, gate checklist). The CUBRID source directory is passed explicitly via WORKSPACE (the justfile lives in this standalone tooling repo, not inside the checkout). Use when building, compiling, installing, or syntax-checking CUBRID source code in any CUBRID worktree or source directory.
---

# CUBRID Build & Install

Build and install CUBRID via this repo's portable `justfile`, which drives the target checkout's
tracked `CMakePresets.json` and installs to a versioned, per-mode directory.

## Terms

- **optdebug**: the `optdebug` preset — optimized with asserts on. `just build debug` is remapped to it; plain debug builds are retired. CI's "debug" slot is this build.
- **release**: `RelWithDebInfo`, asserts compiled out; `er_log_debug` is a no-op.
- **install**: the directory a build lands in (`bin/`, `lib/`, `conf/`, `jdbc/`); every CTP run and server runs on one.
- **incremental build** (`just incr`): ninja over an already-configured tree, installing to the prefix the tree was configured with; no locale copy, no conf re-apply, no `~/CUBRID` change.
- **fingerprint**: `sha256sum <install>/lib/libcubrid.so.11.5` (and `libcubridsa.so` for SA work) — the only thing that tells two builds apart.
- **gate**: the verification a change must pass before push or merge; its builds are optdebug and release, both green.
- **lead build**: every build that produces an install runs in the lead's own session through the justfile; nothing is delegated to a worker (user, 2026-11-03).

The lessons behind every `(P<n>)` are in `PITFALLS.md`; a new lesson goes there as a case under its rule, or as a new rule added to both files in one commit.

## Workspace (required)

This tooling repo is **not** a CUBRID checkout, so the build recipes cannot use the current
directory. Pass the CUBRID source directory explicitly via `WORKSPACE` (no cwd default):

```bash
WORKSPACE=/path/to/cubrid just build          # env var
just workspace=/path/to/cubrid build          # just variable
```

Run `just` from **this tooling repo's root** (where the `justfile` and `.claude/locale/` live).
Source-touching recipes — `build`, `configure`, `rebuild`, `incr`, `deploy` — operate on
`$WORKSPACE` and fail fast if it is unset or is not a CUBRID checkout (no `CMakePresets.json`).
`use`, `conf`, and `install-locale` act on an install tree and need no `WORKSPACE`.

## Preconditions (checkable)

- `[ -L ~/CUBRID ] && echo symlink || echo directory` — on this host it prints `directory`: `~/CUBRID` is a real directory holding live `databases/`, `tmp/`, `var/` that other sessions' servers use, so a repoint is impossible and the recipes refuse it (P2).
- `cmake --version` ≥ 3.21, `ninja`, `ccache`, `nix-build` (the compiler comes from nix, P15).
- `ls <WORKSPACE>/cubrid-jdbc/src` exists, or the first build initializes the submodule (needs network once); an install without `jdbc/cubrid_jdbc.jar` is refused by the build and by CTP.
- `nm -D <install>/lib/libcascci.so | grep -c cci_xa_prepare` prints 0 for a plain `just build` — it has no `SUPPORT_XA` (P5).

## Build modes and where they install

- A gate needs both: optdebug (assert and fault-injection detection, small smoke) and release (large data and performance measurement — a large database never goes on optdebug). (P1)
- Each mode installs to its own dir, `~/<mode>/CUBRID-<version>` by default (`CUBRID_VERSION`, default `11.5.develop`), so optdebug and release never clobber each other.
- Every `just build|rebuild` passes `INSTALL_PREFIX=<dedicated dir>` (a per-ticket or per-candidate path, never the shared default install), and `just incr` is the only recipe that may run without it. (P2)
- Two builds are told apart by `sha256sum lib/libcubrid.so.11.5` (and `libcubridsa.so` for SA runs), never by `bin/cub_server` (a launcher) or by the version string (`just incr` never regenerates `version.h`, so `cubrid_rel` keeps the last configure's hash); a build report carries the fingerprint and the build log's `installed … -> <prefix>` line. (P3)

## Commands

```bash
INSTALL_PREFIX=~/optdebug/CUBRID-<ticket> WORKSPACE=~/dev/cubrid just build optdebug   # configure + build + install + locale + conf
INSTALL_PREFIX=~/release/CUBRID-<ticket>  WORKSPACE=~/dev/cubrid just build release
INSTALL_PREFIX=<dir> WORKSPACE=<src> just build <mode> <version-label>                  # explicit version label
WORKSPACE=~/dev/cubrid just incr optdebug      # incremental: ninja + install into the tree's configured prefix
WORKSPACE=~/dev/cubrid just incr release
INSTALL_PREFIX=<dir> WORKSPACE=<src> just rebuild <mode>   # wipe build_preset_<mode> first
WORKSPACE=<src> just configure <mode>          # configure only (sets the tree's prefix)
CUBRID=<install> just conf                     # copy the repo-root campaign cubrid.conf into the install
just install-locale <install>                  # copy the prebuilt locale files (build/rebuild do it)
```

- every build reinstalls `conf/cubrid.conf` from the source template; `build` then re-applies `just conf` (the campaign conf: `double_write_buffer_size=0`, `parallelism=24`, `log_buffer_size=256M`), `rebuild` and `incr` do **not** — after any build, read `cubrid_port_id`, `parallelism`, `data_buffer_size`, `stored_procedure` and `max_plan_cache_entries` in the install's conf before using it, and restore a gate install's conf to the reference state. (P6)
- `just incr` reconfigures once when the tree lacks JDBC targets (a tree configured while `cubrid-jdbc/src` was missing).
- A DBLink DML check needs `cmake --preset optdebug -DCMAKE_INSTALL_PREFIX=<prefix> -DSUPPORT_XA=true` before `just build optdebug` (or a gha-ci archive build, which has XA), verified with `nm -D lib/libcascci.so | grep cci_xa_prepare`; a plain `just build` fails every remote-DML case with "N rows affected" and an unchanged remote; `just rebuild` wipes the build tree and with it the cached `-DSUPPORT_XA=true`, so configure again before it, for every build type the check runs on. (P5)
- Gate, CTP and perf installs come only from the recipes above, never from a hand-run `cmake --build`. Unit tests (allowed since 2026-12-10, AGENTS.md) get a build tree and install of their own (`cmake --preset <mode> -B build_unit_<mode> -DUNIT_TEST_<MODULE>=ON -DCMAKE_INSTALL_PREFIX=<scratch install>`, then `ctest --test-dir build_unit_<mode> --no-tests=error`): any `UNIT_TEST*` option compiles `CUBRID_UNIT_TEST_ENABLED` hooks into every engine library and stays in the cache, so it never goes into `build_preset_<mode>`; `just ctest` reads `build_preset_<mode>` and is not used for them. The unit build, its runs and the selective run go through `just unit-build` / `unit-test` / `unit-map` / `unit-select` (the `cubrid-unit-test` skill).

## Copies of an install

A copy of an install is made only with `just install-copy <src> <dst>`, never a bare `cp -a`: CUBRID binaries carry `DT_RPATH=<original>/lib`, which wins over `LD_LIBRARY_PATH`, so a `cp -a` copy runs whatever the original prefix holds when the copy runs, not what it held when it was copied ("probe it before the original is rebuilt" does not hold for a copy a harness keeps); the recipe sets RPATH `<dst>/lib` on every ELF (`patchelf --remove-rpath && patchelf --force-rpath --set-rpath`) and fails unless `ldd <dst>/bin/cub_server` lists `<dst>/lib`, a harness that keeps one copy per build calls it, and `readelf -d <copy>/bin/csql | grep RPATH` is read before any "base = …" comparison; inside a job namespace a bind mount of the copy's `lib` over the RPATH dir also works. (P4) Inside CTP containers a copy is fine (the original path does not exist there). CI tarballs carry `RPATH=/home/CUBRID/lib`: run them with `LD_LIBRARY_PATH=<inst>/lib` and confirm with `ldd`. With several sessions sharing one install, each new candidate is built into its own directory and the old one is left until their runs end.

## Smoke before the build

- A comment-only change gets no build: verify that only PR-added lines changed, that the code is identical with comments stripped, and that the CI formatters (`indent -l120 -lc120 -st`, astyle with the codestyle.sh options) leave it unchanged. (P7)
- For every changed TU, run the optdebug compile command from `build_preset_optdebug/compile_commands.json` with ` -fsyntax-only -fmax-errors=0` and the release command from `build_preset_release/compile_commands.json` with `-o /dev/null` (a real `-c` compile, not syntax-only), because `-Werror=maybe-uninitialized` needs the optimizer and only the release flags carry it; and when inserting a check into a long function, read the lines above it to confirm every variable it reads is assigned there. (P8)
- When a commit changes a `CMakeLists.txt`, build one real target of the changed list in the optdebug tree (`ninja -C <ws>/build_preset_optdebug -j 32 cubridsa`) before the full build, because `-fsyntax-only` on the changed TUs never sees the source lists; a `.i` file that another TU includes goes into `*_HEADERS` (beside `like_match_lockstep.i`), never `*_SOURCES`, which compiles it as its own TU. (P12)
- When a fresh build fails with `downloading 'https://github.com/CUBRID/3rdparty/...' failed` (HTTP 504), copy `build_preset_<mode>/3rdparty/Download/<pkg>/<tarball>` from another worktree's tree with `cp -f` (the failed download leaves an empty file, which `cp -n` keeps), check each tarball's sha256 against the `expected:` hash in the build log, and rerun the build. (P13)
- To find every reader of a field, rename it in the header (`<field>_CENSUS_<tag>`), syntax-compile every TU of the tree (`xargs -P`, ~1200 TUs in about a minute), parse the `has no member named` errors with their struct name and `in expansion of macro` notes into a sites table, then undo the rename and check the tree hash — a grep census misses sites. (P9) For an unused-member census wrap declarations as `private: … public:` instead (the access error keeps the expression's type, so nested accesses still report); `-fsyntax-only` reports no unused static functions in C++ — compile with `-O0 -c -o /dev/null` and diff the `-Wunused` warnings against develop's same TUs.

## Builds

- `just configure|build|incr|rebuild` build as upstream PR CI does — devtoolset-8 `gcc (GCC) 8.3.1 20190311 (Red Hat 8.3.1-3)`, binutils `2.30-55.el6.2` and flex 2.5.35 of the `cubridci/cubridci:develop` image, compiling and linking against the image's CentOS 6 glibc 2.12, kernel, ncurses and libelf headers as a `--sysroot`, with `build.sh`'s `-DSUPPORT_XA=true` — all el6 RPMs pinned in `tools/ci-gcc/devtoolset8.nix` (GC root `.git_ignored_dir/ci-gcc`) and set by `tools/ci-gcc/env.sh`: CMake gets the store path with the `ccache` launcher, and the ccache wrappers on PATH hand bare `gcc`/`cc` (the 3rdparty builds) to the sysroot wrappers; a tree configured with another compiler is removed and configured fresh once (one full build). A build binds `memcpy@GLIBC_2.2.5` and nothing above `GLIBC_2.12` (`objdump -T lib/libcubrid.so.11.5`), `strings -a lib/libcubrid.so.11.5 | grep '^GCC: '` shows 8.3.1 plus el6's 4.4.7 as a CI archive does, and only bison (host 3.0.4, CI 3.0.5) still differs. (P15)

The lead runs every build that produces an install (`just build|rebuild|incr`, optdebug and release) itself, output redirected to a log under `.git_ignored_dir/scratch/`: `just incr` in the foreground, a fresh `just build|rebuild` with `run_in_background` (the harness re-invokes the lead on exit; independent work continues meanwhile).

The completion marker of a build is the log's last line `installed <mode> (<ws>) -> <prefix>` (incremental: `installed (incremental) …`); read `tail -3` of the log, never the whole log. The build record is the prefix, the marker line and the fingerprint (P3).

- While a build runs on a worktree, nobody edits, checks out or patches its sources: check `ps` for a running build on that worktree first, and stage a mid-build decision as a patch file to apply after the `installed` line. (P10)
- Two worktrees whose builds are compared (a base and a head, an A/B) have the same `git submodule status` before they build — `cubrid-cci` and `cubrid-jdbc` at the recorded commits (no leading `+`, `git submodule update cubrid-cci cubrid-jdbc`) and `cubridmanager` in the same state in both: the install's `jdbc/cubrid_jdbc.jar` and CCI come from the checkout, not from the engine commit. CI initializes every submodule and builds `cm_admin` and `cub_manager`, so a link error there with `cubridmanager` initialized (`cannot find -lcubridcs`) is the change breaking a binary CI builds, never avoided by `git submodule deinit`; a change that removes or renames an engine library or its link line builds once with `cubridmanager` initialized (`git submodule update --init cubridmanager`) before its gate. (P16)
- A new worktree gets its submodules only through `just _submodules` (or the `build` / `unit-build` that call it), never with `git submodule update --reference <another worktree>`; when a reference is needed, add `--dissociate`: a reference leaves the other worktree's object directory in the submodule's `objects/info/alternates`, and the submodule breaks (`fatal: bad object HEAD`, `unable to normalize alternate object path`) when that worktree is removed. (P17)
- Two builds of one worktree (optdebug and release, normal or unit trees) run one after the other, never at once: both rebuild the JDBC jar inside the `cubrid-jdbc` submodule directory, and a build that copies it mid-rewrite into `build_<preset|unit>_<mode>/pl_engine/lib` fails `pl_server:compileJava` with `package cubrid.sql does not exist`; two fresh `just build`s of a new worktree also race in `_submodules` (`fatal: Unable to find current revision in submodule path 'cubrid-cci'`). (P11)

## Gate checklist (what a change must pass)

- [ ] optdebug and release builds green, each in its own `INSTALL_PREFIX` (P1, P2)
- [ ] fail-before-fix captured on the pre-fix build, then PASS by the same method on the fix build
- [ ] live run on a CS-mode optdebug server: no assert, no crash, no resource-tracker leak (SA `csql -S` cannot see leaks)
- [ ] memory check: the smoke rerun on optdebug with `use_system_malloc=yes` (install copy's conf) and `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`, no new crash, abort or result diff (`cubrid-diagnose` P19)
- [ ] orphan-zero: no temp files left after normal exit, abnormal exit and `kill -9`
- [ ] containerized CTP per the `ctp-run` skill (sql + medium locally on optdebug; shell on upstream CI)
- [ ] tree restored (submodules and untracked result dirs untouched), daemons stopped, fingerprint recorded in the proof (P3)

## Important

- `just --list` shows all recipes; read a failed build's error output before changing anything.
- Builds never run while a measurement or parity run uses the same install — a rebuild in place swaps the libraries under a running comparison (P4) and resets its conf (P6).
- A copy of an install directory runs the libraries of the prefix it was built for: `cub_server`, `csql` and `libcubrid.so` carry `RPATH: <prefix>/lib`, which wins over `LD_LIBRARY_PATH` while that directory exists, so two builds are compared from two prefixes each built in place, or by copying one build's `lib/` and `bin/` into the prefix before its run, and each side is identified in the log by a symbol only it has (`strings <prefix>/lib/libcubrid.so.11.5 | grep -c '^<function>'`). (P14)
