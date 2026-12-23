If the current environment is not Rocky Linux 8, connect with `ssh cubrid@192.168.6.35` and work in `~/dev/workspace` on that host. If SSH connection fails, follow the [forticlient-reconnect skill](/Users/song-ilhanmacmini/.codex/skills/forticlient-reconnect/SKILL.md) to restore the VPN, then retry SSH and continue there.

# AGENTS.md — CUBRID Tooling Repo

This repository is a **portable, standalone bundle of the CUBRID development tooling** —
the agent skills, harness config, and helper recipes used when working on CUBRID — extracted
from the main `cubrid` engine checkout so they can be deployed on their own (e.g. on a remote
GNU/Linux build host) without dragging along the database source tree.

It is **not** a CUBRID engine checkout. There is no `CMakeLists.txt`, no `src/`. If you are
looking for engine code, you are in the wrong directory.

## Skills

Every skill is a markdown prompt under `.agents/skills/<name>/SKILL.md`. Harnesses discover
skills via `.claude/skills/`, where each entry is a **relative symlink** back into
`.agents/skills/`.

Skills the team no longer uses sit in `.agents/skills-disabled/` with no `.claude/skills/` link, so no harness finds them.

`.agents/skills/` is the single source of truth; never edit a skill "through" the symlink as
if it were a separate copy. To add a skill, create it under `.agents/skills/` and add the
matching relative symlink under `.claude/skills/`.

## The `$WORKSPACE` convention

Because this repo is deployed *separately* from the CUBRID checkout it operates on, the current
working directory is this tool repo — **not** the CUBRID source tree. Skills that read or write
files inside a CUBRID checkout therefore cannot rely on the cwd. They **hard-require** the target
checkout to be passed explicitly as the first argument:

```bash
WORKSPACE="${1:?WORKSPACE required (pass the target CUBRID checkout)}"
```

There is **no cwd fallback** — passing the wrong directory silently is worse than failing loudly
on an unattended remote run. The only skill that hard-requires `$WORKSPACE` is:

- **cubrid-server-control** — starts/stops the CUBRID server living in `$WORKSPACE`.

`ctp-run` keeps each run's evidence (console logs, CTP results, composed confs) on the NVMe home disk at
`/home/<user>/ctp-run-out/<tooling-repo>/` with cores on the HDD under `/bench/hdd/core/ctp/<run>/`, prunes the shard working copies when the run ends, and `just ctp-prune`
deletes old runs after their evidence was read (see its skill); it takes the install to test via `BUILD=`
(default `$CUBRID`) and needs `WORKSPACE` only to infer the testcase ref from the engine branch.
`cubrid-deps-check` also takes the workspace as its first argument (it diagnoses a checkout's
build/test dependencies). The other skills are workspace-agnostic or operate on fixed
infrastructure and take no `$WORKSPACE`.

## Code lookup in an engine worktree

Look up engine code with `tools/code-index/code-index <WORKSPACE> <command> <name>` first — it
answers from a build-free index of the task worktree that refreshes itself before every query:

| Question | Command |
|---|---|
| where X is defined (function, macro, type, member, enumerator, grammar rule, Java class) | `definition X` |
| X's source with line numbers | `body X` |
| a file's contents with line ranges | `outline <path>` |
| who calls X, from which function | `callers X` |
| every use of X | `references X` |

Every hit carries `{server,sa,cs}` — the libraries that compile its file — and `[...]`, the `#if`
conditions around it (e.g. `[#else of !defined(NDEBUG)]`); read both before following a call into
server code. Reach for rg when the target is a comment, a string, a regex, or a name code-index
reports as not found.

## House rules

- **Never write scratch to `/tmp` or `$TMPDIR`** (tmpfs-backed, OOMs). Keep CTP runs under `/home/<user>/ctp-run-out/<tooling-repo>/` and all other scratch/probe DBs under `.git_ignored_dir/scratch/<task>/`.
- **Keep the repository root clean**: never run `cubrid createdb`, `cubrid loaddb`, `cubrid server`, or `csql` with the repo root as cwd — always `cd` into a subdir under `.git_ignored_dir/scratch/<task>/` (or pass explicit non-root volume/log paths) so DB volumes, `*_cubridlog_*.err`, `csql.err`, and `core.*` never land in the repo root.
- **Never commit generated or local artifacts**: `.git_ignored_dir/`, `.claude/locale/*.so`, `__pycache__/`, `*.pyc`, and stray root files are git-ignored. Run `just hygiene-check` to verify cleanliness and skill drift.
- **`rm -rf` takes only literal absolute paths** written out in full in the command — no variables (not even `${X:?}`), no globs, no command substitution, no loops or `xargs`. List multiple targets literally; for rootless-overlay dirs plain `rm` cannot remove, use `podman unshare rm -rf <literal path>`.
- Read `.agents/AGENTS.md` (symlinked as `.claude/CLAUDE.md`) for operating principles, verification gates, and coding/review rules.

## The host

`docs/agents/dev-host.md`: CPU and memory limits by the time of day, disks, cores, timers that delete files, benchmark data.

## Agent skills

### Issue tracker

Issues are tracked as GitHub issues in `xmilex-git/workspace` (this repo's own remote; `gh` infers it). See `docs/agents/issue-tracker.md`.

### Triage labels

Default vocabulary — `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context — `GLOSSARY.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.
