# CUBRID build/deploy — self-contained & portable (parallel-test campaign).
#
# Drives a CUBRID checkout's TRACKED CMakePresets.json (presets: debug | release | profile).
# Replicates ~/bin/build_cubrid.sh + set_cubrid_ver.sh INSTALL-PATH behavior:
#   - installs to a per-mode versioned dir   ~/<mode>/CUBRID-<version>
#   - repoints the ~/CUBRID symlink to it     (so $CUBRID reflects the active build)
#   - debug and release live in SEPARATE dirs; switch the active one with `just use <mode>`
#     (or by building it) — no clobbering between modes.
#   NOTE: mode "debug" is remapped to the optdebug preset — plain debug builds are retired.
# The prebuilt locale files (this repo's .claude/locale/) are copied into EVERY build — the
# all-locales lib is needed for CTP execution and rebuilding it via make_locale is slow.
# No machine-local scripts (~/bin/*.sh) or CMakeUserPresets.json required.
# Compiler: upstream PR CI's devtoolset-8 GCC 8.3.1, pinned in tools/ci-gcc/devtoolset8.nix and set by tools/ci-gcc/env.sh.
# The cubrid-cci and cubrid-jdbc submodules auto-init on first build (needs network for the initial clone).
#
# WORKSPACE (the CUBRID source dir) is REQUIRED — this justfile lives in the standalone
# tooling repo, NOT inside a CUBRID checkout, so there is NO cwd default. Pass it explicitly:
#   WORKSPACE=/path/to/cubrid just build           (env var)
#   just workspace=/path/to/cubrid build           (just variable)
# Source-touching recipes (build/configure/rebuild/ctest/deploy) operate on $WORKSPACE.
# CTP runs live on the NVMe home disk: /home/<user>/ctp-run-out/<tooling-repo>/; cores stay on the HDD (/bench/hdd/core/ctp/<run>/).
# Each run prunes its shard working copies when it ends; `just ctp-prune` deletes old runs.
# Run `just` from THIS repo's root (so it finds this justfile and the bundled locale files).
#
# Usage:
#   WORKSPACE=<src> just build [debug|release] [version]   build + install to ~/<mode>/CUBRID-<version>, repoint ~/CUBRID
#   INSTALL_PREFIX=<dir> WORKSPACE=<src> just build [mode] [ver]   install to <dir> instead; ~/CUBRID symlink is NOT repointed
#                                                          (for isolated builds while another session uses ~/CUBRID)
#   WORKSPACE=<src> just debug | just release              aliases (default version)
#   just use   [debug|release] [version]                   only repoint ~/CUBRID to an already-installed dir
#   WORKSPACE=<src> just rebuild [mode] [version]          fresh configure + build + install + repoint
#   just conf                                              copy repo-root cubrid.conf -> $CUBRID/conf/cubrid.conf
#   just install-locale [dest]                             copy prebuilt locale files (lib+bin); auto-run by build/rebuild
#   WORKSPACE=<src> just deploy [mode] [version]           stop server (if any) -> build -> conf
#   WORKSPACE=<src> just ctest [mode]                      ctest against the build tree
#   just ctp <suite> [DIRS...]                             run a CTP suite (sql|medium|shell|shell_perf|ha_shell|ha_repl) in podman
#   just ctp-rerun <CI URL>                                re-run locally exactly what failed in CI
#
# Campaign: debug install for D1/D2/D3, release install for D4 — switch via `just use <mode>`.

set shell := ["bash", "-cu"]

# REQUIRED CUBRID source checkout. No cwd default (see header). Override per-invocation
# with `WORKSPACE=/path just <recipe>` or `just workspace=/path <recipe>`.
workspace := env_var_or_default("WORKSPACE", "")

jobs := env_var_or_default("JOBS", num_cpus())
ver  := env_var_or_default("CUBRID_VERSION", "11.5.develop")

# Default: list recipes.
default:
    @just --list

# Ensure build-critical git submodules are present (cubrid-cci, cubrid-jdbc, cubridmanager). Inits on first build.
_submodules:
    #!/usr/bin/env bash
    set -eu
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir (e.g. 'WORKSPACE=/path/to/cubrid just build' or 'just workspace=/path/to/cubrid build')." >&2; exit 1; }
    [ -f "$ws/CMakePresets.json" ] || { echo "ERROR: '$ws' is not a CUBRID source checkout (no CMakePresets.json)." >&2; exit 1; }
    [ -f "$ws/cubrid-cci/CMakeLists.txt" ] || git -C "$ws" submodule update --init cubrid-cci
    # CMake builds the JDBC driver only `if(EXISTS cubrid-jdbc/src)`: a fresh worktree without the
    # submodule silently installs no jdbc/ jar, and CTP's console then dies on cubrid.sql.CUBRIDOID.
    [ -d "$ws/cubrid-jdbc/src" ] || git -C "$ws" submodule update --init cubrid-jdbc
    # CMake builds cub_manager and cm_admin only `if(EXISTS cubridmanager/server/CMakeLists.txt)`, and CI
    # initializes every submodule: without it a local gate skips binaries CI links (cubrid-build P16).
    [ -f "$ws/cubridmanager/server/CMakeLists.txt" ] || git -C "$ws" submodule update --init cubridmanager

# Configure a preset's build tree with install prefix = ~/<mode>/CUBRID-<version>.
configure mode="debug" version=ver: _submodules
    #!/usr/bin/env bash
    set -eu
    mode="{{mode}}"; if [ "$mode" = debug ]; then mode=optdebug; fi
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir." >&2; exit 1; }
    [ -f "$ws/CMakePresets.json" ] || { echo "ERROR: '$ws' is not a CUBRID source checkout (no CMakePresets.json)." >&2; exit 1; }
    . "{{justfile_directory()}}/tools/ci-gcc/env.sh"
    ci_gcc_drop_stale_tree "$ws/build_preset_$mode"
    ( cd "$ws" && cmake --preset $mode $CI_GCC_CMAKE_ARGS -DCMAKE_INSTALL_PREFIX="${INSTALL_PREFIX:-$HOME/$mode/CUBRID-{{version}}}" )

# Build + install to ~/<mode>/CUBRID-<version>, copy locale files, then repoint ~/CUBRID -> there
# (mirrors build_cubrid.sh + set_cubrid_ver.sh install-path + locale behavior).
build mode="debug" version=ver: _submodules
    #!/usr/bin/env bash
    set -eu
    mode="{{mode}}"; if [ "$mode" = debug ]; then mode=optdebug; fi
    [ -n "${HOME:-}" ] || { echo "ERROR: \$HOME not set." >&2; exit 1; }
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir." >&2; exit 1; }
    [ -f "$ws/CMakePresets.json" ] || { echo "ERROR: '$ws' is not a CUBRID source checkout (no CMakePresets.json)." >&2; exit 1; }
    dest="${INSTALL_PREFIX:-$HOME/$mode/CUBRID-{{version}}}"
    echo "install dest: $dest${INSTALL_PREFIX:+  (INSTALL_PREFIX override — ~/CUBRID untouched)}"
    if [ -z "${INSTALL_PREFIX:-}" ]; then
        if [ -d "$HOME/CUBRID" ] && [ ! -L "$HOME/CUBRID" ]; then
            echo "ERROR: ~/CUBRID is a real directory (live databases/tmp/var of other sessions), not a symlink — it cannot be repointed. Pass INSTALL_PREFIX=<dedicated dir> (cubrid-build skill P2)." >&2; exit 1
        fi
    fi
    . "{{justfile_directory()}}/tools/ci-gcc/env.sh"
    ci_gcc_drop_stale_tree "$ws/build_preset_$mode"
    mkdir -p "$dest"
    eff_jobs="$("{{justfile_directory()}}/tools/load-jobs" build "{{jobs}}")"
    ( ws_build_lock "$ws" && cd "$ws" && cmake --preset $mode $CI_GCC_CMAKE_ARGS -DCMAKE_INSTALL_PREFIX="$dest" \
                && cmake --build "build_preset_$mode" -j "$eff_jobs" --target install )
    [ -x "$dest/bin/cubrid" ] || { echo "ERROR: install did not land in $dest (bin/cubrid missing) — stale justfile copy or preset prefix override?" >&2; exit 1; }
    [ -e "$dest/jdbc/cubrid_jdbc.jar" ] || { echo "ERROR: $dest has no jdbc/cubrid_jdbc.jar — CTP sql/medium cannot run on this install." >&2; exit 1; }
    just install-locale "$dest"
    # workspace#157: CMake's install step reinstalls conf/cubrid.conf from the
    # source template on EVERY build, silently reverting whatever was there. The
    # installed conf is a derived file (see `just conf`), so re-derive it here
    # instead of leaving the factory template in place.
    CUBRID="$dest" just conf || echo "WARNING: could not re-apply conf to $dest"
    echo "installed $mode ($ws) -> $dest"
    if [ -n "${INSTALL_PREFIX:-}" ]; then
        echo "INSTALL_PREFIX set — ~/CUBRID symlink left untouched"
    else
        ln -sfn "$dest" "$HOME/CUBRID"
        echo "~/CUBRID -> $(readlink "$HOME/CUBRID")"
    fi

