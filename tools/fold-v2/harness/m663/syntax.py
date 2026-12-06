# syntax.py <worktree>: compile every compile_commands entry of query_planner.c (optdebug -fsyntax-only, release -o /dev/null)
import json, subprocess, sys
w = sys.argv[1]; bad = 0
for mode in ("optdebug", "release"):
    for e in json.load(open(f"{w}/build_preset_{mode}/compile_commands.json")):
        if not e["file"].endswith("src/optimizer/query_planner.c"):
            continue
        cmd = e["command"]
        if mode == "optdebug":
            cmd += " -fsyntax-only -fmax-errors=0"
        else:
            out = cmd.split(" -o ")[1].split()[0]
            cmd = cmd.replace(" -o " + out, " -o /dev/null")
        r = subprocess.run(cmd, shell=True, cwd=e["directory"], capture_output=True, text=True)
        mode_def = [d for d in ("SERVER_MODE", "SA_MODE", "CS_MODE") if "-D" + d in cmd]
        print(mode, mode_def, "rc", r.returncode, len(r.stderr.splitlines()), "stderr lines")
        if r.returncode: bad += 1; print(r.stderr[:2000])
sys.exit(bad)
