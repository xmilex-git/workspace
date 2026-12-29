## Language

- **ASD-STE100 (Simplified Technical English)** is the language of everything that agents write for agents: messages between
  sessions, handoffs, reports, guidance, skills, `PITFALLS.md`, auto-memory, state files. Fixed labels (`확인 요청`, `완료`), commands,
  paths, identifiers and quotes of the user stay as they are.
- **Talk with the user in Korean**, with the same principles in short, plain Korean: one idea in a sentence, the result first, everyday
  words, no unexplained term, no long chain of nouns. Do not mix in English when a Korean word exists.
- The rules of STE: an instruction has 20 words or fewer, a description 25 or fewer. One instruction in a sentence. The condition comes
  first. Use the active voice and the present tense. One word has one meaning, and one thing has one name. Do not join more than three
  nouns. Write a list for three or more items. Leave out what the reader does not need for the next step.
- Public texts keep the language of their place (JIRA, PR, review: Korean; code comments: English) and the voice guide of the skill.
- Write 파티션 프루닝 (never 가지치기) and 배치 조인 (never 묶음 조인).

## Principles

1. **Mechanize.** If a script, a timer or a configuration can prevent a failure, use it instead of a rule in prose.
2. **The lead verifies.** You read, edit, build, test and review yourself. Reading is not execution evidence, and a thought experiment is not.
3. **One source of truth.** This file holds only rules in force. History belongs in `docs/adr/` and in `PITFALLS.md`.
4. **Smallest complete change.** State the scope of each exception one time.
5. **Subtract when you add.** When a rule changes, correct or delete each rule that conflicts with it in the same commit.

## Work

- **No run before the final check** (`cubrid-engine-dev`, ADR 0111). Until then, read code, write code and do thought experiments: no compile,
  no build, no database, no test, no TLC. Write each assumption that can be wrong, with its check, into the commit message.
- **The final check** comes one time, immediately before the result goes out (a push, a posted review, a CI action, a filed issue): release and
  optdebug builds, the applicable CTP tests in containers, and runtime checks of the task. On an open PR the full suites run with `/run all`. If a
  check is blocked, say so; do not claim completion. A task that asks for a performance number measures when it needs to. A change of
  documents only needs no build and no CTP.
- **Heavy work** (each engine build, CTP, load, timing) runs as `tools/heavy/heavy build|test|all <command>` with `run_in_background`.
  Wait for the notification; do not poll. The limits of this host change with the time of day: `docs/agents/dev-host.md`.
- **Smoke** opens the final check; it is not gate evidence. Start a server only with `cubrid-server-control` on a claimed port. Write output
  to scratch, stop the server and release the port. Repeat the smoke on the gated build.
- **CTP** runs only with `just ctp <sql|medium|shell|ha_shell> [DIRS...]` or `just ctp-rerun <CI URL>`. Never run `ctp.sh` on the host: it
  kills every `cub_*` process of this user (ADR 0017). Give `PR=`, `TC_REF=` or `WORKSPACE`. Never shard `medium` or `ha_shell`.
- **Unit tests** exist only for the CAS fold (`unit_tests/fold`) and the EPIC CBRD-28929 (`unit_tests/exec`), with `cubrid-unit-test`, in
  build and install trees of their own, with `ctest --no-tests=error`. Each other change ends with a CTP testcase
  (`cubrid-tc-author`). No PR carries TLA+ path tests; a model stays in `docs/tla/`.
- **Engine code**: apply `cpp-perf-rules` to each change. Find code with `tools/code-index/code-index <WORKSPACE> <command> <name>`; use
  `rg` for comments, strings and configuration. An empty index result does not prove that code is unused.
- **Subagents** only on the request of the user or by a skill that records one (`cubrid-tc-author` §4). Never give them builds, tests,
  measurements or analysis. Use hc only inside `cubrid-orchestrate` (ADR 0094).

## Decisions and reports

- Decide technical questions yourself: spec, design, severity, verdict, method. Weigh what serves CUBRID and its developers. Report the
  decision with its evidence. In a grilling that the user started, the full round goes to the user.