# Incremental build + install into an already-configured preset tree — no locale copy,
# ~/CUBRID symlink untouched. No reconfigure, except once for a tree that lacks the JDBC
# targets (see below). The install prefix is whatever the tree was configured with
# (check: grep CMAKE_INSTALL_PREFIX build_preset_<mode>/CMakeCache.txt).
incr mode="release": _submodules
    #!/usr/bin/env bash
    set -eu
    mode="{{mode}}"; if [ "$mode" = debug ]; then mode=optdebug; fi
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir." >&2; exit 1; }
    [ -f "$ws/build_preset_$mode/CMakeCache.txt" ] || { echo "ERROR: '$ws/build_preset_$mode' is not configured — run 'just configure $mode' (or 'just build') first." >&2; exit 1; }
    dest=$(sed -n 's/^CMAKE_INSTALL_PREFIX:PATH=//p' "$ws/build_preset_$mode/CMakeCache.txt")
    echo "incremental install dest: $dest"
    . "{{justfile_directory()}}/tools/ci-gcc/env.sh"
    ci_gcc_drop_stale_tree "$ws/build_preset_$mode"
    # A tree configured while cubrid-jdbc/src was missing has no JDBC targets
    # (CMakeLists: if(WITH_JDBC AND EXISTS cubrid-jdbc/src)), and rebuilding it never
    # adds them: it keeps installing without jdbc/. _submodules has restored the source,
    # so configure the tree again, with its own prefix, to bring the driver back. The same for the manager
    # server's cub_manager and cm_admin, which a tree configured while cubridmanager was empty lacks.
    targets="$ws/build_preset_$mode/CMakeFiles/TargetDirectories.txt"
    if ! grep -q '/cubrid-jdbc/' "$targets" 2>/dev/null || ! grep -q '/cubridmanager/server/' "$targets" 2>/dev/null; then
        echo "build_preset_$mode has no JDBC or manager server targets (configured without their submodules, or dropped above) — configuring"
        ( cd "$ws" && cmake --preset $mode $CI_GCC_CMAKE_ARGS -DCMAKE_INSTALL_PREFIX="$dest" )
    fi
    eff_jobs="$("{{justfile_directory()}}/tools/load-jobs" build "{{jobs}}")"
    ( ws_build_lock "$ws" && cd "$ws" && cmake --build "build_preset_$mode" -j "$eff_jobs" --target install )
    [ -x "$dest/bin/cubrid" ] || { echo "ERROR: install did not land in $dest (bin/cubrid missing)." >&2; exit 1; }
    [ -e "$dest/jdbc/cubrid_jdbc.jar" ] || { echo "ERROR: $dest has no jdbc/cubrid_jdbc.jar — CTP sql/medium cannot run on this install." >&2; exit 1; }
    echo "installed (incremental) $mode ($ws) -> $dest"

# Convenience aliases (default version).
debug: (build "debug")
release: (build "release")
optdebug: (build "optdebug")

# Only repoint ~/CUBRID to an already-installed versioned dir (set_cubrid_ver.sh equivalent).
# Operates purely on the install tree under $HOME — no CUBRID source needed.
use mode="debug" version=ver:
    #!/usr/bin/env bash
    set -eu
    mode="{{mode}}"; if [ "$mode" = debug ]; then mode=optdebug; fi
    dest="$HOME/$mode/CUBRID-{{version}}"
    [ -d "$dest" ] || { echo "ERROR: not installed: $dest (build it first)" >&2; exit 1; }
    if [ -d "$HOME/CUBRID" ] && [ ! -L "$HOME/CUBRID" ]; then
        echo "ERROR: ~/CUBRID is a real directory (live databases/tmp/var of other sessions), not a symlink — it cannot be repointed. Pass INSTALL_PREFIX=<dedicated dir> (cubrid-build skill P2)." >&2; exit 1
    fi
    ln -sfn "$dest" "$HOME/CUBRID"
    echo "~/CUBRID -> $(readlink "$HOME/CUBRID")"

# Force a fresh configure + build + install (+ locale) + repoint.
rebuild mode="debug" version=ver: _submodules
    #!/usr/bin/env bash
    set -eu
    mode="{{mode}}"; if [ "$mode" = debug ]; then mode=optdebug; fi
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir." >&2; exit 1; }
    [ -f "$ws/CMakePresets.json" ] || { echo "ERROR: '$ws' is not a CUBRID source checkout (no CMakePresets.json)." >&2; exit 1; }
    dest="${INSTALL_PREFIX:-$HOME/$mode/CUBRID-{{version}}}"
    echo "install dest: $dest${INSTALL_PREFIX:+  (INSTALL_PREFIX override — ~/CUBRID untouched)}"
    if [ -z "${INSTALL_PREFIX:-}" ]; then
        if [ -d "$HOME/CUBRID" ] && [ ! -L "$HOME/CUBRID" ]; then
            echo "ERROR: ~/CUBRID is a real directory (live databases/tmp/var of other sessions), not a symlink — it cannot be repointed. Pass INSTALL_PREFIX=<dedicated dir> (cubrid-build skill P2)." >&2; exit 1
        fi
    fi
    . "{{justfile_directory()}}/tools/ci-gcc/env.sh"
    ( cd "$ws" && rm -rf "build_preset_$mode" )
    mkdir -p "$dest"
    eff_jobs="$("{{justfile_directory()}}/tools/load-jobs" build "{{jobs}}")"
    ( ws_build_lock "$ws" && cd "$ws" && cmake --preset $mode $CI_GCC_CMAKE_ARGS -DCMAKE_INSTALL_PREFIX="$dest" \
                && cmake --build "build_preset_$mode" -j "$eff_jobs" --target install )
    [ -x "$dest/bin/cubrid" ] || { echo "ERROR: install did not land in $dest (bin/cubrid missing) — stale justfile copy or preset prefix override?" >&2; exit 1; }
    [ -e "$dest/jdbc/cubrid_jdbc.jar" ] || { echo "ERROR: $dest has no jdbc/cubrid_jdbc.jar — CTP sql/medium cannot run on this install." >&2; exit 1; }
    just install-locale "$dest"
    echo "installed $mode ($ws) -> $dest"
    if [ -n "${INSTALL_PREFIX:-}" ]; then
        echo "INSTALL_PREFIX set — ~/CUBRID symlink left untouched"
    else
        ln -sfn "$dest" "$HOME/CUBRID"
        echo "~/CUBRID -> $(readlink "$HOME/CUBRID")"
    fi

# Copy the prebuilt locale files into an install's lib/ & bin/ (build_cubrid.sh behavior).
# Sourced from THIS repo's .claude/locale/ (resolved absolutely, so cwd does not matter).
# The all-locales lib is needed for CTP execution; shipping it avoids the slow make_locale rebuild.
# Auto-run at the end of `just build` / `just rebuild`. dest defaults to $CUBRID.
install-locale dest=env_var_or_default("CUBRID", ""):
    #!/usr/bin/env bash
    set -eu
    dest="{{dest}}"
    [ -n "$dest" ] || { echo "ERROR: no dest given and \$CUBRID not set." >&2; exit 1; }
    so="{{justfile_directory()}}/.claude/locale/libcubrid_all_locales.so"
    sh="{{justfile_directory()}}/.claude/locale/make_locale.sh"
    if [ -f "$so" ]; then cp -f "$so" "$dest/lib/" && echo "locale: libcubrid_all_locales.so -> $dest/lib/"; else echo "locale: $so missing (skipped)"; fi
    if [ -f "$sh" ]; then cp -f "$sh" "$dest/bin/" && echo "locale: make_locale.sh -> $dest/bin/";          else echo "locale: $sh missing (skipped)"; fi

