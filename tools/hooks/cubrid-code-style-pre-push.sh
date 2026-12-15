#!/bin/bash
# git pre-push hook for the CUBRID engine repository (installed by `just install-engine-hooks`).
# Blocks a push whose branch carries a C/C++/Java file the CI code-style job would reformat
# (.github/workflows/check.yml + codestyle.sh: GNU indent 2.2.11, astyle 3.1, google-java-format 1.7).
# Like CI it checks the whole content of every file changed since the merge-base with origin/develop,
# at the pushed commit (not only the branch's hunks: CI fails on any unformatted line of a changed file); it reads blobs from git and pipes them through the formatter, so neither the
# work tree nor any temp file is touched. Bypass: CUBRID_SKIP_STYLE=1 git push ...
set -u

if [ "${CUBRID_SKIP_STYLE:-}" = 1 ]; then
  echo "cubrid-code-style: skipped (CUBRID_SKIP_STYLE=1)" >&2
  exit 0
fi

base_ref=${CUBRID_STYLE_BASE:-refs/remotes/origin/develop}
indent=${CUBRID_STYLE_INDENT:-/etc/dev4_skeleton/install/bin/indent}
astyle=${CUBRID_STYLE_ASTYLE:-astyle}
java=${CUBRID_STYLE_JAVA:-java}
jar=${CUBRID_STYLE_JAVA_JAR:-$HOME/dev/cubrid-testtools-worktree/develop/.github/workflows/google-java-format-1.7-all-deps.jar}
zero=0000000000000000000000000000000000000000

# the same options as .github/workflows/codestyle.sh; -npro / --options=none keep a stray user profile out
format() {
  case "$1" in
    *.c|*.h|*.i) "$indent" -npro -l120 -lc120 -st ;;
    *.cpp|*.hpp|*.ipp) "$astyle" --options=none --style=gnu --mode=c --indent-namespaces --indent=spaces=2 -xT8 -xt4 \
      --add-brackets --max-code-length=120 --align-pointer=name --indent-classes --pad-header --pad-first-paren-out ;;
    *.java) "$java" -jar "$jar" -a - ;;
  esac
}

need_tool() {
  case "$1" in
    *.c|*.h|*.i) [ -x "$indent" ] || echo "GNU indent 2.2.11 not found at $indent (set CUBRID_STYLE_INDENT)" ;;
    *.cpp|*.hpp|*.ipp) command -v "$astyle" >/dev/null || echo "astyle not found (set CUBRID_STYLE_ASTYLE)" ;;
    *.java) { command -v "$java" >/dev/null && [ -f "$jar" ]; } || echo "java or $jar not found (set CUBRID_STYLE_JAVA / CUBRID_STYLE_JAVA_JAR)" ;;
  esac
}

bad=0
while read -r local_ref local_sha remote_ref remote_sha; do
  [ "$local_sha" = "$zero" ] && continue                          # branch deletion
  case "$remote_ref" in refs/heads/develop) continue ;; refs/heads/*) ;; *) continue ;; esac
  if ! base=$(git merge-base "$base_ref" "$local_sha" 2>/dev/null); then
    echo "cubrid-code-style: no merge-base of $local_ref with $base_ref (fetch origin develop, or CUBRID_SKIP_STYLE=1)" >&2
    exit 1
  fi
  while IFS= read -r -d '' f; do
    case "$f" in *.c|*.h|*.i|*.cpp|*.hpp|*.ipp|*.java) ;; *) continue ;; esac
    if missing=$(need_tool "$f") && [ -n "$missing" ]; then
      echo "cubrid-code-style: $f: $missing" >&2
      exit 1
    fi
    if ! out=$(diff -u --label "a/$f" --label "b/$f (formatted)" \
                 <(git cat-file blob "$local_sha:$f") <(git cat-file blob "$local_sha:$f" | format "$f" 2>/dev/null)); then
      [ $bad = 0 ] && echo "cubrid-code-style: push blocked, CI code-style would fail on these files:" >&2
      bad=1
      printf '\n--- %s (%s) ---\n' "$f" "${local_ref#refs/heads/}" >&2
      printf '%s\n' "$out" | head -n 200 >&2
      [ "$(printf '%s\n' "$out" | wc -l)" -gt 200 ] && echo "... (diff truncated at 200 lines)" >&2
    fi
  done < <(git -c core.quotePath=false diff -z --name-only --diff-filter=d "$base" "$local_sha")
done

if [ $bad = 1 ]; then
  echo >&2
  echo "Fix: run '.github/workflows/codestyle.sh <file>' (indent at $indent) on each file, commit, push again." >&2
  echo "Bypass (only when CI's verdict is known to differ): CUBRID_SKIP_STYLE=1 git push ..." >&2
  exit 1
fi
exit 0
