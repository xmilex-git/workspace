#!/bin/bash
# syntax.sh <file>...: -fsyntax-only of each TU with the optdebug flags (server target first), and a real -c -o /dev/null with the release flags
W=/home/cubrid/dev/cubrid-worktree/cas-fold-v2-677
for f in "$@"; do
  for m in optdebug release; do
    python3 - "$W" "$m" "$f" <<'PY'
import json, sys, subprocess, shlex, re
w, m, f = sys.argv[1:4]
cc = json.load(open(f"{w}/build_preset_{m}/compile_commands.json"))
ents = [e for e in cc if e["file"].endswith("/" + f)]
seen = set()
for e in ents:
    cmd = e["command"]
    key = "SERVER_MODE" in cmd, "SA_MODE" in cmd, "CS_MODE" in cmd, re.search(r"-o (\S+)", cmd).group(1).split("/")[0]
    if key in seen: continue
    seen.add(key)
    cmd = re.sub(r" -o \S+", " -o /dev/null", cmd)
    if m == "optdebug": cmd += " -fsyntax-only -fmax-errors=0"
    r = subprocess.run(cmd, shell=True, cwd=e["directory"], capture_output=True, text=True)
    errs = [l for l in r.stderr.splitlines() if "error" in l or "warning" in l]
    print(f"{m} {f} {key[3]} rc={r.returncode} lines={len(errs)}")
    for l in errs[:12]: print("   ", l[:260])
PY
  done
done