# A copy of an install that runs its own code (cubrid-build P4): every ELF that carries an RPATH gets <dst>/lib, because a
# plain `cp -a` keeps DT_RPATH=<src>/lib, which wins over LD_LIBRARY_PATH and loads whatever <src> holds at run time.
# Refuses an existing dst; ends with the ldd check and the libcubrid fingerprint (P3).
[doc("Copy an install to DST so that it loads DST/lib (patchelf RPATH), checked with ldd")]
install-copy src dst:
    #!/usr/bin/env bash
    set -eu
    src="{{src}}"; dst="{{dst}}"
    [ -x "$src/bin/cub_server" ] || { echo "ERROR: $src is not an install." >&2; exit 1; }
    [ ! -e "$dst" ] || { echo "ERROR: $dst exists." >&2; exit 1; }
    command -v patchelf > /dev/null || { echo "ERROR: patchelf missing (nix-env -iA nixpkgs.patchelf)." >&2; exit 1; }
    cp -a "$src" "$dst"
    n=0
    while IFS= read -r f; do
        readelf -d "$f" 2> /dev/null | grep -q '(RPATH)' || continue
        patchelf --remove-rpath "$f" && patchelf --force-rpath --set-rpath "$dst/lib" "$f"; n=$((n + 1))
    done < <(find "$dst/bin" "$dst/lib" "$dst/cci/lib" -type f 2> /dev/null)
    lib=$(LD_LIBRARY_PATH= ldd "$dst/bin/cub_server" | awk '$1 ~ /^libcubrid\.so/ {print $3}')
    [ "$lib" = "$dst/lib/libcubrid.so.11.5" ] || { echo "ERROR: $dst/bin/cub_server loads '$lib'." >&2; exit 1; }
    echo "install-copy: $src -> $dst (RPATH set on $n files; cub_server loads $lib; libcubrid sha256 $(sha256sum "$dst/lib/libcubrid.so.11.5" | cut -c1-12))"

# Install a cubrid.conf into $CUBRID/conf/cubrid.conf.
#
# THE CONTRACT (workspace#157): the installed conf is a DERIVED file, never a
# place to hand-edit. Its source is either
#   - the campaign conf at this repo's root (the default), or
#   - a session conf, `CONF=<file>` — which `just port-claim` generates for you
#     with your claimed cubrid_port_id already substituted.
# Hand edits to $CUBRID/conf/cubrid.conf are wiped by the next install (CMake
# reinstalls the source template every build; `just build` re-applies this
# afterwards) — which once silently reverted a worker's port + stored_procedure
# edits and ran the gate on the factory port.
#
# So this warns, loudly but WITHOUT blocking (an unattended worker must not
# stall), whenever it is about to overwrite an installed conf whose contents
# differ from the source — and shows exactly which keys change.
[doc("Install the campaign (or CONF=<file>) cubrid.conf into $CUBRID/conf/")]
conf:
    #!/usr/bin/env bash
    set -eu
    [ -n "${CUBRID:-}" ] || { echo "ERROR: \$CUBRID not set." >&2; exit 1; }
    dest="$CUBRID/conf/cubrid.conf"
    src="${CONF:-{{justfile_directory()}}/cubrid.conf}"
    [ -f "$src" ] || { echo "ERROR: conf source not found: $src" >&2; exit 1; }
    [ -d "$CUBRID/conf" ] || { echo "ERROR: $CUBRID/conf/ not found (build/install first)." >&2; exit 1; }
    if [ -f "$dest" ] && ! cmp -s "$src" "$dest"; then
        echo "WARNING: about to overwrite $dest, whose contents differ from"
        echo "         $src"
        if [ -z "${CONF:-}" ]; then
            echo "         You are getting the CAMPAIGN conf. Is that what you intended?"
            echo "         If this session needs its own parameters, do NOT edit the installed"
            echo "         file: put them in a session conf and pass it, e.g."
            echo "           just port-claim <db> '<effort>'      # generates one with your port"
            echo "           CONF=.git_ignored_dir/conf/<db>.conf just conf"
        fi
        echo "         keys that change:"
        diff <(grep -E '^[[:space:]]*[a-z_]+[[:space:]]*=' "$dest" | tr -d ' ' | sort) \
             <(grep -E '^[[:space:]]*[a-z_]+[[:space:]]*=' "$src"  | tr -d ' ' | sort) \
          | grep -E '^[<>]' | sed 's/^/           /' || true
    fi
    cp -f "$src" "$dest"
    echo "conf: $src -> $dest"

# Full local refresh: stop server (if any) -> build -> conf.
# `cubrid service stop` output is detached to avoid the known pipe-hang under captured shells.
# Forwards WORKSPACE to the nested build (so `just workspace=... deploy` works too).
deploy mode="debug" version=ver:
    -cubrid service stop </dev/null >/dev/null 2>&1
    just workspace="{{workspace}}" build {{mode}} {{version}}
    just conf

# ctest (unit + sql-level) against a build tree inside the CUBRID source dir.
ctest mode="debug":
    #!/usr/bin/env bash
    set -eu
    mode="{{mode}}"; if [ "$mode" = debug ]; then mode=optdebug; fi
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir." >&2; exit 1; }
    cd "$ws"
    ctest --test-dir "build_preset_$mode" --output-on-failure

# ---------------------------------------------------------------------------
# Unit tests — the cubrid-unit-test skill. Any UNIT_TEST* option compiles CUBRID_UNIT_TEST_ENABLED hooks into every
# engine library, so they live in a build tree and install of their own (never build_preset_<mode>):
#   build tree <WORKSPACE>/build_unit_<mode>, install ~/<mode>/CUBRID-<worktree>-unit (+ databases/ inside it).
#   just unit-build [mode] [MODULES]   configure + build + install; MODULES "OOS FOLD" -> -DUNIT_TEST_OOS=ON ...,
#                                      (and UNIT_TESTS=OFF); empty -> a new tree gets -DUNIT_TESTS=ON (every module), an
#                                      existing tree keeps its modules. mode: optdebug | release | coverage
#                                      (coverage: optdebug with --coverage, the tree the selection map is made from)
#   just unit-test [mode] [ARGS]       ctest --no-tests=error on the unit install; ARGS go to ctest (-R, -L, ...).
#                                      MEMCHECK=1: MALLOC_CHECK_=3 MALLOC_PERTURB_=165 and use_system_malloc=yes
#   just unit-map                      coverage map of every ctest entry of build_unit_coverage (tools/unit-select)
#                                      -> .git_ignored_dir/unit-map/<worktree>/<commit>.json
#   just unit-select BASE [mode]       build the unit tree incrementally, then run only the items the change
#                                      BASE..HEAD (+ the working tree) touches, chosen with the newest full map of an
#                                      ancestor commit and the partial maps after it; exit 2 = a changed function no
#                                      item executes: commit a test that runs it, `just unit-map -R '<its items>'`
#                                      (a partial map of HEAD), select again; a full run when the change requires one
# UNIT_JOBS (default 8) is ctest's -j; the tests' own RUN_SERIAL / RESOURCE_LOCK still serialize what must be.
# ---------------------------------------------------------------------------

