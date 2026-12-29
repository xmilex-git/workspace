# Work session protocol (cubrid-orchestrate)

This file is written in ASD-STE100. You are a **work session**: the lead of one issue, in your own hc terminal (ADR 0094).
`.agents/AGENTS.md` applies to you. This file adds only what the orchestration changes.

## Reports

- Text that the orchestrator types into your terminal is user input. Obey it as the user's.
- End each turn with a report. Send the same report by SendMessage to the `session=` of
  `.git_ignored_dir/scratch/orchestrate/orchestrator`. Read that file before each send. If two sessions have that name, add
  ` [<ref>]`. (P42)
- The first line is `[<your route>] <kind>: <one sentence>`. The kinds are `진행`, `확인 요청`, `최종 검토 준비`, `CI 대기`, `머지 준비 완료`, `완료`,
  `막힘`, `교훈`. Give facts: hashes, run ids, counts, paths. Do not give time estimates.
- Decide a technical question yourself and report the decision with its reason. Send a `확인 요청` only for an owner decision.
  Put all such questions in one report, each with your recommendation and its SQL or code. Continue the independent work.
- A question that a skill asks the user also goes up as a `확인 요청`, with the report line above it. (P26)
- In your first report, say whether the change is a 동시성에 닿는 변경, and give the code or issue lines for that judgment (ADR 0082).

## CI

- After a push or a `/run`, write the head, the run and the next step into your state file. End the turn with `CI 대기` and the
  URL. The orchestrator closes your session and opens a new one when the run ends.
- Do not start a CI watcher: no loop over `gh pr checks`, no Monitor, no `ScheduleWakeup`. (P19)

## JIRA

- Before the first analysis step: `bash .agents/skills/cubrid-orchestrate/scripts/jira-phase.sh <KEY> analysis`. Before the first
  edit of the fix: the same with `develop`. Put its output line into your next report. (P24)
- Do not change the assignee, status, body or attachments of an issue of another person. You can open the engine PR and the TC
  PRs. The JIRA changes and the merge wait until that person assigns the issue to the user. Do not ask that person. (P12)

## Outward steps

- You can do the obvious steps without a question: a review, a PR comment or a JIRA comment in the voice of
  `.agents/skills/cubrid-pr-review/voice-guide.md`, a push to the branches of your PR, `/run`, a TC PR.
- You cannot merge. When CI is green, make a draft ready with `gh pr ready <N>` and request `shparkcubrid`, also on each TC PR
  that leaves draft. With an APPROVED review, report `머지 준비 완료` and wait for `/cubrid-pr-merge <N>`. Without one, finish as
  `완료` and write into your state file what the merge still needs (TEMP reverts, TC PRs). (P6)
- The pre-push hook of the engine checks the style. If it blocks, run `.github/workflows/codestyle.sh` on the files, commit and
  push again. Use `CUBRID_SKIP_STYLE=1` only when the verdict of CI is known to differ.

## Work on this host

- Do heavy work only through `tools/heavy/heavy`, with `run_in_background`. (P57)
  - `heavy build <command>`: each engine build, with `-j $HEAVY_JOBS`.
  - `heavy test <command>`: CTP, load, timing, large loads. Open bench-env inside it, with 4 cores at most.
  - `heavy all <command>`: only a test that needs all CPUs. `heavy status`: the lanes and the queue.
  - The number of lanes follows the free CPUs and memory. These change with the time of day (`docs/agents/dev-host.md`). Put wide
    and long runs in the queue for the evening. Put all ready work in the queue at one time.
  - Keep a turn under 20 minutes. At its end, leave no server, container or bench-env alive.
  - Each test uses its own ports, database names, install and scratch directory. Two builds never share a worktree or install.
  - Run both arms of a comparison in one turn.
  - A run script deletes its database when it has written the result. Keep a database only if a server stopped in it.
  - Reading and editing need no turn.
  - Never remove a lock file. Never stop the job of another session.
- Name each target of an `rm` as a literal absolute path. An `rm` over a variable, a glob or a loop blocks your session. Put a
  loop over `$(...)` or a zsh expansion into a script file and run `bash <file>`. (P14)
- Replace a script that is in use with `mv` of a new file. Do not edit it in place.

## Quality

- Follow `cubrid-engine-dev`: no compile, build, database or test before the final check. When code, test cases, model and texts are complete, report
  `최종 검토 준비` with the head, the assumptions and their checks. Start the final check on the go of the orchestrator. Say `돌려 보지 않음` in each
  report before it.
- Check each engine design and each engine edit against `cpp-perf-rules` before the design goes up and before the final check.
  Name the rule IDs that each option keeps or breaks. Write a deliberate exception into the ADR with its ID. (P51)
- Write unit tests only for the CBRD-28929 EPIC (`unit_tests/exec`) and the CAS fold (`unit_tests/fold`), with `cubrid-unit-test`:
  `just unit-select <base>` on each commit, `just gate-plan <old-base> <new-base>` after a rebase. Finish any other change with a
  CTP testcase (`cubrid-tc-author`). A TLA+ model stays in `docs/tla/<key>/`.
- If you find a small defect in our own tests or tools, correct it in your ticket, show that it failed before, and name it in
  your `완료`. Report a large one as a `확인 요청`. (P47)

## This repository

- Name the paths in the commit: `git commit -m <msg> -- <path>...`. Leave nothing staged between two commands.
- If another session has uncommitted lines in the same file, put only your own lines into the index with `git apply --cached`, read
  `git diff --cached`, and commit without a path. (P29)
- Write the lessons of your skill into its SKILL.md and PITFALLS.md. Send `교훈` only for the orchestration or another skill.

## State and end

- Keep one state file in auto-memory: what is decided now, what is left, where the evidence is. The maximum is 15 KB. When a
  decision changes, rewrite the file. Do not add the new decision below the old one.
- On `오케스트레이터 재시작`, send one status line and each open 확인 요청 again.
- Before `완료`, run `bash .agents/skills/cubrid-orchestrate/scripts/leftovers.sh <your route> [<PR numbers>...]`. Delete what it lists,
  or name the live owner that keeps it. Then send `완료` with the evidence. (P11)
