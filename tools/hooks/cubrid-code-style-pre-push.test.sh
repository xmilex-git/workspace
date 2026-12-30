#!/bin/bash
# Test of cubrid-code-style-pre-push.sh on a scratch origin + clone. Prints ok/FAIL per case; exit 1 on any FAIL.
set -u
here=$(cd "$(dirname "$0")" && pwd)
hook=$here/cubrid-code-style-pre-push.sh
s=$here/../../.git_ignored_dir/scratch
mkdir -p "$s"
T=$(mktemp -d "$s/code-style-pre-push-test.XXXXXX")
trap '[ -n "${KEEP:-}" ] || rm -rf -- "${T:?}"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

git init -q --bare -b develop "$T/origin.git"
git init -q -b develop "$T/w" && cd "$T/w" || exit 1
git remote add origin "$T/origin.git"
echo base > README && git add README && git commit -qm base && git push -q origin develop
git fetch -q origin
ln -s "$hook" .git/hooks/pre-push

bad_c='int main(){if(1){return 0;}}'
bad_cpp='namespace n{class A{public:int f(){return 1;}};}'
bad_java='class A{int f(){return 1;}}'
fmt_c() { printf '%s\n' "$bad_c" | /etc/dev4_skeleton/install/bin/indent -npro -l120 -lc120 -st; }
fmt_cpp() { printf '%s\n' "$bad_cpp" | astyle --options=none --style=gnu --mode=c --indent-namespaces --indent=spaces=2 -xT8 -xt4 \
  --add-brackets --max-code-length=120 --align-pointer=name --indent-classes --pad-header --pad-first-paren-out; }
fmt_java() { printf '%s\n' "$bad_java" | java -jar "$HOME/dev/cubrid-testtools-worktree/develop/.github/workflows/google-java-format-1.7-all-deps.jar" -a -; }

fails=0
# case <expected rc> <name> <branch> [env...] : commit staged on a fresh branch off develop has been made by the caller
push() {
  local want=$1 name=$2 br=$3; shift 3
  /usr/bin/env "$@" git push origin "$br" >"$T/out" 2>&1; rc=$?
  if { [ "$want" = 0 ] && [ $rc = 0 ]; } || { [ "$want" != 0 ] && [ $rc != 0 ]; }; then echo "ok   $name (rc=$rc)"
  else echo "FAIL $name (rc=$rc)"; sed 's/^/     /' "$T/out"; fails=$((fails+1)); fi
}
branch() { git checkout -q -b "$1" develop; }
commit() { git add -A && git commit -qm "$1"; }

branch bad-c;      mkdir -p src; printf '%s\n' "$bad_c" > src/a.c; commit bad
push 1 "badly styled .c is rejected" bad-c
/usr/bin/grep -q 'src/a.c' "$T/out" && echo "ok   rejection names the file and shows its diff" || { echo "FAIL rejection output lacks src/a.c"; fails=$((fails+1)); }
git ls-remote --exit-code origin refs/heads/bad-c >/dev/null && { echo "FAIL rejected branch reached origin"; fails=$((fails+1)); }
push 1 "CUBRID_SKIP_STYLE=1 does not bypass" bad-c CUBRID_SKIP_STYLE=1

branch good-c;     mkdir -p src; fmt_c > src/a.c; commit good
push 0 "formatted .c passes" good-c

branch fixup;      mkdir -p src; printf '%s\n' "$bad_c" > src/a.c; commit bad; fmt_c > src/a.c; commit fix
push 0 "bad commit fixed by a later commit passes (pushed tip is checked)" fixup

branch nofiles;    echo doc > README; commit doc
push 0 "push with no changed source file passes" nofiles

branch space-bad;  mkdir -p 'src/my dir'; printf '%s\n' "$bad_c" > 'src/my dir/a b.c'; commit bad
push 1 "badly styled file with spaces in its name is rejected" space-bad
branch space-good; mkdir -p 'src/my dir'; fmt_c > 'src/my dir/a b.c'; commit good
push 0 "formatted file with spaces in its name passes" space-good

branch bad-cpp;    mkdir -p src; printf '%s\n' "$bad_cpp" > src/a.cpp; commit bad
push 1 "badly styled .cpp is rejected (astyle)" bad-cpp
branch good-cpp;   mkdir -p src; fmt_cpp > src/a.cpp; commit good
push 0 "formatted .cpp passes" good-cpp

branch bad-java;   mkdir -p src; printf '%s\n' "$bad_java" > src/A.java; commit bad
push 1 "badly styled .java is rejected (google-java-format)" bad-java
branch good-java;  mkdir -p src; fmt_java > src/A.java; commit good
push 0 "formatted .java passes" good-java

branch del;        git rm -q README; commit del
push 0 "deleted files are not checked" del

git checkout -q develop; printf '%s\n' "$bad_c" > dev.c; commit dev
push 0 "push to develop itself is not checked" develop

git checkout -q bad-c
git push -q origin --delete good-c && echo "ok   branch deletion passes" || { echo "FAIL branch deletion"; fails=$((fails+1)); }

[ $fails = 0 ] && echo "ALL PASS" || { echo "$fails FAIL"; exit 1; }