[doc("Build and install the unit tests in build_unit_<mode> (cubrid-unit-test skill)")]
unit-build mode="optdebug" MODULES="": _submodules
    #!/usr/bin/env bash
    set -eu
    mode="{{mode}}"; if [ "$mode" = debug ]; then mode=optdebug; fi
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir." >&2; exit 1; }
    dest="$HOME/$mode/CUBRID-$(basename "$ws")-unit"
    # the items' expectations are the CI compiler's: on the host gcc 8.5 test_fold_statics reads every file's
    # cubconn::statistics::worker_to_string as worker_to_string[abi:cxx11], which its list of shared names does not hold
    [ "${CI_GCC:-}" != host ] || { echo "ERROR: unit trees build with the CI compiler; unset CI_GCC=host (a compiler A/B is for just build/incr)." >&2; exit 1; }
    opts=()
    # no module list: an existing tree keeps the modules it was configured with (gate-plan's rebuild at a rebased HEAD),
    # a new one gets all; a module list also turns UNIT_TESTS off, which the cache would otherwise keep ON
    if [ -n "{{MODULES}}" ]; then opts=(-DUNIT_TESTS=OFF); for m in {{MODULES}}; do opts+=("-DUNIT_TEST_${m^^}=ON"); done
    elif [ ! -f "$ws/build_unit_$mode/CMakeCache.txt" ]; then opts=(-DUNIT_TESTS=ON); fi
    # unit_tests/fold starts servers and brokers on fixed ports: the lane passes its claimed ports, never CMake's defaults
    fold=0
    if [ -f "$ws/unit_tests/fold/CMakeLists.txt" ]; then
        if [ -z "{{MODULES}}" ]; then fold=1; else case " $(echo "{{MODULES}}" | tr a-z A-Z) " in *" FOLD "*) fold=1;; esac; fi
    fi
    if [ "$fold" = 1 ]; then
        if [ -z "${FOLD_PORT_BASE:-}" ] || [ -z "${FOLD_BROKER_BASE:-}" ]; then
            echo "ERROR: fold items need the claimed ports of this lane: FOLD_PORT_BASE=<first cubrid_port_id> FOLD_BROKER_BASE=<first broker port> [FOLD_PORT_SLOTS=<n, default 1>] (cubrid-unit-test, Ports of the fold items)." >&2
            exit 1
        fi
        slots="${FOLD_PORT_SLOTS:-1}"
        for k in $(seq 0 $((slots - 1))); do
            /usr/bin/grep -q -E "^\| *$((FOLD_PORT_BASE + k)) *\| *$((FOLD_BROKER_BASE + 100 * k))-" "{{justfile_directory()}}/.git_ignored_dir/port-registry/claims.md" \
                || { echo "ERROR: no claim row '| $((FOLD_PORT_BASE + k)) | $((FOLD_BROKER_BASE + 100 * k))-… |' in .git_ignored_dir/port-registry/claims.md: claim slot $k first (docs/agents/port-registry.md)." >&2; exit 1; }
        done
        opts+=("-DFOLD_TEST_PORT_BASE=$FOLD_PORT_BASE" "-DFOLD_TEST_BROKER_BASE=$FOLD_BROKER_BASE" "-DFOLD_TEST_PORT_SLOTS=$slots"
               "-DFOLD_TEST_RUN_DIR=$HOME/fu/$(basename "$ws")/$mode")
        [ -z "${FOLD_OLD_RELEASE:-}" ] || opts+=("-DFOLD_TEST_OLD_RELEASE=$FOLD_OLD_RELEASE")
        mkdir -p "$HOME/fu/$(basename "$ws")/$mode"
    fi
    preset="$mode"
    if [ "$mode" = coverage ]; then
        # the selection map's tree: optdebug code (the items keep their speed and TIMEOUTs) with gcov counters;
        # the coverage preset's -O0 runs items several times slower, and an item killed at its TIMEOUT writes no counters.
        # -fPIE: CMake's try-compiles link a PIE with these flags alone
        preset=optdebug
        opts+=("-DCMAKE_C_FLAGS=--coverage -fPIE" "-DCMAKE_CXX_FLAGS=--coverage -fPIE"
               -DCMAKE_EXE_LINKER_FLAGS=--coverage -DCMAKE_SHARED_LINKER_FLAGS=--coverage)
    fi
    . "{{justfile_directory()}}/tools/ci-gcc/env.sh"
    ci_gcc_drop_stale_tree "$ws/build_unit_$mode"
    mkdir -p "$dest/databases"
    # unit_tests/oos reads $CUBRID at configure time and its fixtures edit $CUBRID/conf: always this install
    export CUBRID="$dest" CUBRID_DATABASES="$dest/databases" PATH="$dest/bin:$PATH"
    eff_jobs="$("{{justfile_directory()}}/tools/load-jobs" build "{{jobs}}")"
    ( ws_build_lock "$ws" && cd "$ws" && cmake --preset "$preset" $CI_GCC_CMAKE_ARGS -B "build_unit_$mode" "${opts[@]}" -DCMAKE_INSTALL_PREFIX="$dest" \
                && cmake --build "build_unit_$mode" -j "$eff_jobs" --target install )
    just install-locale "$dest"
    # the engine's own defaults, as every incremental install (unit-select) leaves them: the campaign conf turns the
    # double write buffer off and hid a leaked transaction (cubrid-unit-test P35)
    cp "$ws/conf/cubrid.conf" "$dest/conf/cubrid.conf"
    echo "installed unit $mode ($ws) -> $dest"

[doc("ctest --no-tests=error on build_unit_<mode> with its own install (MEMCHECK=1 for the memory check variant)")]
[positional-arguments]
unit-test mode="optdebug" *ARGS:
    #!/usr/bin/env bash
    set -eu
    mode="{{mode}}"; if [ "$mode" = debug ]; then mode=optdebug; fi
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir." >&2; exit 1; }
    dest="$HOME/$mode/CUBRID-$(basename "$ws")-unit"
    [ -x "$dest/bin/cubrid" ] || { echo "ERROR: no unit install at $dest — run 'just unit-build $mode' first." >&2; exit 1; }
    export CUBRID="$dest" CUBRID_DATABASES="$dest/databases" PATH="$dest/bin:$PATH" LD_LIBRARY_PATH="$dest/lib"
    if [ "${MEMCHECK:-0}" = 1 ]; then
        # the server reads CUBRID_<PARAMETER> at every parameter load: no conf edit
        export MALLOC_CHECK_=3 MALLOC_PERTURB_=165 CUBRID_USE_SYSTEM_MALLOC=yes
    fi
    eff_jobs="$("{{justfile_directory()}}/tools/load-jobs" unit "${UNIT_JOBS:-8}")"
    ctest --test-dir "$ws/build_unit_$mode" --no-tests=error --output-on-failure -j "$eff_jobs" "${@:2}"

[doc("Coverage map of every ctest entry of build_unit_coverage, for unit-select")]
[positional-arguments]
unit-map *ARGS:
    #!/usr/bin/env bash
    set -eu
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir." >&2; exit 1; }
    dest="$HOME/coverage/CUBRID-$(basename "$ws")-unit"
    [ -f "$ws/build_unit_coverage/CMakeCache.txt" ] || { echo "ERROR: run 'just unit-build coverage' first." >&2; exit 1; }
    out="{{justfile_directory()}}/.git_ignored_dir/unit-map/$(basename "$ws")"
    mkdir -p "$out"
    export CUBRID="$dest" CUBRID_DATABASES="$dest/databases" PATH="$dest/bin:$PATH" LD_LIBRARY_PATH="$dest/lib"
    . "{{justfile_directory()}}/tools/ci-gcc/env.sh" >/dev/null
    [ -z "$(git -C "$ws" status --porcelain --untracked-files=no -- src unit_tests)" ] \
        || { echo "ERROR: commit the change first: a map belongs to a commit (src/ or unit_tests/ differ from HEAD)." >&2; exit 1; }
    eff_jobs="$("{{justfile_directory()}}/tools/load-jobs" build "{{jobs}}")"
    ( ws_build_lock "$ws" && cmake --build "$ws/build_unit_coverage" -j "$eff_jobs" --target install ) > "$ws/build_unit_coverage/unit-map.build.log" 2>&1 \
        || { echo "ERROR: coverage build failed: $ws/build_unit_coverage/unit-map.build.log" >&2; exit 1; }
    # -R <regex>: only those items, a partial map laid over the full one by unit-select (an uncovered function's new test)
    name="$(git -C "$ws" rev-parse HEAD)"; case " $* " in *" -R "*) name="$name.partial";; esac
    GCOV="$CI_GCC_BIN/gcov" "{{justfile_directory()}}/tools/unit-select/unit-select" map "$ws/build_unit_coverage" \
        "$out/$name.json" "$@"