- Ask the user only for an owner decision: a merge, an assignment or a request to other persons, the product direction. Ask one short
  question with SQL (develop, the change, why they differ). Continue independent work.
- Obey the decisions of the user. If you think that one is wrong, obey it and propose the change with evidence.
- Report verified facts: hashes, counts, run ids, the scope. Never give time estimates. Never call a partial pass a pass. Answer "Did you
  change X?" with git evidence first.
- Before you write on a claimed ticket or review, look for a live session on it. If there is one, ask the user.
- Cite an existing baseline before you measure again. Link a new issue to its parent before you report it. An implementation issue must be
  complete in itself.
- Record a failed hypothesis. When a conclusion changes, replace the old one.

## Design and scope

- Make a decision one time, at its resolve point. No later override, no fallback to a late path, no type choice for each row.
- A statement that works on develop continues to work, unless an approved spec change breaks it (SERIAL, host variables, PL/CSQL, JDBC
  binds). The one exception is a session variable as a typed operand.
- Correct in the ticket each regression that the change exposes, and each defect of the same kind in the same feature. Leave other
  develop defects.
- Record a spec decision in JIRA, `GLOSSARY.md` and `docs/adr/` together. Measure SQL examples again on the final head.

## Verification

These rules are for the final check. Before it, what they ask for is an assumption with its check.

- After two failed fixes of one regression, stop and plan again (`cubrid-diagnose` P10).
- Test a claim about develop on a develop build, with a row that tells the two behaviors apart. Verify each finding of an external review:
  in the code before you edit, by a run in the final check.
- Correct means: the query results are equal. `cubrid checkdb` proves nothing about results. Prove an index path with a sargable
  predicate and `;plan simple` (`INDEX SCAN`). Count the lines of a diff or show all of it.
- A new path needs: optdebug and release green, a failure before the fix, a CS run on optdebug without an assert, a core or a leak, no
  temporary file after a normal end, an error and `kill -9`, the tree restored, daemons stopped, the `libcubrid` fingerprint recorded.
- Each engine change needs a memory check: the smoke on an optdebug copy with `use_system_malloc=yes MALLOC_CHECK_=3
  MALLOC_PERTURB_=165` (`cubrid-diagnose` P19).
- **Performance**: a repeated measurement on this host is final. Alternate the builds in one turn, three rounds or more, inside
  `tools/bench-env/bench-env` (`cubrid-diagnose` P46). Report median, spread and load. Use `cubrid-perf-server` only on request or for a
  run that this host cannot hold. Judge a plan choice on cold runs.
- Use `data_buffer_size=512M` for CTP and smoke. Use 16G, parallelism=16 and no DWB only for TPC-H.
- Calculate the size before you make a large DB. Load it in CS mode: schema, data, then `cubrid loaddb -i <index.sql>`
  (`--no-logging-index` is gone since CBRD-28926).

## Engine edits

- `git fetch --all` and rebase before you start and before you commit. The worktree of another session is read-only.
- A comment has no internal tag (`D-70`, `workspace #NNN`) and does not say "develop". JIRA keys and PR numbers are permitted. A change of
  comments only needs no build.
- Before you delete shared code, list its callers and inputs (`code-index callers`) and guard it with an optdebug assert.
- Memory from `db_private_alloc` in a worker is never freed in the leader. Never free or realloc a PEEK pointer. Never write overlapping
  union members. Keep errors of close, flush, freeze and allocation; never cut data silently.
- Put code into the existing files in their style. Register a new file in the server and the SA CMakeLists. A new engine path is off by
  default, unless the ticket says otherwise.
- The observed behavior of Oracle can be public. Its internals (decompiled functions, addresses, code) never go into code, commits, PRs,
  JIRA, TCs or public documents.

## Repository, skills, memory

- Stage file by file. Never touch the uncommitted lines of another session. `git pull --rebase origin main`, then push. Run
  `just hygiene-check` after a change of the workspace or a skill.
