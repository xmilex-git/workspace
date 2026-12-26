# Sourced by the justfile's configure and unit-build and by tools/build/build: compile with upstream PR CI's compiler,
# devtoolset-8 GCC 8.3.1 (devtoolset8.nix), as the CI image does — its bin on PATH behind the ccache wrappers (as, ld, ar)
# and CC/CXX for the 3rdparty autoconf/make builds, which read the environment, not CMake's cache.
# CMake gets the resolved store path, so a changed pin is a changed compiler to CMake and ccache.
# CI_GCC=host builds with the host's /usr/bin/gcc (8.5.0) instead, for a compiler A/B.
ci_gcc_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if [ "${CI_GCC:-}" = host ]; then
    CI_GCC_BIN=/usr/bin
else
    command -v nix-build >/dev/null || { echo "ERROR: nix-build not found; install nix first" >&2; return 1; }
    mkdir -p "$ci_gcc_root/.git_ignored_dir/scratch/tmp"
    TMPDIR="$ci_gcc_root/.git_ignored_dir/scratch/tmp" nix-build "$ci_gcc_root/tools/ci-gcc/devtoolset8.nix" \
        -o "$ci_gcc_root/.git_ignored_dir/ci-gcc" >/dev/null || { echo "ERROR: nix-build tools/ci-gcc/devtoolset8.nix failed" >&2; return 1; }
    CI_GCC_BIN="$(readlink -f "$ci_gcc_root/.git_ignored_dir/ci-gcc")/usr/bin"
    CI_GCC_FLEX="$CI_GCC_BIN/flex"   # CI's flex 2.5.35, whose output matches the sysroot's FlexLexer.h
fi
# The ccache wrappers stay first and hand bare gcc/cc/g++/c++ to the next one on PATH: GCC 8.3.1.
export PATH="/usr/lib64/ccache:$CI_GCC_BIN:$PATH" CC="ccache $CI_GCC_BIN/gcc" CXX="ccache $CI_GCC_BIN/g++"
# -DSUPPORT_XA=true: CI configures through build.sh, whose default it is; the presets leave CCI_XA (dblink 2PC) out.
CI_GCC_CMAKE_ARGS="-DSUPPORT_XA=true ${CI_GCC_FLEX:+-DFLEX_EXECUTABLE=$CI_GCC_FLEX }-DCMAKE_C_COMPILER=$CI_GCC_BIN/gcc -DCMAKE_CXX_COMPILER=$CI_GCC_BIN/g++ -DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache"
echo "compiler: $("$CI_GCC_BIN/gcc" --version | head -1) ($CI_GCC_BIN)"

# A tree configured with another compiler keeps its 3rdparty libraries and objects, so drop it.
ci_gcc_drop_stale_tree () {
    local cache="$1/CMakeCache.txt" cxx
    [ -f "$cache" ] || return 0
    cxx=$(sed -n 's/^CMAKE_CXX_COMPILER:[A-Z]*=//p' "$cache")   # FILEPATH when detected, STRING when passed by -D
    [ "$cxx" = "$CI_GCC_BIN/g++" ] && return 0
    echo "$1 was configured with ${cxx:-an unknown compiler} — removing it for a fresh configure"
    rm -rf "$1"
}

# The builds of one worktree run one at a time: the JDBC driver build writes into the source tree's
# cubrid-jdbc/output, which every build tree of the worktree shares. Call it first in the subshell that builds;
# the lock ends with that subshell.
ws_build_lock () {
    exec 9>"$(git -C "$1" rev-parse --absolute-git-dir)/cubrid-build.lock" || return 1
    flock -n 9 || { echo "waiting for another build of $1"; flock 9; }
}