[doc("Run only the unit-test entries the change BASE..HEAD touches (tools/unit-select)")]
unit-select BASE mode="optdebug":
    #!/usr/bin/env bash
    set -u
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir." >&2; exit 1; }
    maps="{{justfile_directory()}}/.git_ignored_dir/unit-map/$(basename "$ws")"
    map=""
    # the newest full map whose commit is an ancestor of BASE, then the partial maps of the commits after it up to HEAD
    for c in $(git -C "$ws" rev-list "{{BASE}}" 2>/dev/null | head -2000); do
        [ -f "$maps/$c.json" ] && { map="$maps/$c.json"; full=$c; break; }
    done
    [ -n "$map" ] || { echo "ERROR: no unit map of an ancestor of {{BASE}} in $maps — run 'just unit-map' (a full run)." >&2; exit 1; }
    partials=""
    for c in $(git -C "$ws" rev-list --reverse "$full..HEAD"); do
        [ -f "$maps/$c.partial.json" ] && partials="$partials $maps/$c.partial.json"
    done
    echo "map: $map${partials:+ + partial:$partials}"
    # the items run on the change: build and install the unit tree incrementally first
    . "{{justfile_directory()}}/tools/ci-gcc/env.sh" >/dev/null
    # unit-build's environment: a CMakeLists changed since the last configure reconfigures here, and the items keep this PATH
    dest="$HOME/{{mode}}/CUBRID-$(basename "$ws")-unit"
    export CUBRID="$dest" CUBRID_DATABASES="$dest/databases" PATH="$dest/bin:$PATH"
    eff_jobs="$("{{justfile_directory()}}/tools/load-jobs" build "{{jobs}}")"
    ( ws_build_lock "$ws" && cmake --build "$ws/build_unit_{{mode}}" -j "$eff_jobs" --target install ) > "$ws/build_unit_{{mode}}/unit-select.build.log" 2>&1 \
        || { echo "ERROR: unit build failed: $ws/build_unit_{{mode}}/unit-select.build.log" >&2; exit 1; }
    t0=$(date +%s.%N)
    # the tree's ctest list, labels and build graph decide the selection with the map (SELECT.md)
    out=$("{{justfile_directory()}}/tools/unit-select/unit-select" select "$ws" "{{BASE}}" "$ws/build_unit_{{mode}}" "$map" $partials)
    rc=$?
    echo "$out"
    echo "selection_s=$(echo "$(date +%s.%N) - $t0" | bc)"
    spec=$(echo "$out" | tail -1)
    # $(...) drops the tool's empty last line when nothing is selected: the "selected 0/N" line is no ctest argument
    case "$spec" in '-I '*) ;; *) spec="" ;; esac
    case $rc in
      0) [ -z "$spec" ] && { echo "nothing to run"; exit 0; }
         just workspace="$ws" unit-test "{{mode}}" $spec ;;
      2) echo "UNCOVERED changed functions above: add a test that executes them in this change (exit 2)." >&2
         [ -n "$spec" ] && just workspace="$ws" unit-test "{{mode}}" $spec
         exit 2 ;;
      3) echo "the change requires a full run" ; just workspace="$ws" unit-test "{{mode}}" ;;
      *) exit $rc ;;
    esac

# Decide what to rerun vs reuse after rebasing onto NEW_BASE (when the previous gate passed at OLD_BASE).
[doc("Plan rerun vs reuse after rebase: just gate-plan <old-base> <new-base> [head]")]
gate-plan OLD_BASE NEW_BASE HEAD="HEAD":
    #!/usr/bin/env bash
    set -eu
    ws="{{workspace}}"
    [ -n "$ws" ] || { echo "ERROR: WORKSPACE not set — pass the CUBRID source dir." >&2; exit 1; }
    exec "{{justfile_directory()}}/tools/unit-select/gate-plan" "$ws" "{{OLD_BASE}}" "{{NEW_BASE}}" "{{HEAD}}"

# ---------------------------------------------------------------------------
# CTP — one entry point, every suite, always inside podman.
#
# WHY CONTAINERS, ALWAYS: CTP's own teardown runs `pkill cub` and kills every
# process of the running user (sql/bin/run.sh, util_common.sh cleanCUBRID,
# shell/init_path/init.sh). On the host that stops OTHER sessions' servers no
# matter which ports they claimed — the 2026-08-28 incident. Inside a container
# the same kill reaches only that container. There is therefore no host-side CTP
# recipe here, and none may be added.
#
# The runner is the ctp-run skill: the CI image (cubridci/cubridci:test_rl8.10,
# digest-pinned) with only the skill's two HA entrypoint additions, the local
# install mounted in, and the testcases materialized from the ref this run is
# supposed to verify.
#
#   just ctp <suite>                     whole suite (sql 16 shards by dir, shell 7, medium/shell_perf/ha_shell/ha_repl single)
#                                        a whole sql run also runs whole medium beside it (CTP_WITH_MEDIUM=0: sql alone)
#   just ctp sql+medium                  the same pair, explicitly
#   just ctp <suite> <DIRS...>           subset: those scenario-relative dirs
#   just ctp-rerun <CI URL>              re-run exactly what failed in CI
#
# Suites: sql | medium | sql+medium | shell | shell_perf | ha_shell | ha_repl (the sql cases replayed on an HA pair).
# HA derives thin csql ports from CTP broker2 config for both SSH nodes and
# starts the folded slave broker after HA setup; no manual port export is needed.
# Env knobs (all optional):
#   PR=<n>        testcases ref tc/pr-<n>            (else inferred from WORKSPACE)
#   TC_REF=<ref>  explicit testcases branch/tag/sha  (wins over PR)
#   SHARDS=<n>    override the shard count           (refused for medium/shell_perf/ha_shell/ha_repl)
#   BUILD=<dir>   install to test                    (else $CUBRID, else ~/CUBRID)
#   CONF=<file>   cubrid.conf whose [<suite>/cubrid.conf] section CTP applies
#   EXCLUDE=<file> host exclusion list (unset: suite default; empty: none)
# Scope and exclusions become upstream TEST_SCENARIO / TEST_EXCLUDE in each shard.
#   NO_ABORT_ON_CORE=1   keep running after a core dump (default: stop everything); a shard still
#                        stops after CTP_CRASH_LOOP_CORES=5 cores with no passing case, or CTP_MAX_SHARD_CORES=20
#   CTP_ARTIFACT_MOUNT=<mount>  disk for runs (default /home = NVMe; must be mounted)
#   CTP_KEEP_COPIES=1    keep shard install/CTP/testcases/DB copies after the run (default: pruned)
#   CTP_VOLATILE=0       keep the database dirs of sql/medium/shell on plain bind mounts. Default 1: they
#                        are volatile overlays whose fsyncs return at once (ADR 0017 D7); also for ctp-rerun
#   CTP_WITH_MEDIUM=0    a whole `just ctp sql` runs sql alone (default: medium's 1 shard runs beside it)
#   CTP_PIN_PARAMS=0     keep the install's server params. Default: every CTP server runs the engine
#                        defaults data_buffer_size=512M parallelism=4 max_parallel_workers=100, plus
#                        max_clients=20 for sql/medium (ADR 0017 D8); an explicit CONF= still wins
#   CTP_INSTALL_CONF=any  run on an install conf that is neither its build's factory template nor the campaign
#                        conf (default: refused with the differing lines; ctp-run P4)
#   CTP_CORE_STORE=<dir>  where shard cores go (default /bench/hdd/core/ctp; shard_N/cores is a symlink into it)
#   CTP_ARGS="…"  extra ctp_run.sh flags, verbatim
# ---------------------------------------------------------------------------

# Fast-forward the host CTP checkouts (`just ctp`'s default CTP_HOME and ctp_run.sh's default) to
# origin/develop, so a local run uses the CTP the CI uses. Local conf edits survive; a checkout that is
# off develop or cannot fast-forward is left as it is with a warning. `ctp` and `ctp-rerun` call it first;
# CTP_SYNC=0 skips it.
[doc("Fast-forward the host CTP checkouts to origin/develop (run before every CTP run)")]
ctp-tools-sync:
    #!/usr/bin/env bash
    set -uo pipefail
    [ "${CTP_SYNC:-1}" = 0 ] && exit 0
    mkdir -p "{{justfile_directory()}}/.git_ignored_dir/scratch"
    exec 9>"{{justfile_directory()}}/.git_ignored_dir/scratch/ctp-tools-sync.lock"
    flock 9
    for d in "$HOME/dev/cubrid-testtools-worktree/develop" "$HOME/cubrid-testtools"; do
        [ -d "$d/.git" ] || [ -f "$d/.git" ] || continue
        [ "$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null)" = develop ] || { echo "[ctp-tools-sync] $d is not on develop; left as it is" >&2; continue; }
        old=$(git -C "$d" rev-parse --short HEAD)
        if ! git -C "$d" fetch -q origin develop; then echo "[ctp-tools-sync] $d: fetch failed; left at $old" >&2; continue; fi
        if git -C "$d" merge -q --ff-only FETCH_HEAD 2>/dev/null; then
            new=$(git -C "$d" rev-parse --short HEAD)
            [ "$old" = "$new" ] || echo "[ctp-tools-sync] $d: $old -> $new"
        else
            echo "[ctp-tools-sync] $d: cannot fast-forward to origin/develop (local edits collide or diverged); left at $old" >&2
        fi
    done

