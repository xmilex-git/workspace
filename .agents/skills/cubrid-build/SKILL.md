---
name: cubrid-build
description: CUBRID build and install workflow using the portable justfile (optdebug and release presets, incremental builds, dedicated install prefixes, build fingerprints, gate checklist). The CUBRID source directory is passed explicitly via WORKSPACE (the justfile lives in this standalone tooling repo, not inside the checkout). Use when building, compiling, installing, or syntax-checking CUBRID source code in any CUBRID worktree or source directory.
---

# CUBRID build and install

The `justfile` of this repository builds a target checkout through its `CMakePresets.json` and installs each mode into its own directory. `(P<n>)` points to the build in `PITFALLS.md`.

## Terms

- **optdebug**: optimized with asserts on. `just build debug` gives this mode. The "debug" slot of CI is this build.
- **release**: `RelWithDebInfo`, asserts compiled out. `er_log_debug` does nothing.
- **install**: the directory of a build (`bin/`, `lib/`, `conf/`, `jdbc/`).
- **incremental build** (`just incr`): ninja on a configured tree, installed to the prefix of that tree. It copies no locale and does not apply the campaign conf.
- **fingerprint**: `sha256sum <install>/lib/libcubrid.so.11.5`, and `libcubridsa.so` for SA work.
- **campaign conf**: the `cubrid.conf` of the repository root (`double_write_buffer_size=0`, `parallelism=24`, `log_buffer_size=256M`), applied by `just conf`.

## Commands

Run `just` from the root of this repository. `WORKSPACE` names the checkout; there is no default.

```bash
INSTALL_PREFIX=~/optdebug/CUBRID-<ticket> WORKSPACE=~/dev/cubrid just build optdebug   # configure + build + install + locale + conf
INSTALL_PREFIX=~/release/CUBRID-<ticket>  WORKSPACE=~/dev/cubrid just build release
INSTALL_PREFIX=<dir> WORKSPACE=<src> just build <mode> <version-label>                  # explicit version label
WORKSPACE=~/dev/cubrid just incr optdebug      # incremental: ninja + install into the tree's configured prefix
INSTALL_PREFIX=<dir> WORKSPACE=<src> just rebuild <mode>   # wipe build_preset_<mode> first
WORKSPACE=<src> just configure <mode>          # configure only (sets the tree's prefix)
CUBRID=<install> just conf                     # copy the campaign conf into the install
just install-locale <install>                  # copy the prebuilt locale files (build/rebuild do it)
just install-copy <src> <dst>                  # a copy that runs its own libraries
```

## Rules for a build

- **Run each build yourself** as `tools/heavy/heavy build <command>` with `run_in_background`. Send its output to a log under `.git_ignored_dir/scratch/`.
- **Give `INSTALL_PREFIX` a directory of its own** for each ticket or candidate, for every `just build` and `just rebuild`. Only `just incr` can run without it. `~/CUBRID` is a real directory with live databases of other sessions: never point it elsewhere. (P2)
- **A gate needs both modes**: optdebug for asserts and fault injection, release for large data and performance. Never put a large database on optdebug. (P1)
- **The build is complete** when the last line of the log is `installed <mode> (<ws>) -> <prefix>` (or `installed (incremental) …`). Read `tail -3`, not the full log. Record the prefix, that line and the fingerprint. (P3)
- **Tell two builds apart by the fingerprint**, never by `bin/cub_server` (a launcher) or the version string (`just incr` does not change `version.h`). (P3)
- **After each build, read the conf of the install**: `cubrid_port_id`, `parallelism`, `data_buffer_size`, `stored_procedure`, `max_plan_cache_entries`. Every build installs the template again; only `build` then applies the campaign conf. Restore the conf of a gate install to its reference state. (P6)
- **One build at a time in one worktree**, also optdebug and release, normal and unit. The recipes take a lock for this; a `ninja` or `cmake` by hand does not. (P11)
- **While a build runs on a worktree, change none of its sources.** Look with `ps` before you edit, checkout or patch. Keep a decision as a patch file until the `installed` line is there. (P10)
- **Do not build an install that a measurement or comparison uses.**
- When several sessions share an install, build each new candidate into its own directory, and keep the old one until their runs end.
- Gate, CTP and performance installs come only from these recipes, never from `cmake --build` by hand. Unit tests have a tree and install of their own (`cubrid-unit-test`): a `UNIT_TEST*` option never goes into `build_preset_<mode>`.

**The compiler is that of the PR CI** (gcc 8.3.1 with an el6 sysroot, from `tools/ci-gcc/`). (P15)

