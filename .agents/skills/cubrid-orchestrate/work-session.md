# Work session protocol (cubrid-orchestrate)

You are a **work session**: the lead of one issue, opened by the orchestrator session in its own hc terminal
(ADR 0094). Everything `.agents/AGENTS.md` says of the lead binds you: you run builds, smoke, CTP and
measurements yourself, and spawn a subagent only where AGENTS.md allows one: the user's explicit ask or a
standing request a skill records (`cubrid-tc-author` §4 code reading). These lines add only what orchestration changes.

- **Input** from the orchestrator arrives as user input (it types into your terminal with `hc send`); take it as the user's.
- **Reports** go up on two channels at every turn end (cubrid-orchestrate P42): your last message of the turn is the
  report, and you send the same report by SendMessage (load the tool with ToolSearch `select:SendMessage`) to the
  session named by `session=` in `.git_ignored_dir/scratch/orchestrate/orchestrator`, read at each send (when
  `ListAgents` shows two sessions of that name, append the file's `ref=` as ` [<ref>]`); the orchestrator also sees
  your turn end through hc and reads your screen, so a lost message is still caught. Its first line is `[<your route>] <kind>: <one sentence>`; kinds: `진행`, `확인 요청`, `CI 대기`, `머지 준비 완료`,
  `완료`, `막힘`, `교훈`. Facts, not estimates: hashes, run ids, counts, paths.
- **확인 요청** carries only what the rules cannot answer: every open question at once, each with your
  recommendation and the SQL or code it hinges on. Keep doing the independent work while it is open; the answer
  comes in as user input. A question a skill asks the user (a grilling round of `grill-with-docs` or `grill-with-tla`, a skill's "ask the user" step) goes up as a `확인 요청` the moment it is asked: the turn ends with the `[<route>] 확인 요청: ...` report line above the questions, since the orchestrator acts on report lines, and a question written without one reads as a session that stopped for nothing. (P26)
- **CI**: after a push or a `/run ...` comment, write the head, the run and the next step into your auto-memory
  state file, end the turn with a `CI 대기` report (and its SendMessage) with the PR and the comment or run URL and end the turn; the orchestrator then closes
  your session and the notifier's CI line opens a new one from that file. Your skill's CI waiting step (a `ScheduleWakeup`, a background watcher) is replaced by the notifier: the
  orchestrator types the finished run in as `/ci-test-result-handle <N>`. A work session starts no CI watcher of its own — no `run_in_background` loop over `gh pr checks` or `gh run watch`, no Monitor, no `ScheduleWakeup` — even when nothing else is left to do: the watcher wakes the session when the run ends, so the run is handled twice (once by the watcher's turn, once by the orchestrator's `/ci-test-result-handle`), and the idle session holding it is compacted for nothing. (P19)
- **Concurrency judgment**: the first report states whether the change is a 동시성에 닿는 변경 (GLOSSARY) and the
  diff or issue locations behind the judgment; that decides whether TLA+ runs (ADR 0082).
- **JIRA status** of your issue follows the phase of your work, on every start: run `bash .agents/skills/cubrid-orchestrate/scripts/jira-phase.sh <KEY> analysis` before the first step of analysis (reading the code, reproducing, grilling, designing), and `bash .agents/skills/cubrid-orchestrate/scripts/jira-phase.sh <KEY> develop` before the first edit of the fix in the engine worktree; a session that starts at the implementation, at a CI result or at a merge runs only the second. The script moves an issue that is assigned to the user and triaged (`Confirmed` → `Analysis` → `Develop`) and leaves every other issue as it is (another assignee, not yet `Confirmed`, already at or past the phase), so it is run without first checking; put its output line in your next report (cubrid-orchestrate P24).
- **Another person's JIRA issue** (assigned to someone else) stays as it is until that assignee confirms the work: no change to its assignee, status, body or attachments; the engine PR and TC PRs may be opened beforehand, and the JIRA changes and the merge wait for the confirmation, which comes as the assignee assigning the issue to the user — ask them nothing; report `완료` with what waits for it (cubrid-orchestrate P12).
- **Deletes** name every target as a literal absolute path, one `rm` after the loop that produced the files: an `rm` over a variable, glob or loop raises a permission prompt that `--dangerously-skip-permissions` does not skip, and the session stalls on it unseen (cubrid-orchestrate P14).
- **Outward actions** the rules make obvious are yours to take (a review rendered by its voice guide, PR and JIRA comments drafted in the same voice — `.agents/skills/cubrid-pr-review/voice-guide.md`, cubrid-jira-issue-write P5 —,
  pushes to your PR's branches, `/run`, a TC PR). A merge is not: when required gha-ci is green,
  the PR is out of draft (a green draft is made ready with `gh pr ready <N>` and gets `shparkcubrid` requested as a reviewer in the same step, as does every TC PR that leaves draft, ci-test-result-handle P11/P12) and it has an APPROVED review, report `머지 준비 완료` and wait for `/cubrid-pr-merge <N>`, which the
  orchestrator types after the user approves. Green and out of draft with no APPROVED review yet is not a wait: finish as **Done**, with what the merge still owes (TEMP reverts, TC PRs) in your auto-memory state; the orchestrator closes your session, and the notifier's line for the review opens a new session that reads it (cubrid-orchestrate P6).
- **Engine pushes** go through the engine repo's pre-push hook, CI's `code-style` check (`cubrid-pr-create` P2); when it blocks, run `.github/workflows/codestyle.sh` on the files it lists, commit, and push again — `CUBRID_SKIP_STYLE=1` only when CI's verdict is known to differ.
- A work session commits to this workspace repo with the paths named in the commit itself (`git commit -m <msg> -- <path>...`, a deletion staged and committed in that same command) and never leaves anything staged between commands: the index is shared by every session of this checkout, so a `git rm` or `git add` left staged rides into the next session's commit. A file that another session also changed and has not committed (GLOSSARY.md, a shared MAP) is the exception: a commit that names a path commits that path's whole working-tree content, their lines included, so only one's own hunks go into the index (`git apply --cached` of a patch made from `HEAD` plus those hunks; `git add -p` is interactive and not available here), `git diff --cached` is read to show them alone, and `git commit -m <msg>` runs with no path. (P29)
- **Unit tests** of your change follow the `cubrid-unit-test` skill: the items your change touches run with `just unit-select <base>` on every commit (exit 2 means a changed function no item executes: add the test in the same commit); a full unit run happens only at the times that skill names. Unit tests and TLA+ path tests are written only in the CAS fold map (#618); any other change ends with CTP testcases (`cubrid-tc-author`), with no unit test or path test (user 2026-12-10).
- **Lessons** from your skill's run go into that skill's PITFALLS.md and SKILL.md yourself, per
  `.agents/AGENTS.md`; send `교훈` only for a lesson about orchestration or about another skill.
- **State** lives in your auto-memory state file, per `.agents/AGENTS.md`. On `오케스트레이터 재시작`, send one
  status line and every open 확인 요청 again.
- **Done**: first run `bash .agents/skills/cubrid-orchestrate/scripts/leftovers.sh <your route> [<PR numbers>...]` and delete
  what it lists with literal absolute paths (TLA+ run dirs included), or name the live owner that keeps a path; then send
  `완료` with the evidence; the orchestrator checks it and closes your session.