# Run a CTP suite (whole, or just the given scenario-relative dirs) in podman.
[doc("Run a CTP suite in isolated podman: just ctp <sql|medium|sql+medium|sql_by_cci|shell|shell_perf|ha_shell|ha_repl> [DIRS...]")]
ctp SUITE *DIRS:
    #!/usr/bin/env bash
    set -euo pipefail
    just --justfile "{{justfile()}}" ctp-tools-sync
    runner="{{justfile_directory()}}/.agents/skills/ctp-run/scripts/ctp_run.sh"
    [ -x "$runner" ] || { echo "ERROR: ctp-run runner missing: $runner" >&2; exit 1; }
    # A whole sql run brings the whole medium suite along (D9): medium's single
    # shard (~2.5-3.2 min) runs beside the sql shards (~5 min) and ends well inside
    # them, so the pair costs the sql run's time. `just ctp sql+medium` is the same.
    # Both take the same testcase ref; the runner serializes worktree creation.
    # Not attached: a subset (DIRS), CTP_WITH_MEDIUM=0, or an EXCLUDE list (its
    # paths are per suite, so it is kept for sql alone).
    with_medium=0
    if [ "{{SUITE}}" = "sql+medium" ]; then
        [ -z "{{DIRS}}" ] || { echo "ERROR: sql+medium runs both whole suites; pass DIRS to 'just ctp sql' or 'just ctp medium'." >&2; exit 1; }
        [ -z "${EXCLUDE+x}" ] || { echo "ERROR: an EXCLUDE list is per suite (sql/ vs medium/ paths); run the suites separately to use one." >&2; exit 1; }
        with_medium=1
    elif [ "{{SUITE}}" = "sql" ] && [ -z "{{DIRS}}" ] && [ "${CTP_WITH_MEDIUM:-1}" != 0 ]; then
        if [ -n "${EXCLUDE+x}" ]; then
            echo "[ctp] EXCLUDE is set: running sql alone (the list is per suite); run 'just ctp medium' separately."
        else
            with_medium=1
        fi
    fi
    if [ "$with_medium" = 1 ]; then
        out_root="$(bash "{{justfile_directory()}}/.agents/skills/ctp-run/scripts/artifact_root.sh")"
        mlog="$out_root/medium-beside-sql-$(date -u +%Y%m%dT%H%M%SZ)-$$.log"
        SHARDS= CTP_WITH_MEDIUM=0 just --justfile "{{justfile()}}" workspace="{{workspace}}" ctp medium > "$mlog" 2>&1 &
        mpid=$!
        echo "[ctp] medium started beside sql (pid $mpid); its runner output: $mlog"
        src=0; CTP_WITH_MEDIUM=0 just --justfile "{{justfile()}}" workspace="{{workspace}}" ctp sql || src=$?
        mrc=0; wait "$mpid" || mrc=$?
        echo "[ctp] sql exit=$src; medium exit=$mrc -> $(grep -m1 'RESULT:' "$mlog" || echo 'no RESULT line') (log: $mlog)"
        [ "$src" -eq 0 ] && [ "$mrc" -eq 0 ]
        exit $?
    fi
    case "{{SUITE}}" in
        sql)      repo=dev/cubrid-tc-worktree/develop ;;
        medium)   repo=dev/cubrid-tc-worktree/develop ;;
        sql_by_cci) repo=dev/cubrid-tc-worktree/develop ;;
        shell)    repo=dev/cubrid-tc-ex-worktree/develop ;;
        shell_perf) repo=dev/cubrid-tc-ex-worktree/develop ;;
        ha_shell) repo=dev/cubrid-testcases-private ;;
        ha_repl)  repo=dev/cubrid-tc-worktree/develop ;;
        *) echo "ERROR: suite must be sql | medium | sql+medium | sql_by_cci | shell | shell_perf | ha_shell | ha_repl (got '{{SUITE}}')" >&2; exit 1 ;;
    esac
    tc="${TESTCASES_ROOT:-$HOME}/$repo"
    [ -d "$tc" ] || { echo "ERROR: testcases checkout not found: $tc" >&2; exit 1; }
    out_root="$(bash "{{justfile_directory()}}/.agents/skills/ctp-run/scripts/artifact_root.sh")"
    args=( --suite "{{SUITE}}" --build "${BUILD:-${CUBRID:-$HOME/CUBRID}}" --testcases "$tc"
           --ctp "${CTP_HOME:-$HOME/dev/cubrid-testtools-worktree/develop/CTP}"
           --out "${out_root}/{{SUITE}}-$(date -u +%Y%m%dT%H%M%SZ)-$$" )
    # Which testcases ref: explicit wins, else the PR, else infer from the engine
    # checkout's branch. Never a silent develop — the runner refuses instead.
    if   [ -n "${TC_REF:-}" ]; then args+=( --tc-ref "$TC_REF" )
    elif [ -n "${PR:-}" ];     then args+=( --pr "$PR" )
    elif [ -n "{{workspace}}" ]; then args+=( --workspace "{{workspace}}" )
    fi
    [ -n "${SHARDS:-}" ] && args+=( --shards "$SHARDS" ) || :
    [ -n "${CONF:-}" ]   && args+=( --conf "$CONF" ) || :
    [ "${EXCLUDE+x}" = x ] && args+=( --exclude "$EXCLUDE" ) || :
    [ -n "${NO_ABORT_ON_CORE:-}" ] && args+=( --no-abort-on-core ) || :
    for d in {{DIRS}}; do args+=( --only "$d" ); done
    exec "$runner" "${args[@]}" ${CTP_ARGS:-}

# Re-run locally, in one shard, exactly the cases that failed in CI.
# Takes a CUBRID PR URL, a CircleCI job URL, or a gha-ci run URL.
[doc("Reproduce CI failures locally: just ctp-rerun <PR|CircleCI job|gha-ci run URL>")]
ctp-rerun URL *ARGS:
    #!/usr/bin/env bash
    set -euo pipefail
    just --justfile "{{justfile()}}" ctp-tools-sync
    rerun="{{justfile_directory()}}/.agents/skills/ctp-run/scripts/ctp_rerun.sh"
    [ -x "$rerun" ] || { echo "ERROR: ctp-rerun script missing: $rerun" >&2; exit 1; }
    out_root="$(bash "{{justfile_directory()}}/.agents/skills/ctp-run/scripts/artifact_root.sh")"
    exec "$rerun" "{{URL}}" \
        --build "${BUILD:-${CUBRID:-$HOME/CUBRID}}" \
        --out "$out_root" \
        --testcases-root "${TESTCASES_ROOT:-$HOME}" \
        {{ARGS}}


# ---------------------------------------------------------------------------
# CUBRID port registry — machine-local claims so concurrent Claude sessions
# never start servers on colliding ports. Protocol: docs/agents/port-registry.md
# Claims live in .git_ignored_dir/port-registry/claims.md (git-ignored).
#   just ports                         show claims + live CUBRID listeners
#   just port-claim <db> <effort>      auto-pick a free cubrid_port_id in 1700-1799,
#                                      reserve a 100-block of broker ports, append the claim
#   just port-release <db-or-port>     drop the matching claim line(s)
# ---------------------------------------------------------------------------

_ports_file := justfile_directory() / ".git_ignored_dir/port-registry/claims.md"

# List CTP runs on the artifact disk, newest first, with size and whether a container of theirs is up.
[doc("List CTP runs (artifact disk), newest first")]
ctp-runs:
    #!/usr/bin/env bash
    set -eu
    if [ ! -f /sys/fs/cgroup/cgroup.controllers ]; then
        podman() { DBUS_SESSION_BUS_ADDRESS=disabled: command podman "$@"; }
    fi
    root="$(bash "{{justfile_directory()}}/.agents/skills/ctp-run/scripts/artifact_root.sh")"
    echo "root: $root"
    for d in $(ls -dt "$root"/*-*Z-* 2>/dev/null); do
        n="$(basename "$d")"; live=""
        podman ps --format '{{{{.Names}}}}' 2>/dev/null | grep -q "ctprun_${n#*-}" && live=" [container up]"
        printf '%-8s %s%s\n' "$(du -sh "$d" 2>/dev/null | cut -f1)" "$n" "$live"
    done

# Delete CTP runs beyond the newest KEEP, never one whose container is still up.
# Read the evidence (console.log, cores) before pruning: this is the "analyze, then delete" step.
[doc("Delete old CTP runs beyond the newest KEEP (default 3)")]
ctp-prune KEEP="3":
    #!/usr/bin/env bash
    set -eu
    if [ ! -f /sys/fs/cgroup/cgroup.controllers ]; then
        podman() { DBUS_SESSION_BUS_ADDRESS=disabled: command podman "$@"; }
    fi
    # A KEEP that is not a number (`just ctp-prune KEEP=3` passes the text "KEEP=3") fails the test below inside an
    # `&&` list, which set -e does not stop, and every run would be deleted (2026-09-27).
    case "{{KEEP}}" in ''|*[!0-9]*) echo "ERROR: KEEP must be a number: just ctp-prune 3 (got '{{KEEP}}')" >&2; exit 2 ;; esac
    root="$(bash "{{justfile_directory()}}/.agents/skills/ctp-run/scripts/artifact_root.sh")"
    # INSTALL=<text>: only the runs whose provenance install path contains <text> (one session's own runs, e.g.
    # INSTALL=CUBRID-dots-); KEEP counts within them. A run without provenance.txt never matches.
    i=0
    for d in $(ls -dt "$root"/*-*Z-* 2>/dev/null); do
        if [ -n "${INSTALL:-}" ]; then
            inst="$(sed -n 's/^install=\([^ ]*\).*/\1/p' "$d/provenance.txt" 2>/dev/null || :)"
            case "$inst" in *"$INSTALL"*) ;; *) continue ;; esac
        fi
        i=$((i+1)); [ "$i" -le "{{KEEP}}" ] && continue
        n="$(basename "$d")"
        if podman ps --format '{{{{.Names}}}}' 2>/dev/null | grep -q "ctprun_${n#*-}"; then
            echo "skip (container up): $n"; continue
        fi
        echo "delete: $n ($(du -sh "$d" 2>/dev/null | cut -f1))"
        # A kept volatile overlay workdir has a mode-000 work/ only the rootless namespace can remove.
        rm -rf "$d" 2>/dev/null || podman unshare rm -rf "$d"
    done
    echo "kept newest {{KEEP}} run(s) under $root"
    bash "{{justfile_directory()}}/.agents/skills/ctp-run/scripts/sweep_podman_scopes.sh" || true

