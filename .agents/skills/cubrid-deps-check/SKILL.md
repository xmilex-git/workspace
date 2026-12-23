---
name: cubrid-deps-check
description: Diagnose whether a CUBRID workspace has the build, test, and per-skill dependencies the CUBRID tooling needs, printing a read-only [OK]/[MISS]/[WARN] report with echoed fix suggestions. Use when setting up a new machine or worker, before a build/test campaign, or when a CUBRID skill fails and you need to know which prerequisite is missing.
---

# CUBRID dependency check

The script reads only. It creates no file and runs none of its `fix:` suggestions. Run it from the root of this repository, and give the CUBRID checkout as the first argument:

```bash
.claude/skills/cubrid-deps-check/scripts/check.sh <CUBRID checkout>
```

It prints one `[OK]` / `[MISS]` / `[WARN]` line for each item, a `fix:` line where one is necessary, and `Summary: N OK / M MISS / K WARN`.

- **MISS** blocks a build or each code lookup: the source tree, `cmake`, `ninja`, `gcc`, `g++`, `just`, the code-index tools (`just code-index-install`). Correct every one first.
- **WARN** is optional or for one skill: the runtime, CTP, testcases, manual, `podman`, `gh`, `uv`, `cubrid-jira`, the locale library. Correct those of the skill that you will run.
- `md-to-presentation` stops without the frontend-design plugin and a Playwright MCP server. `jira` stops without `cubrid-jira`.
- The exit code is 0 also with a MISS. Another exit code means that the check itself failed.

Run it again to confirm.
