If the current environment is not Rocky Linux 8, connect with `ssh cubrid@192.168.6.35` and work in `~/dev/workspace` on that host. If SSH connection fails, follow the [forticlient-reconnect skill](/Users/song-ilhanmacmini/.codex/skills/forticlient-reconnect/SKILL.md) to restore the VPN, then retry SSH and continue there.

# AGENTS.md: CUBRID tooling repository

This repository holds the CUBRID development tools: agent skills, harness configuration, recipes. It is **not** an engine checkout: there is
no `src/` here. Read `.agents/AGENTS.md` (also `.claude/CLAUDE.md`) for the working rules.

## Language

- Agents write for agents in **ASD-STE100** (Simplified Technical English): messages between sessions, skills, guidance, memory.
- Talk with the user in **Korean**, with the same principles: short sentences, one idea in each, the result first, everyday words.
- `.agents/AGENTS.md` "Language" has the rules.

## Skills

- A skill is `.agents/skills/<name>/SKILL.md`. `.claude/skills/<name>` is a relative symlink to it. To add a skill, make both.
- Skills that are not in use are in `.agents/skills-disabled/`, without a link.

## The engine checkout

- The working directory is this repository, not the engine. A tool that works on a checkout takes it as an argument and has no fallback:
  `WORKSPACE="${1:?WORKSPACE required (pass the target CUBRID checkout)}"`. `cubrid-deps-check` takes it first.
- `cubrid-server-control` works on the install in `$CUBRID`. Set `$CUBRID` before you call it.
- `ctp-run` tests the install in `BUILD=` (default `$CUBRID`). It uses `WORKSPACE` only to find the TC ref. It keeps evidence in
  `/home/<user>/ctp-run-out/<tooling-repo>/` and cores in `/bench/hdd/core/ctp/<run>/`. `just ctp-prune` deletes old runs.

## Code lookup in an engine worktree

Use `tools/code-index/code-index <WORKSPACE> <command> <name>` first. It needs no build and refreshes itself.

| Question | Command |
|---|---|
| Where is X defined? | `definition X` |
| What is the source of X? | `body X` |
| What does a file contain? | `outline <path>` |
| Who calls X? | `callers X` |
| Where is X used? | `references X` |

Each hit shows `{server,sa,cs}` (the libraries that compile the file) and `[...]` (the `#if` conditions). Read both before you follow a call.
Use `rg` for a comment, a string, a regex, or a name that the index does not find.

## House rules

- **Never write scratch to `/tmp` or `$TMPDIR`**: they are in memory. Use `.git_ignored_dir/scratch/<task>/`.
- **Keep the root clean**: never run `cubrid createdb`, `cubrid loaddb`, `cubrid server` or `csql` with the root as the working directory.
  Delete a `csql.err` in the root without a question.
- **Never commit** `.git_ignored_dir/`, `.claude/locale/*.so`, `__pycache__/`, `*.pyc` or stray root files. `just hygiene-check` looks for them.
- **`rm -rf` takes only literal absolute paths**: no variable (also not `${X:?}`), no glob, no substitution, no loop, no `xargs`. For a
  directory of rootless podman, use `podman unshare rm -rf <literal path>`.

## Where things are

- The host: `docs/agents/dev-host.md` (limits by the time of day, disks, cores, timers that delete files, benchmark data).
- Issues: GitHub issues of `xmilex-git/workspace` (`docs/agents/issue-tracker.md`). Labels: `docs/agents/triage-labels.md`.
- Domain language: `GLOSSARY.md` and `docs/adr/` (`docs/agents/domain.md`).