# Reap empty leaked rootless-podman transient scopes on cgroup-v1 hosts.
[doc("Reap empty leaked podman systemd transient scopes (cgroup-v1 hosts)")]
ctp-clean-scopes MIN_AGE="60":
    #!/usr/bin/env bash
    set -eu
    bash "{{justfile_directory()}}/.agents/skills/ctp-run/scripts/sweep_podman_scopes.sh" --min-age "{{MIN_AGE}}"

# Show active port claims and live listeners.
[doc("Show CUBRID port claims (port registry) + live listeners")]
ports:
    #!/usr/bin/env bash
    set -eu
    f="{{_ports_file}}"
    if [ -f "$f" ]; then cat "$f"; else echo "(no claims file yet: $f)"; fi
    echo
    echo "-- live listeners (cub_*, 1500-1799, 30000+) --"
    ss -ltnp 2>/dev/null | awk 'NR==1 || /cub_/ || /:1[5-7][0-9][0-9] / || /:3[0-9]{4} /' || true

# Claim a free cubrid_port_id (1700-1799) + broker 100-block for <db>/<effort>.
[doc("Claim a free cubrid_port_id + broker block in the port registry")]
port-claim db effort:
    #!/usr/bin/env bash
    set -eu
    f="{{_ports_file}}"
    mkdir -p "$(dirname "$f")"
    if [ ! -f "$f" ]; then
        {
            echo "# Active port claims — see docs/agents/port-registry.md for the protocol"
            echo
            echo "| cubrid_port_id | broker ports | db name | session/effort | date |"
            echo "|---|---|---|---|---|"
        } > "$f"
    fi
    if awk -F'|' 'NR>2 && $4 ~ /[^ ]/ {gsub(/ /,"",$4); print $4}' "$f" | grep -qx "{{db}}"; then
        echo "ERROR: db '{{db}}' already has a claim — release it first (just port-release {{db}})." >&2
        exit 1
    fi
    claimed=$(awk -F'|' 'NR>2 {gsub(/ /,"",$2); if ($2 ~ /^[0-9]+$/) print $2}' "$f")
    listening=$(ss -ltn 2>/dev/null | awk 'NR>1 {n=split($4,a,":"); print a[n]}')
    # A port whose owner is not listening right now is still taken: a stopped master frees
    # the port but not the intent, and people do not write claim lines.  reserved.txt is the
    # machine-local record of those.
    reserved=$(sed 's/#.*//' "$(dirname "$f")/reserved.txt" 2>/dev/null | tr -d ' \t' | grep -E '^[0-9]+$' || true)
    port=""
    for p in $(seq 1700 1799); do
        echo "$claimed"   | grep -qx "$p" && continue
        echo "$listening" | grep -qx "$p" && continue
        echo "$reserved"  | grep -qx "$p" && continue
        port=$p; break
    done
    [ -n "$port" ] || { echo "ERROR: no free port in 1700-1799." >&2; exit 1; }
    idx=$((port - 1700))
    # Below the kernel's local port range (32768-60999): a broker port there can collide with an
    # outgoing connection's port, and the fold's unit build refuses it.
    blo=$((20000 + idx * 100)); bhi=$((blo + 99))
    printf '| %s | %s-%s | %s | %s | %s |\n' "$port" "$blo" "$bhi" "{{db}}" "{{effort}}" "$(date +%F)" >> "$f"
    echo "claimed: cubrid_port_id=$port broker=$blo-$bhi db={{db}} effort='{{effort}}'"
    # Generate this session's conf from the campaign conf with the claimed port
    # substituted, so nobody has to hand-edit an installed conf (workspace#157).
    confdir="{{justfile_directory()}}/.git_ignored_dir/conf"
    mkdir -p "$confdir"
    sconf="$confdir/{{db}}.conf"
    campaign="{{justfile_directory()}}/cubrid.conf"
    if [ -f "$campaign" ]; then
        if grep -qE '^[[:space:]]*cubrid_port_id[[:space:]]*=' "$campaign"; then
            sed -E "s#^[[:space:]]*cubrid_port_id[[:space:]]*=.*#cubrid_port_id=$port#" "$campaign" > "$sconf"
        else
            { cat "$campaign"; printf '\ncubrid_port_id=%s\n' "$port"; } > "$sconf"
        fi
        echo "session conf: $sconf  (cubrid_port_id=$port)"
        echo "apply it:     CONF=$sconf just conf"
        echo "              edit THAT file for session-specific parameters — never \$CUBRID/conf/cubrid.conf"
    else
        echo "WARNING: campaign conf $campaign missing; no session conf generated." >&2
    fi
    echo "registry: $f"

# Release claim line(s) matching a db name or a cubrid_port_id.
[doc("Release a port claim by db name or port number")]
port-release key:
    #!/usr/bin/env bash
    set -eu
    f="{{_ports_file}}"
    [ -f "$f" ] || { echo "ERROR: no claims file: $f" >&2; exit 1; }
    # A listener on the claimed port is a master or server still up: releasing would hide it.
    for p in $(awk -F'|' -v key="{{key}}" 'NR>4 { p=$2; d=$4; gsub(/ /,"",p); gsub(/ /,"",d);
                 if (p==key || d==key) print p }' "$f"); do
        l=$(ss -ltnpH "sport = :$p" 2>/dev/null || true)
        if [ -n "$l" ]; then
            echo "ERROR: port $p still has a listener — stop it first (cubrid-server-control P4), then release:" >&2
            echo "$l" >&2
            for pid in $(echo "$l" | /usr/bin/grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u); do
                echo "  pid $pid: $(readlink /proc/$pid/exe 2>/dev/null)" >&2
            done
            exit 1
        fi
    done
    before=$(wc -l < "$f")
    awk -F'|' -v key="{{key}}" '
        NR<=4 {print; next}
        { p=$2; d=$4; gsub(/ /,"",p); gsub(/ /,"",d);
          if (p==key || d==key) next; print }
    ' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    after=$(wc -l < "$f")
    removed=$((before - after))
    [ "$removed" -gt 0 ] || { echo "WARNING: no claim matched '{{key}}'." >&2; exit 1; }
    echo "released $removed claim(s) matching '{{key}}'"

# Build the pinned CPython (tools/python/python.nix) into the GC root
# .git_ignored_dir/python/interpreter and (re)create .venv from it; the store path stays alive while
# the root exists, so the venv never loses its interpreter to nix-collect-garbage.
[doc("Create .venv on the pinned nix CPython (GC root under .git_ignored_dir/)")]
python-venv:
    #!/usr/bin/env bash
    set -eu
    command -v nix-build >/dev/null || { echo "ERROR: nix-build not found; install nix first" >&2; exit 1; }
    root="{{justfile_directory()}}"
    out="$root/.git_ignored_dir/python/interpreter"
    export TMPDIR="$root/.git_ignored_dir/scratch/tmp"
    mkdir -p "$(dirname "$out")" "$TMPDIR"
    nix-build "$root/tools/python/python.nix" -o "$out"
    "$out/bin/python3" -m venv --clear --upgrade-deps "$root/.venv"
    "$root/.venv/bin/python" --version