- A tree of another compiler is removed and configured again one time.
- To check a build: `objdump -T lib/libcubrid.so.11.5` shows nothing above `GLIBC_2.12`, and `strings -a lib/libcubrid.so.11.5 | grep '^GCC: '` shows 8.3.1 and 4.4.7.
- The host needs `cmake` 3.21 or newer, `ninja`, `ccache` and `nix-build`.

**Submodules**

- An install without `jdbc/cubrid_jdbc.jar` is refused by the build and by CTP. The first build initializes the submodules (network).
- Give a new worktree its submodules only through `just _submodules`, `build` or `unit-build`. Never use `git submodule update --reference <another worktree>` without `--dissociate`: the submodule breaks when that worktree goes. (P17)
- Two worktrees that you compare have the same `git submodule status`: `cubrid-cci` and `cubrid-jdbc` at the recorded commits, `cubridmanager` in the same state. A link error in `cm_admin` or `cub_manager` (`cannot find -lcubridcs`) is a defect of the change. Never avoid it with `git submodule deinit`. (P16)

**DBLink DML** needs XA. The recipes build it in since 2026-11-30. Before a DBLink check on an older install, run `nm -D lib/libcascci.so | grep cci_xa_prepare`. If it prints nothing, build the install again. (P5)

**A 3rdparty download fails** (`downloading 'https://github.com/CUBRID/3rdparty/...' failed`): copy `build_preset_<mode>/3rdparty/Download/<pkg>/<tarball>` from another worktree with `cp -f`. Compare the sha256 with the `expected:` hash of the log, and build again. (P13)

## Copies of an install

Make a copy only with `just install-copy <src> <dst>`, never with `cp -a`. The binaries carry `DT_RPATH=<original>/lib`, which wins over `LD_LIBRARY_PATH`. A bare copy therefore runs the libraries that the original has now. (P4, P14)

- Before a comparison, read `readelf -d <copy>/bin/csql | grep RPATH`. Name each side in the log by a symbol that only it has: `strings <prefix>/lib/libcubrid.so.11.5 | grep -c '^<function>'`.
- In a namespace job, a bind mount of the copy's `lib` over the RPATH directory also works. In a CTP container a copy is correct.
- A CI tarball has `RPATH=/home/CUBRID/lib`. Run it with `LD_LIBRARY_PATH=<inst>/lib` and confirm with `ldd`.

## Before the build: fast checks

- **A change of comments only gets no build.** Check that only added lines of the PR changed, that the code without comments is identical, and that the CI formatters (`indent -l120 -lc120 -st`, astyle) change nothing. (P7)
- **Compile each changed TU two times** (P8):
  - optdebug: the command of `build_preset_optdebug/compile_commands.json` with ` -fsyntax-only -fmax-errors=0`.
  - release: the command of `build_preset_release/compile_commands.json` with `-o /dev/null`. Only the optimizer finds `-Werror=maybe-uninitialized`.
  - When you add a check to a long function, read the lines above it: each variable that it reads must have a value there.
- **After a change of a `CMakeLists.txt`**, build one real target of the changed list: `ninja -C <ws>/build_preset_optdebug -j 32 cubridsa`. Put a `.i` file that another TU includes into `*_HEADERS`, never `*_SOURCES`. (P12)
- **To find each reader of a field, let the compiler search** (P9):
  1. Rename the field in the header (`<field>_CENSUS_<tag>`). Compile the syntax of every TU (`xargs -P`).
  2. Collect the `has no member named` errors with the struct name and the `in expansion of macro` notes.
  3. Undo the rename and check the tree hash.
  - For unused members, use `private: … public:` around the declarations. For unused static functions, compile with `-O0 -c -o /dev/null` and compare the `-Wunused` warnings with develop.

## Gate checklist

- [ ] optdebug and release builds are green, each in its own `INSTALL_PREFIX` (P1, P2)
- [ ] the failure is captured on the build before the fix, and the same method passes after it
- [ ] a live run on a CS-mode optdebug server: no assert, no crash, no leak in the resource tracker (SA cannot see leaks)
- [ ] memory check: the smoke on optdebug with `use_system_malloc=yes` in the conf of an install copy and `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` (`cubrid-diagnose` P19)
- [ ] no temporary file is left after a normal end, an error and `kill -9`
- [ ] CTP in containers per `ctp-run`: sql + medium on optdebug; shell in the CI
- [ ] the tree is restored, the daemons are stopped, the fingerprint is recorded (P3)