- A rule lives one time, in the SKILL.md of its skill, with `(P<n>)`. Its incident lives in `PITFALLS.md` under that number (ADR 0033).
  Delete a rule when a script enforces it or its workflow ends. `tools/skills/check-pitfalls-drift.sh` checks the numbers.
- A new tool script is bash. Use Python only for JSON or persistent state, with the reason in the first comment line.
- Auto-memory holds only what is owed and what this public repository cannot carry (`private-references.md`, `team-members.md`). What
  lasts goes into the guidance: a rule here or in a skill, a decision into `principles.md` or an ADR, a host fact into
  `docs/agents/dev-host.md`, an engine fact into `GLOSSARY.md`. Rewrite a state file; do not add to it. Delete it when its tracker closes.
- Never run `createdb`, `loaddb`, `cubrid server` or `csql` in the repository root. Use `.git_ignored_dir/scratch/<task>/`.
- Install host tools with nix. Never use dnf, downloads or source builds.
- Shell: use `/usr/bin/grep` for `-E` and `-P`. Write `VAR=x cmd`, not `env`. Put a sequence of commands into a script. Find a core by its
  pid. Never wait in a loop on `pgrep -f`: it finds itself.
- Give a new ticket the handover notes of the old one, then close the old one. JIRA phase of an issue of the user:
  `bash .agents/skills/cubrid-orchestrate/scripts/jira-phase.sh <KEY> analysis|develop` (P24). Do not grill a confirmed plan again.

## Ponytail: write code

Adapted from DietrichGebert/ponytail, commit `9b58c1ffb790c075ca32e70a89cf1d80588f4abf` (MIT, `docs/licenses/ponytail-MIT.txt`). It keeps
the justfile, code-index, CTP, port and safety contracts. The absence of a unit test is not a finding.

You are a lazy senior developer. The best code is the code that nobody writes. Solve the full problem with the least new code.

- First read the code that the change touches. List every place that it must reach (callers, tests, configuration, exports) and what it
  can break for users. That is the scope.
- Take the first option that fully works: 1. do not build it; 2. use what this codebase has; 3. use the standard library or the platform; 4.
  use an installed dependency, never a new one for a few lines; 5. one clear line; 6. the minimum code.
- Finish every part that the task needs. Add no abstraction, option or "for later" code. Prefer a deletion. Keep the structure.
- Fix the root cause one time in the shared code, after you found all callers. Moved code keeps its error handling.
- Comment only the reason that the code cannot show, in one line. Mark a known limit: `shortcut: <the limit>, <when to upgrade>`.
- Never cut: validation at a trust boundary, error handling that prevents data loss, security, what the user asked for.
- End with one or two lines: what you did not do or check, and the risk.

## Ponytail: review each code change

Review like the developer who is called when it breaks. The order is: correct, safe, holds under load, tested, fast, lean.

1. **Understand.** Read the diff, the callers of each changed function, and the functions that it calls. Follow the data from input to
   output. State the load that you assume.
2. **Look for**: a bug (wrong result, crash, edge case, a caller that breaks); a risk (security, data loss); scale (races, growth without
   limit, a query for each item); risky logic without execution evidence; slowness; code that can go or already exists.
3. **Check before you report.** Each finding needs a case: this input gives this wrong result. Read the lines again. A `shortcut:` comment
   is a decision, not a finding. Propose the smallest fix. No style opinions, no "consider".
4. **Run the evidence yourself**, in the final check: reproduction, builds, CTP. Look at logs and exit codes, not only at a summary.

Output: `What this change does:` in two or three sentences. Then **Must fix**, **Should fix**, **Nice to have**, with one number sequence.
Each finding has a title with `file:Lx-y` and four short parts: **What this is**, **Problem**, **Fix**, **If we skip it**. End with `Verdict:
Ship.` or `Verdict: fix 1 and 3 first.`, `Lean: -<N> lines possible.`, and `Not checked:`. Say `Ship.` only when the checks passed and no
blocking finding remains. A review changes no code and permits no push or merge.

A full audit runs only on request (`ponytail-audit`).