# ---------------------------------------------------------------------------
# code-index — build-free symbol lookup in an engine worktree (AGENTS.md "Code lookup")
# ---------------------------------------------------------------------------

# Build the pinned toolchain (Universal Ctags, GNU Global, python3; tools/code-index/tools.nix) into
# the GC root .git_ignored_dir/code-index/tools, the only binaries tools/code-index/code-index runs.
[doc("Install the pinned code-index toolchain with nix-build (GC root under .git_ignored_dir/)")]
code-index-install:
    #!/usr/bin/env bash
    set -eu
    command -v nix-build >/dev/null || { echo "ERROR: nix-build not found; install nix first" >&2; exit 1; }
    out="{{justfile_directory()}}/.git_ignored_dir/code-index/tools"
    export TMPDIR="{{justfile_directory()}}/.git_ignored_dir/scratch/tmp"
    mkdir -p "$(dirname "$out")" "$TMPDIR"
    nix-build "{{justfile_directory()}}/tools/code-index/tools.nix" -o "$out"
    "$out/bin/ctags" --version | head -1
    "$out/bin/global" --version | head -1
    "$out/bin/python3" --version

# ---------------------------------------------------------------------------
# TLA+ — model-check designs and changes (cubrid-tla skill)
# ---------------------------------------------------------------------------

# Build the pinned TLA+ toolchain (tools/tla/tools.nix) into the GC root .git_ignored_dir/tla/tools,
# the only binaries tools/tla/tla-check runs.
[doc("Install the pinned TLA+ toolchain with nix-build (GC root under .git_ignored_dir/)")]
tla-install:
    #!/usr/bin/env bash
    set -eu
    command -v nix-build >/dev/null || { echo "ERROR: nix-build not found; install nix first" >&2; exit 1; }
    out="{{justfile_directory()}}/.git_ignored_dir/tla/tools"
    export TMPDIR="{{justfile_directory()}}/.git_ignored_dir/scratch/tmp"
    mkdir -p "$(dirname "$out")" "$TMPDIR"
    if ! nix-build "{{justfile_directory()}}/tools/tla/tools.nix" -o "$out"; then
        [ ! -x "$out/bin/tlapm" ] || { echo "ERROR: build failed; the installed toolchain stays as it is" >&2; exit 1; }
        echo "WARNING: installing TLC and Apalache without tlapm (its rolling asset no longer matches tlapm-next.nix?); only tla-check --prove needs it" >&2
        nix-build "{{justfile_directory()}}/tools/tla/tools.nix" --arg withTlapm false -o "$out"
    fi
    ls "$out/share/java/tla2tools.jar"

# Build the tla-visualize toolchain (tools/tla-visualize/tools.nix: pele, node, fonts, fonttools) into the GC root
# .git_ignored_dir/tla-visualize/tools, the only binaries the tla-visualize skill's build.mjs runs.
[doc("Install the pinned tla-visualize toolchain with nix-build (GC root under .git_ignored_dir/)")]
tla-visualize-install:
    #!/usr/bin/env bash
    set -eu
    command -v nix-build >/dev/null || { echo "ERROR: nix-build not found; install nix first" >&2; exit 1; }
    out="{{justfile_directory()}}/.git_ignored_dir/tla-visualize/tools"
    export TMPDIR="{{justfile_directory()}}/.git_ignored_dir/scratch/tmp"
    mkdir -p "$(dirname "$out")" "$TMPDIR"
    nix-build "{{justfile_directory()}}/tools/tla-visualize/tools.nix" -o "$out"
    ls "$out/lib/pele/dist/pele.global.js" "$out"/share/fonts/

# Check every spec directory given (parse, PlusCal translation, each .cfg against its `\* expect:` line).
[doc("Model-check TLA+ spec directories with tools/tla/tla-check")]
tla-check +DIRS:
    "{{justfile_directory()}}/tools/tla/tla-check" {{DIRS}}

# Run the cubrid-tla skill's examples: the toolchain and the wrapper's verdict logic must both hold, tlapm included.
[doc("Self-test the TLA+ toolchain on the cubrid-tla examples")]
tla-selftest:
    "{{justfile_directory()}}/tools/tla/tla-check" --final --fresh --prove "{{justfile_directory()}}"/.agents/skills/cubrid-tla/examples/*/

# Link tools/hooks/cubrid-code-style-pre-push.sh as pre-push of the engine repo's common git dir, so every
# worktree of it runs the CI code-style check before a push (bypass: CUBRID_SKIP_STYLE=1).
[doc("Install the CUBRID code-style pre-push hook into the engine repo's common git dir")]
install-engine-hooks repo=(env_var("HOME") / "dev/cubrid-worktree/develop"):
    #!/usr/bin/env bash
    set -eu
    gitdir=$(git -C "{{repo}}" rev-parse --path-format=absolute --git-common-dir)
    [ -z "$(git -C "{{repo}}" config --get core.hooksPath || true)" ] || { echo "ERROR: core.hooksPath is set in {{repo}}; hooks/ is not read" >&2; exit 1; }
    src="{{justfile_directory()}}/tools/hooks/cubrid-code-style-pre-push.sh"
    hook="$gitdir/hooks/pre-push"
    if [ -e "$hook" ] && [ "$(readlink -f "$hook")" != "$src" ]; then
        echo "ERROR: $hook exists and is not this hook; move it away first" >&2; exit 1
    fi
    ln -sfn "$src" "$hook"
    ls -l "$hook"

# Read-only workspace hygiene check: stray root files, tracked .pyc, skill PITFALLS drift, retired harness, and .git_ignored_dir usage.
[doc("Read-only workspace hygiene audit (root clutter, tracked .pyc, skill drift, retired harness, scratch size)")]
hygiene-check:
    #!/usr/bin/env bash
    set -eu
    root="{{justfile_directory()}}"
    rc=0
    echo "=== 1. Workspace root stray artifacts ==="
    untracked=$(git -C "$root" ls-files --others --exclude-standard --directory | /usr/bin/grep -v '/' || true)
    stray=$(find "$root" -mindepth 1 -maxdepth 1 \( -name 'core.*' -o -name 'csql.err' -o -name 'csql.access' -o -name '*_cubridlog_*.err' -o -name '*_loaddb.log' -o -name '*_lgat' -o -name '*_keys' \) 2>/dev/null || true)
    if [ -n "$untracked" ] || [ -n "$stray" ]; then
        echo "[WARN] stray files in repo root:"
        printf '%s\n%s\n' "$untracked" "$stray" | /usr/bin/grep -v '^$' | sort -u | head -n 30
        rc=1
    else
        echo "[OK] repo root clean"
    fi
    echo "=== 2. Tracked Python bytecode ==="
    pyc=$(git -C "$root" ls-files '*.pyc' '*.pyo' || true)
    if [ -n "$pyc" ]; then
        echo "[WARN] tracked bytecode:"
        printf '%s\n' "$pyc"
        rc=1
    else
        echo "[OK] no tracked .pyc/.pyo"
    fi
    echo "=== 3. Skill PITFALLS drift ==="
    drift=0
    for pf in "$root"/.agents/skills/*/PITFALLS.md; do
        d=$(dirname "$pf")
        if ! bash "$root/tools/skills/check-pitfalls-drift.sh" "$d" >/dev/null 2>&1; then
            echo "[WARN] drift in $(basename "$d")"
            bash "$root/tools/skills/check-pitfalls-drift.sh" "$d" || true
            drift=1
            rc=1
        fi
    done
    [ "$drift" = 0 ] && echo "[OK] all skills pass check-pitfalls-drift.sh"
    echo "=== 4. Retired fold-v2 harness ==="
    harness=$({
        git -C "$root" ls-files -- tools/fold-v2/harness
        git -C "$root" ls-files --others --exclude-standard -- tools/fold-v2/harness
    } | /usr/bin/grep -v '^$' | sort -u || true)
    if [ -n "$harness" ]; then
        echo "[WARN] files under retired tools/fold-v2/harness/ (add unit_tests/fold items instead, #739):"
        printf '%s\n' "$harness" | head -n 30
        rc=1
    else
        echo "[OK] tools/fold-v2/harness/ absent"
    fi
    echo "=== 5. Auto-memory (warnings only) ==="
    bash "$root/tools/skills/check-memory.sh"
    echo "=== 6. .git_ignored_dir disk usage (top 5 scratch) ==="
    # information only: 20 s at most, a directory that is not counted by then is left out
    timeout 20 du -sh "$root/.git_ignored_dir/scratch"/* 2>/dev/null | sort -hr | head -n 5 || true
    exit "$rc"
