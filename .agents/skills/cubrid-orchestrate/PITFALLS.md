# cubrid-orchestrate — pitfalls

Incidents behind this skill's rules (ADR 0033).

### P3 — a slash command with a handoff block after it does not run
- Rule: A slash command sent with other text after it in one `hc send` arrives as pasted text and does not run, and a `disable-model-invocation` skill (`cubrid-pr-merge`) cannot be started any other way; send the handoff block as one `hc send` and `/<skill> <args>` as a second send of exactly one line.
- Applies at: Handoff step 3, Merge
- Case (2026-12-06, first handoff of the first orchestration): `herdr agent prompt cbrd-28426 "/cubrid-pr-merge https://github.com/CUBRID/cubrid-testcases/pull/4679` + empty line + handoff block`"` reached the session as pasted text; the Skill tool refused `cubrid-pr-merge` ("Ask the user to run /cubrid-pr-merge themselves"), the session changed nothing and reported `막힘`. A second prompt holding only the `/cubrid-pr-merge <URL>` line started the skill (status `working`, reviews and checks being read).
- Source: work session cbrd-28426's `막힘` report

### P4 — a finished self-review tab was left open
- Rule: A session that only reviews the user's own PR (a self-review: nothing posted, the report under `.claude/review/PR-<N>/`) is closed as soon as it reports `완료` and its report file is there; the merge, Resolved and approval conditions are for sessions that own work on the PR.
- Applies at: Closing a work session
- Case (2026-12-06): the user had the four open engine PRs (#8978, #8960, #8938, #8937) self-reviewed in one agy session each. `agy-review-8937` and `agy-review-8978` reported `완료` with their reports written, and the orchestrator left both tabs open because the PRs were neither merged nor Resolved and the user had not approved a close. The user asked why finished tabs were still there; nothing was left for those sessions to do.
- Case (2026-12-11): ws-704, ws-705 and cbrd-28349 (two fold seats and a review) stopped on the same fable quota error (reset in 3 h). The user: "fable 쓰는 쟤네 이제 opus 쓰게 해. 그리고 cas fold 는 2개 이상 병렬로 안돌리게하지않았나?" Six live sessions got `/model opus` (no dialog this time), the three stopped ones were resumed, ws-707 stays paused: the two-seat limit is on fold sessions, not on fable.
- Source: the user's feedback in the orchestrator session

### P5 — a notify line plus its command made the session handle one CI run twice
- Rule: A notify line and its slash command are never sent to a live session as two prompts: the session acts on the line, then runs the command over the same event. When the action is a slash command, send only the one-line command (`/ci-test-result-handle <N>` reads the run itself); send the line verbatim only when the action has no command.
- Applies at: Routing a notification
- Case (2026-12-06, PR #8938 run 47629059345): the orchestrator sent `[notify 전달] [cbrd-28629] CI 실패: ... test_shell 실패` to work session cbrd-28629 and, 4 seconds later, `/ci-test-result-handle 8938` as a second prompt (P3's two-prompt shape, applied where no handoff block was needed). The session triaged the run from the first prompt (suspected flake, `/run rerun` posted) while the command sat queued, then ran the command on the already-handled run and sent a second `CI 대기` report with nothing new. The user: "input이 두번들어간거같은데".
- Source: the user's feedback in the orchestrator session

### P6 — asked the user before closing a session that only waited for approval
- Rule: A session whose work is done and whose PR only waits for a reviewer's approval (`완료` with CI green and no APPROVED review) is closed at once, without asking the user: the approval has no date, its state is in auto-memory, and the notifier's next line for that route opens a new session.
- Applies at: Closing a work session
- Case (2026-12-06, PR #8938): work session cbrd-28629 reported `완료` (review fix `51750a8255`, all gha-ci green on rerun 47634100348, 0 approvals, reviewers beyondykk9 and shparkcubrid requested). The orchestrator asked the user whether to close the tab, because the PR was neither merged nor Resolved. The user: "왜 물어봐? 바로 닫아야지. 승인은 기약이 없어서, approve를 기다리는 경우엔 바로닫도록".
- Source: the user's feedback in the orchestrator session

### P7 — background shells watching the CI of PRs under review
- Rule: The orchestrator never watches the CI of a PR I only review, and a review session's request to be told when such a run ends is answered with "post without it": CI results are routed only for my own PRs, from the notifier.
- Applies at: Routing a notification, Answering a work session
- Case (2026-12-07): review sessions cbrd-28451 (PR #8862) and cbrd-28449 (PR #8855) reported `CI 대기` and asked to be told when the authors' gha-ci runs ended. The notifier tracks CI only for my PRs, so the orchestrator ran `gh run watch 47735552319` and `gh run watch 47735179755` as background shells. The user asked what the two shells were for, then: "리뷰하는 남의 PR의 CI의 통과여부는 리뷰항목이 아냐. 앞으로 이런짓하지마." Both shells were stopped and both sessions told to post at once (cubrid-pr-review P40).
- Source: the user, to the orchestrator session

### P8 — work sessions opened for QA review-result comments
- Rule: A QA reviewer's review-result comment on a JIRA issue is not work: no session is opened for it and nothing is answered, even when a line about one reaches the orchestrator; follow-up TCs are written only when the user asks for them. A QA benchmark report on my issue that names a slowdown of my change past the noise gate and asks for it to be checked is work: a session checks the cause on the code and the report's traces (perf servers when a number decides it), answers on the issue in the voice guide, and opens no PR unless the user decides on a fix.
- Applies at: Routing a notification
- Case (2026-12-07): four `확인 필요` lines reported QA reviewer hikwon's '추가 확인 필요' results on CBRD-28429, 28345, 28243 and 28183. The orchestrator routed them as "확인 필요 on an issue with work" and opened cbrd-28345 and cbrd-28243; they wrote three follow-up TC PRs, JIRA replies and attachment changes, and the PRs later needed review rounds and a merge each. The user had said such comments address the QA assignee, and when the merges came up: "이거는 우리가 대응 안해도된다고 말했자나, 이번 대응은 어쩔수 없지만 다음부턴 보지마. 자기개선 해."
- Case (2026-12-08): Junseok Lee's per-build `JOB 결과입니다` on CBRD-28345 (mine) named 10c (+8.38%) and 19d (+6.63%) past the noise gate, traced them to two large build inputs now running one after the other instead of together, and asked "확인 부탁드립니다" and whether independent builds could overlap. The orchestrator skipped it under this rule and told the user; the user: "저거 순서대로 실행되는 차이로 보입니다. 확인 부탁드립니다 << 이래서 확인은 해야해. 실제 코드수정까지 이어지진 않더라도."
- Source: the user, to the orchestrator session

### P9 — an issue assigned before triage goes to analysis, not to a fix
- Rule: `미확정 배정` opens a session that analyses the situation and does not fix: it reads the issue, its comments, links and history (who assigned it, when, from which status, why before triage), may probe the reported behaviour on a develop build (`cubrid-diagnose`), and reports `완료` with what the issue is, whether it reproduces, and what it waits for — no grilling, design, code change, PR or JIRA write. Its session closes on that report; the fix starts only at the `새 배정` that `Confirmed` brings.
- Applies at: Routing a notification
- Case (2026-12-07): the user asked how CBRD-28684 would be handled once triage moved it to `Confirmed` and assigned it to them, and that an issue assigned in another status be analysed first and not fixed at once ("뭔상황인지 분석부터하게끔, 바로 이슈 해결로 돌입하지 않게끔"). The notifier now sends `미확정 배정` for those (cubrid-orchestrate-notify P5).
- Source: the user, to the orchestrator session

### P10 — a prompt suggestion in a pane read was taken for the user's unsent answer
- Rule: Text after `❯` in a session's input box, as `hc read` shows it, may be Claude Code's prompt suggestion (a dim predicted next input), not something the user typed: the plain-text read drops the color that tells them apart. It is never taken as the user's answer and never submitted (no `hc keys <route> enter`); what a session waits for is the open question in its last report.
- Applies at: Channels
- Case (2026-12-07): asked to get idle sessions moving, the orchestrator read work session cbrd-27590's pane, saw `❯ 1, 2, 3 모두 추천대로 진행해` under the session's three open questions, judged it the user's typed but unsent answer, and sent `herdr pane send-keys <pane> enter` twice; the session stayed idle, so nothing was submitted. The user: "보내지 않은 답 아니야, 색이 다르잖아, 그거 클로드가 추천해주는거임. 앞으로 속지마".
- Source: the user, to the orchestrator session

### P11 — tabs closed on a "cleaned up" report while the session's runs, cores and installs stayed
- Rule: A `완료` that says the host is clean is checked before the session closes: `bash $O/leftovers.sh <route> [<PR number>...]` lists the CTP run and core dirs whose tested install carries the route's or a PR's number and the installs, worktrees and scratch (top level and `scratch/tc-author/`) named by one as a whole number, and the TLA+ run dirs (`scratch/tla/<spec dir>-<stamp>-<pid>`) of the specs under `.claude/review/PR-<N>/tla/` and `docs/tla/`; a spec dir whose name carries no number (the session's report names it) gets its run dirs listed by hand. Whatever is listed goes back to the session to delete, or is named in the report as kept for a live owner. A work session runs the same script itself before its `완료` (work-session.md).
- Applies at: Closing a work session
- Case (2026-12-07): the orchestrator closed ci-47364542508 on a report that said its builds, probe DBs and CTP run and core dirs were deleted, and the user asked "탭만 닫고 정리는 안한거 아냐?". That session's own runs were gone, but the host still held what earlier closed sessions had reported as cleaned: 47 core dirs from 12-07 (14 cores of 2.3–2.5 GB, about 33 GB, mostly cbrd-28243's), CTP run dirs of cbrd-28201, cbrd-28634 and the PR 8855 review, the installs `CUBRID-CBRD-28201` and `CUBRID-CBRD-28345-pre-decf5`, worktree CBRD-28201, and scratch `cbrd28243` (29 GB) and `cbrd28345*` (5.7 GB). The orchestrator had closed each tab on the session's word. A first version of the script matched run ids named in the session's transcripts and listed other sessions' runs that the transcript only mentioned; it now reads the `install=` line of each run's `provenance.txt`.
- Case (2026-12-07): cbrd-28647 reported the PR 8943 review cleaned and, sent back for its 6.3M scratch, deleted that and its round-2 TLC run dirs. The script listed nothing more, but 82 round-1 (12-05) TLC run dirs of the same spec (`archive-hold-20261205-*`, `archive-hold-split-20261205-*`, 35 GB) were still in `.git_ignored_dir/scratch/tla`: tla-check names a run dir after its spec dir, not after the PR, so the script never matched them. It now also lists `<spec dir>-*` for every spec dir under the PR's review dir and the issue's `docs/tla/` dirs; the same check found 27 superseded `redo-diff-body-*` run dirs of the PR 8940 review. A glob of `scratch/tla/*<number>*` added at the same time matched run dirs whose stamp or pid held the digits (`ws-669` listed `CBRD-28345-20261130-165601-2149669`) and was removed; only the spec-dir match stays.
- Case (2026-12-08): for ws-682 the script listed eight 12-02 scratch files of another session whose comment id 4768267710 holds the digits 682, and missed the 20 run dirs of `docs/tla/CBRD-27430-remote` (25 MB), a spec dir with no issue number. It now matches a number only where no digit touches it; the run dirs came from the session's report and went back with the rest.
- Case (2026-12-08): three sessions in a row reported `완료` with their TLA+ run dirs still on disk (cbrd-28627: 79 run dirs of 12-04, 624M; cbrd-28684: 5; cbrd-28629: 9), each sent back once more. Their own cleanup lists named worktrees, installs and CTP runs, never `scratch/tla`. work-session.md now has the session run `leftovers.sh` before `완료`.
- Case (2026-12-09): cbrd-28689 found its `cubrid-tc-author` scratch `.git_ignored_dir/scratch/tc-author/CBRD-28689` by hand: the script globbed only the top level of `scratch/`, and `cubrid-tc-author` keeps each issue under `scratch/tc-author/CBRD-<N>/`. The script now globs that directory too.
- Case (2026-12-08): the whole-number match of 12-08 looked only at the install's basename, so cbrd-28637 found 4 of its 6 CTP runs missing from the list: a CI tarball unpacked to `scratch/pr8970/runtime/<label>/CUBRID` has the basename `CUBRID`. The script now tests every directory of the install path.
- Source: the user, to the orchestrator session

### P12 — proposed taking over another person's JIRA issue before that person confirmed
- Rule: A JIRA issue assigned to someone else stays as it is until that assignee confirms the work: its assignee, status, body and attachments are not changed, and nothing past the engine PR and its TC PRs goes ahead — those two may be opened beforehand, but the JIRA changes and the merge wait for the assignee's confirmation, and the orchestrator never answers such a request with yes on its own. The assignee confirms by assigning the issue to the user, and nothing is asked of them (no comment, no mention): a session whose work waits only for that is closed as in P6, and the notifier's `새 배정` or `미확정 배정` line for the issue, routed to its session or to a new one that reads the open PR, is the go-ahead for the JIRA changes and the merge (P9's analysis-only rule is for an issue with no work yet).
- Applies at: Answering a work session, Closing a work session
- Case (2026-12-07): work session cbrd-28684 fixed CBRD-28684 (assignee shpark) at the user's request, passed its local gate, opened draft PR #9011 and asked whether to move the assignee to the user, set In Progress, replace the body with its verified r2 and attach design.md/test.md. The orchestrator brought those to the user with "예" recommended. The user: "아니, 스킬에 적어둬. 그 사람이 확인하기 전까지 냅둬야해. 물론 pr및 tc pr은 미리 올려둬도 되는데, 확인은 받고 진행해야해." Asked how shpark's confirmation would come: "확인은 assign 넘기면 확인할거야, 냅두면돼. 스킬에 적어둬".
- Source: the user, to the orchestrator session

### P13 — a draft, unreviewed PR was put on the road to a merge question
- Rule: A PR is brought to the user as mergeable only when `gh pr view <N> -R CUBRID/cubrid --json isDraft` shows it out of draft and it has at least one APPROVED review, on top of the green checks; a session is never told that its next step after CI is 머지 준비 완료 while its PR is a draft or unreviewed — the step is "CI green, 승인 대기".
- Applies at: Merge
- Case (2026-12-07): CBRD-28684's PR #9011 was opened as a draft with no reviewer, and its work session laid out its plan as CI result → develop sync → new-TC `/run` → '머지 준비 완료'; the orchestrator relayed that plan to the user, having told the session "머지는 '머지 준비 완료' 로 올리면 사용자에게 묻는다". Nothing on the path took the PR out of draft or waited for a review. The user: "머지를 어캐하냐? 스킬 개선해. draft 해제 및 리뷰 1건이상 받아야 머지 가능하게끔."
- Source: the user, to the orchestrator session

### P14 — sessions stalled on a variable-path rm prompt until the user noticed
- Rule: A session whose status is `blocked` waits on a prompt nobody else sees; hc types a note into this session when a session it opened turns `blocked`, hits an `error` or exits, and the note is followed by reading its screen (`hc read <route> --lines 40`). A permission prompt for an `rm` whose target is built from a variable, a glob or a loop is declined (`hc keys <route> 2`) and the session told to delete with literal absolute paths (AGENTS.md); the same command is never approved, and `hc send --force` never answers it. `hc ls` is read for `blocked` sessions whenever the user asks about stalled work.
- Applies at: Channels
- Case (2026-12-07, twice): in the morning cbrd-28243 sat on a prompt for an `rm` with a variable path; at 17:40 ws-688 sat on `Dangerous rm operation on possibly-empty variable path: $D/$n/pkg.tar.gz` (a `for n in ...; do tar ... && rm -f $D/$n/pkg.tar.gz; done` while unpacking release-line builds), `agent_status` `blocked`. Both times the user found it ("ws688 멈춰있는듯하다. herdr로 처리좀"); the orchestrator declined with `herdr pane send-keys <pane> 2` and told the session to use literal paths. `--dangerously-skip-permissions` does not suppress this check.
- Case (2026-12-22 and 23): rtmem-gate stopped twice and cbrd-29198 once on commands that only read (`addr2line -Cfpie $L ${(f)A}` and `for d in ${(f)T}; do cd $d; git log ...`): the harness "can't be sure it read this command the way the shell will". The orchestrator read each one whole and allowed it (`hc keys <route> 1`); work-session.md now sends such loops into a bash file.
- Case (2026-12-23): cbrd-28848 stopped on a command with `$(( ))` and nested `$( )` in a loop; the user let it through by hand and said such commands belong in a bash script under the scratch `src/`. The line in work-session.md names them now.
- Source: the user, to the orchestrator session

### P15 — the user's answers were relayed but not mined for their principle
- Rule: Every decision you settle yourself and every answer the user gives is written as a principle into `principles.md` (rule, how to apply, the case), so the next question of that kind is answered from the rules, and `principles.md` is read before any question is settled or goes to the user; a correction the user makes to a decision you reported replaces your principle. No follow-up question is asked to find the principle: when two readings fit, pick the one the evidence supports and name it in the report.
- Applies at: Answering a work session
- Case (2026-12-08): within a day the orchestrator brought the user a dozen questions (U3 Q1–Q3, #682 Q1/Q3, #691's CBRD filing and assignee, #683's dropped criterion, performance timing) and relayed each answer down without asking what made it. The user: "나한테 이런거 물어볼때 내 암묵지를 추출해서 자기개선할수있게 노력해. 애매하면 나한테 물어보면서 추출해". A four-question follow-up then gave the principles now in `principles.md`; two of them differed from the orchestrator's reading (the assignee rule is severity → `cubrid todo` and unclear severity → the user, not "is it our work area"; U3 Q2 was a provisional easiest-to-build choice, not a firm termination principle).
- Source: the user, to the orchestrator session

### P16 — a research handoff named a skill whose first step spawns a background agent
- Rule: A research question (how another engine or a document does something) is handed off with `cubrid-diagnose` as the starting skill and the question in the handoff block, never with `/research`: that skill spawns a background agent, and a work session runs its own legwork (AGENTS.md, subagents only on the user's request); findings may cite Oracle's observed behavior anywhere, never its internals.
- Applies at: Starting skill
- Case (2026-12-08): asked whether PostgreSQL and Oracle run independent hash builds concurrently (JOB 10c, CBRD-28345), the orchestrator opened `hashbuild-survey` with `/research`. The session reported that the skill says to spin up a background agent and that work-session rules forbid subagents, so it did the research itself.
- Source: the orchestrator session, from the work session's report

### P17 — a fresh session started on its second prompt without the handoff block
- Rule: A handoff block is read back with `hc read <route> --lines 40` before the next prompt goes in: a send to a session that is still starting can be dropped (hc manual), and the next prompt then starts the session without its handoff. The read is looked at whole, never through `tail`: the screen is 120 rows tall, and the block sits near its top above blank rows.
- Applies at: Channels, Handoff
- Case (2026-12-08): opening ws-669 (#669 U3 implementation), the orchestrator sent the handoff block with `herdr agent prompt --wait` and `/wayfinder 618` right after it in the same command. The first call printed no JSON, and the pane showed `/wayfinder 618` as the session's first input with no handoff. The block was sent again without `--wait`, and it waited queued behind the running wayfinder turn.
- Source: the orchestrator session

### P18 — a merge command typed into a working session arrived as text
- Rule: A skill command (`/cubrid-pr-merge`, any `disable-model-invocation` skill) is sent only to a session whose `hc get <route>` status is idle (`done` or `idle`): sent while it works, the line lands as text inside the running turn, and the Skill tool refuses that skill.
- Applies at: Channels, Merge
- Case (2026-12-08): after the user approved PR #9011, the orchestrator typed `/cubrid-pr-merge 9011` with the approval into cbrd-28684 while it was still running `/ci-test-result-handle 9011`. The line joined the running turn as text, and the Skill tool refused `cubrid-pr-merge` because of `disable-model-invocation`. The session merged by following SKILL.md by hand, since the approval was written in the message, and reported the lesson.
- Source: the work session's report

### P19 — a work session watched its own CI that the notifier reports
- Rule: A work session starts no CI watcher of its own — no `run_in_background` loop over `gh pr checks` or `gh run watch`, no Monitor, no `ScheduleWakeup` — even when nothing else is left to do: the watcher wakes the session when the run ends, so the run is handled twice (once by the watcher's turn, once by the orchestrator's `/ci-test-result-handle`), and the idle session holding it is compacted for nothing.
- Applies at: work-session.md (CI)
- Case (2026-12-08): cbrd-28689 posted `/run all` (comment 7509272243) on draft PR #9039 and started a background task "Wait for the /run all CI run to finish" on run 48008957591. It reported "백그라운드에서 이 CI가 끝나는 것을 지켜보고 있습니다" and then sat idle with the shell running; the harness compacted it while idle. work-session.md already said to send `CI 대기` and end the turn. The user: "28689 쟤는 haiku가 보고해줄거를 왜 기다리고있는데??". The orchestrator told the session to stop the task.
- Source: the user, to the orchestrator session

### P20 — a handoff named grill-with-docs, which a session's Skill tool cannot reach
- Rule: `grill-with-docs` is the plugin skill `mattpocock-skills:grill-with-docs`, whose `disable-model-invocation` keeps it out of a session's Skill tool: send `/mattpocock-skills:grill-with-docs <KEY>` as the second prompt while the session is idle, or tell a session already working to call `mattpocock-skills:grilling` and `mattpocock-skills:domain-modeling` with the Skill tool, which is all that skill does.
- Applies at: Starting skill, Handoff
- Case (2026-12-08): commit 63341af removed the local `.agents/skills/grill-with-docs` as a byte-identical copy of the mattpocock-skills plugin's. The plugin's copy carries `disable-model-invocation: true`, so it is not in a session's skill listing. The orchestrator handed CBRD-28680 (new assignment, concurrency unsure) off with `grill-with-docs` named in the handoff block; the session started on the block alone, found no such skill under `.agents/skills` or `~/.claude/skills`, and reported it as a lesson candidate while substituting plain grilling with GLOSSARY/ADR writing.
- Source: the work session's report

### P21 — closed questions were reported to the user as still open
- Rule: A question or decision that auto-memory lists as open is told to the user as open only after its tracker is read (`gh issue view <n> --json state,closedAt` and the last comment for a workspace issue, the status and assignee for a JIRA issue): memory holds the moment a session wrote it, and a later answer or handover may have closed it; a stale line is corrected in memory before the report goes out.
- Applies at: Start and resume (Pending), any status report to the user
- Case (2026-12-09): asked to review all sessions, the orchestrator listed "예전부터 열려 있는 결정" from MEMORY.md: #665 (close as-is vs a concurrency-cap ticket), #657 (3 design questions), CBRD-28133 (the promised manual section) and CBRD-28499 (paused for discussion). #665 had been closed 2026-12-07 on the user's "A로 닫자 그럼" with the cap already ticketed as #685 (and #672), #657 was closed 2026-12-07 with its decisions in ADR 0084, and CBRD-28499 had been reassigned to `backlog cubrid` on 2026-12-07. The memory lines were written while each 확인 요청 was open and never updated when the session closed the ticket. The user: "그 동시실행 상한 구조 넣은거 그대로 작동하게끔 하는 티켓 이미 있지않아?"
- Source: the user, to the orchestrator session

### P22 — cleanup of closed work's leftovers waited for the user's go
- Rule: Leftovers of closed work that turn up after its session is gone (an audit, a `leftovers.sh` miss) are deleted at once and reported afterwards, never brought to the user as a question: the orchestrator removes them itself with literal absolute paths once no process uses them, a worktree and its submodules are clean, and uncommitted work is archived under `.git_ignored_dir/patches/` with an `INDEX.txt` line; what open work or a PR waiting on its author owns is kept and named.
- Applies at: Closing a work session
- Case (2026-12-09): an audit found 132 TLA+ run dirs of closed fold tickets and the returned CBRD-28499 (about 23G under `scratch/tla`), `scratch/ws691`, the opt683 worktree and three installs (baseline of closed #690) and the CBRD-28499 worktree. `leftovers.sh` had not matched them because the spec names carry no issue number. The orchestrator listed them with a recommendation and waited two turns for an answer. The user: "지워 왜 내 확인을 기다림?". Deleted then: `scratch/tla` 32G → 4.1G; the uncommitted `docs/tla/CBRD-28499/` went to `patches/CBRD-28499-tla-spec-uncommitted.tar.gz` first; PR 8961's and #684's dirs were kept.
- Source: the user, to the orchestrator session

### P23 — the orchestrator told the user a merge reruns CI after the TEMP reverts
- Rule: What a skill will do next is told to the user only after its SKILL.md step is read, and quoted from it: in `cubrid-pr-merge` the TEMP commits are reverted and the engine checks stay as they are — the green under exclusion is the merge evidence (ADR 0076), no `/run` follows the reverts, and the bot merges the TC PRs after the engine PR.
- Applies at: Merge
- Case (2026-12-09): asking "PR 9039 머지할까요?" and again after typing `/cubrid-pr-merge 9039`, the orchestrator wrote that the excluded cases (the flake `bug_bts_14565` and others) could fail again "in the rerun after the reverts" and that the notifier would report it. `cubrid-pr-merge` step 2 runs no test after the reverts. The session followed the skill and posted no `/run`; only the report was wrong. The user: "임시제외를 되돌린뒤에 재실행하면 안되는데 무슨말하는거야??"
- Case (2026-12-14, ADR 0093): from CUBRIDQA-1742 on the bot merges the TC PRs after the engine PR, and `cubrid-pr-merge` neither merges them nor re-runs the gate; the rule's last clause now says so.
- Source: the user, to the orchestrator session

### P24 — an issue with an open PR was still Confirmed in JIRA
- Rule: The JIRA status of an issue assigned to the user and triaged follows the phase of the work: `Confirmed` → `Analysis` when a session starts analysing it, → `Develop` when the fix's first edit starts, each through `$O/jira-phase.sh <KEY> analysis|develop`, which a work session runs itself (work-session.md) and which leaves another assignee's issue or one not yet `Confirmed` as it is; a report from a session on such an issue that shows work past a phase without the script's line gets the command sent down, and the status is read (`$O/jira-phase.sh <KEY> <phase> --dry-run`) before the session closes.
- Applies at: Routing a notification (새 배정), Answering a work session, Closing a work session, work-session.md (JIRA status), `scripts/jira-phase.sh`
- Case (2026-12-09): CBRD-28680 (새 배정, `Confirmed`, assignee the user) went through grilling, a fix, draft PR #9053 and two CI rounds in session cbrd-28680 while its JIRA status stayed `Confirmed`; CBRD-28689, handled the same day, had been moved to `Develop` by hand. No skill said who moves the status before the merge (`cubrid-pr-merge` walks Start Develop only at the end). The orchestrator's audit noted it and left it. The user: "jira 이슈가 나한테 할당되고, triage 도 완료되어 confirmed 상태일때 ... 분석 단계면 analysis로 바꾸고, 구현을 시작한 경우 develop 으로 ... 세션들이 무조건 해당 규칙대로 기동하게". CBRD-28680 was moved `Confirmed` → `Develop` with the new script.
- Source: the user, to the orchestrator session

### P25 — the notifier was woken for ticks that had nothing to judge
- Rule: The tick terminal collects first (`collect.py diff`) and wakes the notifier only when the collection has something to judge — events, a baseline, or a new error; a tick with no events is committed by `tick.sh` itself (`collect.py commit --sent 0`), because every wake-up of the notifier costs its whole start-up context whether or not anything happened.
- Applies at: Terms (tick terminal), `scripts/tick.sh`
- Case (2026-12-09): the user pasted a tick that ended "nothing new to report ... Watching: 2 of my PRs, 27 PRs under review, 4 bot TC PRs" and asked whether it checks too much, merged PRs included. Every search in `collect.py` is `is:open` (merged PR #9039 had left the list), and the count of watched PRs costs API calls, not tokens. The cost was elsewhere: 295 of 403 ticks since 2026-12-06 had no events, and each still cleared and prompted the haiku session — over the last 6 hours 37 ticks, median 4 assistant messages and 237,873 cache-read tokens per tick (10.3M in all) against a median output of 855 tokens. `tick.sh` now runs the diff itself and commits an empty tick without the model.
- Source: the user, to the orchestrator session

### P26 — a grilling round asked only in the pane sat unseen
- Rule: A question a skill asks the user (a grilling round of `grill-with-docs` or `grill-with-tla`, a skill's "ask the user" step) goes up as a `확인 요청` the moment it is asked: the turn ends with the `[<route>] 확인 요청: ...` report line above the questions, since the orchestrator acts on report lines, and a question written without one reads as a session that stopped for nothing. (P26)
- Applies at: work-session.md, Reports
- Case (2026-12-09): `cbrd-28774` (CBRD-28774, started with `/mattpocock-skills:grill-with-docs`) wrote its grilling Q1–Q3 (pt_false_where fix site, ticket scope, JIRA body) and the bisect result into its own pane at 16:47–16:56 KST and went idle; it sent no SendMessage, so the orchestrator relayed nothing and the user asked at ~17:35 "28774 세션 왜 멈춰있음??". Its input box showed `Q1 예, Q2 예, Q3 예`, a prompt suggestion, not an answer (P10). The orchestrator answered Q1–Q3 from the rules.
- Source: the user, to the orchestrator session

### P27 — an agy session was watched by a background job instead of reporting through herdr
- Rule: An agy session (opened when the user asks for agy instead of Claude: `hc run --bg --outlive-parent --label orch=session --name <route> --cwd <repo> agy --dangerously-skip-permissions`, `hc wait <route>`, then the handoff block by `hc send`) reports like any work session, ending its turn with the report line and sending the same line from its shell with `hc send "$(sed -n 's/^hc=//p' .git_ignored_dir/scratch/orchestrate/orchestrator)" "[<route>] <kind>: ..."` (it has no SendMessage), and stops after a 확인 요청; `$O/watch.sh` sees its turn end too. A line it sends by `hc send` arrives here as user input, with or without an `<hc from=...>` tag, and it is the session's report, never the user's answer. It is never watched by a background job polling a status file or its status.
- Applies at: Channels
- Case (2026-12-09, PR 8961 r2): the user moved the incremental review from Claude session `cbrd-27626` to an agy session. The orchestrator opened `agy-review-8961`, told it to append its reports to `.claude/review/PR-8961/ORCH-STATUS.md`, and ran `watch-agy.sh` in the background polling that file and the agent's status every 10 s. The user: "agy 그거 백그라운드 명령으로 감시하지말고 agy 세션에 herdr 통해서 완료보고 달라고 전해."
- Source: the user's feedback in the orchestrator session

### P28 — eight fable sessions at once hit the request limit; the fold sessions are scheduled two at a time
- Rule: At most three heavy fold work sessions run at once (user 2026-12-13: three; heavy = one that builds and runs unit tests at scale or runs TLA+), whatever their model, while light ones (no unit-test run or TLA+, or only a few items: a conf line, a doc, a measurement on the perf servers) open at once outside the seats (user 2026-12-16: "가벼운거는 무제한병렬로 빨리끝내"); the heavy ones are scheduled into those seats: the orchestrator keeps the queue (in `orchestrate-pending.md`), gives the seats to the tickets other lanes wait on, tells every other fold session to stop after its current step (running builds, TLC and ctest left to finish, no new work, state in auto-memory, one line "일시정지: <next step>") and resumes the next one with `hc send` when a seat frees, or, when that session no longer lives, opens its route again with `$O/open-session.sh <route>` and a handoff block that names its auto-memory state file; a session is never switched to another model to make room; when the user moves the sessions to another model (fable at its quota), every live session gets `/model <name>` and its screen is read for a "Switch model?" dialog, which blocks it until `hc keys <route> enter`.
- Applies at: Handoff
- Case (2026-12-10, map #618): eight fold work sessions ran on fable (ws-677, ws-687, ws-697, ws-702, ws-703, ws-704, ws-705, ws-707); three stopped on "API Error: Server is temporarily limiting requests ... all 4 accounts are at their quota or rate limit" for claude-fable-5-2 and were resumed by hand. The user: "fable 세션은 동시에 2개만 돌리는것으로 제한하자". Fable kept for ws-697 (#697, the new gate) and ws-702 (#702, which #697 and #708 wait on); the other six switched with `/model opus`.
- Case (same day): `/model opus` opened a "Switch model?" confirmation in ws-677, ws-687, ws-704 and ws-705; the sessions sat blocked and ws-703's `herdr agent prompt ws-704` was refused ("agent ws-704 is blocked and requires interactive input") until the orchestrator pressed Enter in each pane.
- Case (same day): the user, on the model switch: "아니 opus로 대체하지말고, 그냥 병렬 진행을 막고 너가 cas-fold 쪽 2개씩 돌게 스케줄링해". The switches were stopped, ws-703/704/705/707/677/687 paused, ws-697 and ws-702 kept running.
- Case (2026-12-13): with #662's blockers still open, the user chose to keep the single final push to PR 7837 and raised the seats: "A로. 3자리로. 따로언급하면 다시 2자리로".
- Source: the user's feedback in the orchestrator session

### P29 — staged deletions of one session rode into another session's commit
- Rule: A work session commits to this workspace repo with the paths named in the commit itself (`git commit -m <msg> -- <path>...`, a deletion staged and committed in that same command) and never leaves anything staged between commands: the index is shared by every session of this checkout, so a `git rm` or `git add` left staged rides into the next session's commit. A file that another session also changed and has not committed (GLOSSARY.md, a shared MAP) is the exception: a commit that names a path commits that path's whole working-tree content, their lines included, so only one's own hunks go into the index (`git apply --cached` of a patch made from `HEAD` plus those hunks; `git add -p` is interactive and not available here), `git diff --cached` is read to show them alone, and `git commit -m <msg>` runs with no path.
- Applies at: work-session.md
- Case (2026-12-12): ws-704's staged rename/deletion of two A7 cfgs went into 08666a3a (cubrid-tc-author P18, another session); ws-705's `git rm` of four cfgs went into its own 304d7121 and ws-708's 614e09d8. The contents were as intended, but each commit carried another lane's files.
- Case (2026-12-13, ws-716): GLOSSARY.md carried another session's uncommitted 12/8-line edit; ws-716 staged only its own two terms (`git apply --cached`), then ran `git commit -m … -- GLOSSARY.md …`, which committed the whole working-tree file, the other session's lines included. Caught before the push by `git show --stat HEAD` (28 lines instead of 8) and amended with the index blob of `HEAD~1` plus the two terms (`git hash-object -w`, `git update-index --cacheinfo`); the other session's edit stayed in the working tree.
- Source: the orchestrator, from the work sessions' reports

### P30 — the user asked why the ready PRs were not moving; nothing watched the approval wait
- Rule: A notifier line `승인 대기` goes to the user with the PR, the weekdays it waited and the requested reviewers, asking whether to remind the reviewer; nothing is posted or messaged to a reviewer without their yes, and no session is opened for it. P6 closes the session of a PR that waits for approval because the approval has no date; this line is that date. The bot TC PRs of my engine PR are merged by the bot after the engine PR and get their reviewer with the engine PR's ready (ci-test-result-handle P16): an unreviewed TC PR is not why an engine PR waits.
- Applies at: Routing a notification (table), Merge
- Case (2026-12-14): the user: "그 내가 진행중인 pr중에 draft인것들 왜 진행 안되고있어?" and "notifier가 전달 못한탓인가?". The drafts were the six bot TC PRs (testcases #4937/#5000/#5012, private-ex #5682/#5747/#5762), draft by design, and PR 7837, held for #662 by the user's 12-13 decision. The three engine PRs (9121, 9177, 9188) were ready with all required gha-ci green and `shparkcubrid` requested since 12-11/12-12 KST, and nobody had reviewed them; the notifier had delivered everything there was (cubrid-orchestrate-notify P11). Their sessions had been closed under P6, so the wait went unnoticed over a weekend.
- Case (2026-12-14, ADR 0093): from CUBRIDQA-1742 on TC PRs open ready, get `shparkcubrid` with the engine PR's ready and are merged by the bot, so the rule's last sentence names that instead of the drafts.
- Source: the user, to the orchestrator session

### P31 — a handoff block was sent twice because the read-back came too early
- Rule: The read-back of a handoff block waits until `hc get <route>` shows the session `working` or `hc read` shows the block above the input box: an empty input box a few seconds after the send on a just-opened session is the session still starting, not a lost block, and a block sent again arrives as a second copy the session then has to be told to ignore.
- Applies at: Handoff step 3, Channels (P17)
- Case (2026-12-14, ws-671): the pane read 4 s after the handoff block showed an empty input box and status `idle`; the orchestrator took the block as lost and sent it again. The session had already started on the first copy (its transcript showed the block and its first steps a few seconds later), so the second copy queued behind it and the session had to be told to ignore it.
- Source: the orchestrator

### P32 — a merged issue was left without design.md/test.md and the orchestrator asked the user whether to post them
- Rule: A merge `완료` is checked on the JIRA side too: `cubrid-jira attachment --list <KEY>` lists `design.md` and `test.md`, and the body draft under `.git_ignored_dir/jira/<KEY>/` is posted. When either is missing, the session is sent back, without asking the user, to bring the drafts up to the merged head, update the body and attach both, and report the attachment ids; the merge was the user's approval of the issue's completion, and company policy requires both files at completion.
- Applies at: Merge, Closing a work session
- Case (2026-12-14, cbrd-28805): after `/cubrid-pr-merge 9121` the session reported `완료` with CBRD-28805 Resolved and "남긴 것: .git_ignored_dir/jira/CBRD-28805/ (올리지 않은 본문과 design.md·test.md 초안)"; JIRA had no attachments and the 6091-byte body was not the 7103-byte draft. The orchestrator asked the user whether to refresh and post them. The user: "갱신 후 첨부 본문이고 왜 이걸 물어보고하지? 자기개선해". PR 9088 / CBRD-28774 had gotten both at its merge; `cubrid-pr-merge` had no step for it.
- Source: the user, to the orchestrator session

### P33 — work-session.md forbade the subagents a skill's standing request allows
- Rule: A work session spawns a subagent only where AGENTS.md allows one — the user's explicit ask, or a standing request a skill records (`cubrid-tc-author` §4 code reading); work-session.md repeats that boundary instead of a blanket ban, since AGENTS.md binds the work session as the lead.
- Applies at: work-session.md (opening paragraph)
- Case (2026-12-14, ws-721): `cubrid-tc-author` §4 asks for its parallel code reading as the user's standing request, which AGENTS.md "Division of labor" names as allowed; work-session.md said "spawn no subagents". ws-721 followed work-session.md, built the #721 coverage from #662's measured spec list instead, and asked which rule wins.
- Source: ws-721, to the orchestrator

### P34 — the orchestrator waited many minutes for a session to go idle before typing its review command
- Rule: A skill the model may invoke (every one but `cubrid-pr-merge` and the plugin `grill-with-docs`) is named in the block's last line, `- 시작 스킬: <skill> <args> (Skill 도구로 부른다)`, and the block is the only prompt; a session starts working from the block within seconds and stays `working` for many minutes, so a second `/<skill>` prompt waiting for it to go idle stalls the orchestrator.
- Applies at: Handoff step 3 (P3)
- Case (2026-12-14, cbrd-28866 and cbrd-28685): after the handoff block, each review session began the review from the block itself (reading the PR, building, running CTP) and stayed `working`; the orchestrator's until-idle loop before `/cubrid-pr-review` ran past its 10-minute timeout for cbrd-28866 and, for cbrd-28685, was stopped by the user: "리뷰커맨드 너무 장기대기하길래 껐어".
- Source: the user, to the orchestrator session

### P35 — the bot's TC merge, the gate's real blocks and a new gha-ci mode had no route
- Rule: A `확인 필요` line on TC Merge Gate 막힘 goes to the PR's session, which syncs (`cubrid-pr-sync`: the engine branch and the TC branch in conflict) and posts `/run all` (ci-test-result-handle P20), or only reruns the failed gate job when the TC PRs already read `MERGEABLE` (ci-test-result-handle P22); one on 봇 TC 머지 실패 goes to the PR's session (a new one reads the merged PR's state), which merges TC develop into `tc/pr-<N>` alone when the bot's comment names a conflict and only reports when it names another error (cubrid-pr-merge P22). A session's `진행: 새 gha-ci 모드 관측` has every skill's Transition section for that switch deleted at once, without asking (principles.md, "A transition rule is deleted the moment the new mode is seen").
- Applies at: Routing a notification
- Case (2026-12-14, ADR 0093): the notifier gained `CI 충돌` and two 확인 필요 events (cubrid-orchestrate-notify P12) for gha-ci's merged runs (CUBRIDQA-1741) and the bot's TC merge (CUBRIDQA-1742); the user decided the three-repo sync and `/run all` for a TC conflict before the engine merge and a TC-only merge of TC develop after it ("b로 해."), and that old rules go the moment the new mode is seen ("merged develop << 이걸 발견하는 순간, 예전 원칙들은 지우고 skill을 깔끔하게 유지하라").
- Source: the user, to the orchestrator session

### P36 — the orchestrator asked the user whether to take up a gap another author only noted
- Rule: Only work someone explicitly asks of us is work: a gap another author names in their own PR or review as outside their scope ("이 PR 범위 밖", a follow-up candidate), a session's "후속 후보, 사용자 판단" line, or a defect in a TC we wrote that nobody asked us to fix is left as it is — no question to the user, no session, no pending line; it is mentioned in the report as a fact at most. Work starts only from a request addressed to us (a review request, a mention that asks us, an assignment) or the user's own words.
- Applies at: Answering a work session
- Case (2026-12-15, cbrd-27819): reviewing swi0110's shell TC private-ex#5815, the review session reported as a "후속 후보 (사용자 판단)" that our SQL TC sql/_36_guava/cbrd_27819 lacks the ROUND/TRUNC large-negative-scale case, which the PR body listed under "SQL TC 쪽 빈틈 (이 PR 범위 밖)"; the orchestrator asked the user whether to add it. The user: "우리 할 일 아니야. 냅둬. 명시적으로 우리한테 하라 그런것만 해야해. 자기개선해".
- Source: the user, to the orchestrator session

### P37 — a slash command sent by the orchestrator arrived inside an hc tag and did not run
- Rule: Every `hc send` this skill puts into a session runs as `HC_TERMINAL_ID= HC_SCOPE= hc send <name> "<text>"`: a send from an agent's terminal arrives inside an `<hc from=...>` tag, which the receiving session reads as another session's report rather than its user's input, and a slash command inside the tag does not run; with the caller's identity cleared the text arrives as typed. hc's notes about a child that turns `blocked`, hits an `error` or exits follow the parent link, not the sender's identity, and keep arriving.
- Applies at: Channels (Down), `scripts/tick.sh`, `scripts/hc-start.sh`
- Case (2026-12-15, hc migration smoke on an isolated `HC_SESSION`): stand-in orchestrator `smk-orch` (t6) ran `hc send smk-work "/rename smk-renamed-by-orch"` from its Bash tool; the work session's screen showed `❯ <hc from="t6 smk-orch">/rename smk-renamed-by-orch</hc>`, the name stayed, and the session answered that another session's request was out of its scope and the user should type it. `HC_TERMINAL_ID= HC_SCOPE= hc send smk-work "/rename smk-untagged"` from the same Bash tool arrived as `❯ /rename smk-untagged` and printed `Session renamed to: smk-untagged`. Sends to smk-work from outside any agent terminal were never tagged, and when smk-work blocked on a question, `<hc>t7 smk-work is blocked (question). See: hc read t7</hc>` still reached its parent smk-orch; `hc send` to it was refused (exit 9) and `hc keys smk-work 2` chose the second option. The orchestrator decided the untagged form for every send down.
- Source: this migration's work session, answer from the orchestrator

### P38 — the orchestrator had to be a session named `orchestrator`
- Rule: Whichever session invokes this skill becomes the orchestrator, whatever its name: run `bash $O/claim.sh <name> <ref>` with the name and ref of the first line of `ListAgents` ("This session is <name> [<ref>]"). It overwrites the orchestrator file, so reports go to this session from the next send on; a `previous` holder it prints is named in the step 6 report as replaced and gets no message. hc's notes about sessions the previous holder opened still go to its terminal (the parent link), so `hc ls` is read for `blocked` sessions whenever the user asks about stalled work.
- Applies at: Start and resume step 2, Terms (orchestrator file), Channels (Up), `scripts/claim.sh`, `scripts/tick.sh`, work-session.md, `cubrid-orchestrate-notify` Send
- Case (2026-12-15): `/cubrid-orchestrate` invoked in session `workspace-79` (hc terminal `t1f`, started by teamclaude, not `hc-start.sh`) stopped at step 2 because neither name was `orchestrator`, and told the user to restart through `hc-start.sh`. The user: "orchestrator 대신, 현재 세션에 이름을 어딘가에 적어놓고 그것만 쓰고, 어떤 세션에서 이 스킬을 호출할 경우 그 세션이 이제 오케스트레이터인걸로 하게." The fixed name became the orchestrator file that `claim.sh` writes (ADR 0095).
- Source: the user, to the orchestrator session

### P39 — the tick terminal's collector crashed on the system python and the tick called it a repeated error
- Rule: `tick.sh` runs `collect.py` on the repo's `.venv` python and wakes the notifier on any collect failure whose output is not the collector's own JSON: an hc terminal starts bash without direnv, so plain `python3` is the system 3.6 without `zoneinfo`, and jq 1.6 `-e` on the empty output passed as a repeated error that never woke anyone.
- Applies at: Terms (tick terminal), `scripts/tick.sh`
- Case (2026-12-15): the first hc tick at 18:01 logged `notifier=idle misses=0 collect error repeated (notifier not woken)` (the herdr-era tick at 17:52 the same), while a `collect.py diff` from a Claude Bash tool returned rc 0 with events (PR 9217 review by shparkcubrid). In the tick terminal `python3` was `/usr/bin/python3` 3.6.8 (`ModuleNotFoundError: No module named 'zoneinfo'`, traceback to stderr, stdout empty), and `jq -e '.repeat == true' <<<""` exits 0 under jq 1.6, so every tick took the crash for a repeat and the notifier slept. The user: "이런 보고가 있는데 잘 되는 중이냐??"
- Source: the user, to the orchestrator session

### P40 — idle sessions waiting on CI were left open
- Rule: A session that ends its turn waiting only on an outside event the notifier reports — `CI 대기` after a push or `/run`, a reviewer's answer, an author's push — is closed at once (`hc kill <route>; hc rm <route>`), without asking the user, as soon as its state file names the head, the run and the next step: an idle session holds a seat and a context for an event with no date, and the notifier's line for that route opens a new session from the state file. Finished terminals this skill's scripts opened (an old `orchestrator`, `teamclaude`) are removed with `hc rm` at the same time.
- Applies at: Closing a work session, work-session.md (CI)
- Case (2026-12-15): agy session `cbrd-28887` (t1q) reported `CI 대기` for PR 9217 at ae189e0b34 (/run all 7729872180) with its state file updated at 18:21, and sat `done`; the finished `orchestrator` (t17) and `teamclaude` (t16) terminals from `hc-start.sh` were also left. P6 closed only sessions waiting on approval. The user: "야 일 안하는 세션 끄는건 왜 안해? hc로?" The orchestrator closed cbrd-28887 and removed t16/t17.
- Source: the user, to the orchestrator session

### P41 — work sessions and the notifier ran outside teamclaude
- Rule: Every Claude session this skill opens runs through the teamclaude proxy — `$O/open-session.sh` and `$O/hc-start.sh` start `teamclaude run -- --dangerously-skip-permissions -n <name> ...`, never plain `claude` — and a session's proxy is checked by its claude process's `HTTPS_PROXY` (`http://127.0.0.1:3456`) and by `teamclaude status` counting it: a plain `claude` uses the host's own login and quota outside the account pool.
- Applies at: Channels, `scripts/open-session.sh`, `scripts/hc-start.sh`
- Case (2026-12-15): after the hc cutover, `open-session.sh` started `claude --dangerously-skip-permissions -n <name>` directly; ws-676/678/684 and the notifier had no `HTTPS_PROXY` in their environment while the orchestrator (started by `teamclaude run`) had `HTTPS_PROXY=http://127.0.0.1:3456` and `NODE_EXTRA_CA_CERTS=~/.config/teamclaude-ca.pem`, and `teamclaude status` showed `Sessions 1 active`. The user: "야 저 ws 세션들 teamclaude 에 연결된 클로드 세션인지 한번 체크해봐". The notifier was reopened through the proxy (status then 3 active); ws-678 and ws-684 were paused at a step boundary and reopened.
- Source: the user, to the orchestrator session

### P42 — sessions stopped and the orchestrator did not know
- Rule: A work session reports on two channels at every turn end: its last message is the report, first line `[<route>] <kind>: ...`, and it sends the same report by SendMessage to the `session=` of the orchestrator file (an agy session by `hc send` to its `hc=`). The orchestrator does not rely on the message alone to learn that a session stopped: `$O/watch.sh` runs with `run_in_background` at all times and ends when a session this orchestrator opened ends a turn, blocks, hits an error or exits in a turn it has not reported, naming each such session; the orchestrator then reads its screen (`hc read <route> --lines 80`), acts on its last report once — a SendMessage and a watcher line for the same turn are one event — and starts `$O/watch.sh` again in the same response. A session that ends a turn without a report line is read as stopped and asked for one (`hc send <route> "보고 줄로 턴을 끝내라: 상태, 다음 단계, 기다리는 것"`).
- Applies at: Channels (Up), Start and resume step 7, `scripts/watch.sh`, work-session.md (Reports)
- Case (2026-12-15): ws-678 and ws-684, asked to pause after their running jobs, went `done` while the orchestrator waited only on `tail --pid` jobs and SendMessage lines; ws-678's last turn (24/24 I10 ctest failures, cause unknown) reached the orchestrator only as a later SendMessage. The user: "쟤네 멈췄는데, 왜 넌 몰라?? 이제 sendmessage 말고 hc idle대기? 그 기능 쓰게해서 더 잘 오케스트레이션하게 스킬 자기개선해줘". `hc wait <orchestrator> --children any` ends on a child's turn end, block, error or exit; `watch.sh` wraps it, skips the notifier and tick, and remembers each reported (terminal, turn, status) in `watch-seen`.
- Source: the user, to the orchestrator session
- Case (2026-12-15, same day): after the watcher missed ws-735's turn end (P44), the user: "2중으로 두자 그러면. 자식한테는 일끝나면 sendmessage 하라고 하고, 우리도 그걸 hc로 보고 이렇게 2중으로 안전장치를 두자." The report goes both as the turn's last message and by SendMessage.

### P43 — sessions were paused just to reopen them through the proxy and sat idle
- Rule: A live session found outside the teamclaude proxy keeps working: it is reopened through the proxy only when it next ends a turn with no job of its own running and its state written, never paused for it — a paused session holds its seat and does nothing, and killing it kills its running builds and TLC.
- Applies at: Channels (P41)
- Case (2026-12-15): after P41 the orchestrator told ws-678 and ws-684 to pause at a step boundary so it could reopen them through teamclaude, and waited with `tail --pid` on their running unit build and tla-check (up to 7000 s); ws-684 sat `done` for over half an hour with its seat held. The user: "684 733은 멈춰있는데 왜 아무것도안함?" ws-684 was unpaused in place.
- Source: the user, to the orchestrator session

### P44 — a session that ended its turn with a build in the background was never reported
- Rule: A Claude session whose turn ended while a background shell of its own still runs shows hc status `working` with msg `N shell(s) still running` (a session that is generating shows a task phrase instead), so `hc wait --children any` never reports that turn end; `$O/watch.sh` therefore scans every child's `hc get` status on each wake (at most every 60 s) and reports a state not reported before — keyed by the child's `status_ms`, since its turn counter can stay 0 — including that msg.
- Applies at: Start and resume step 7, `scripts/watch.sh`
- Case (2026-12-15): ws-735 (t24) ended a 20-minute turn at 19:49 with three 확인 요청 questions while its `just unit-build` ran in the background; `hc get` showed `{"state":"working","msg":"1 shell still running"}`, turn 0, and the watcher's `hc wait t1f --children any` (started 19:45) did not end. ws-678 (done 19:21) and ws-684 (done 19:30) sat the same way. The user: "735가 멈췄는데 왜 안잡히지?"
- Source: the user, to the orchestrator session

### P45 — a TC PR's route was too long for an hc terminal name
- Rule: A PR whose title names no CBRD issue gets the route `pr-<repo short>-<number>` (`c` for cubrid, `tc` for cubrid-testcases, `pex` for cubrid-testcases-private-ex), at most 32 characters: the route is also the session's hc terminal name, and hc refuses a name longer than 32.
- Applies at: Terms (route), `cubrid-orchestrate-notify/scripts/collect.py` `route_of`
- Case (2026-12-15): the notifier routed the first review request of CUBRID/cubrid-testcases-private-ex#5842 (CUBRIDQA-1686, no CBRD key) as `pr-cubrid-testcases-private-ex-5842` (35 characters); `open-session.sh` failed with hc's `bad name ...: use 1-32 of a-z 0-9 - _ .`. `route_of` now shortens the repository; the session opened as `pr-pex-5842`.
- Source: the orchestrator

### P46 — the watcher woke the orchestrator for every turn a session ended to wait on its own job
- Rule: `$O/watch.sh` reports a turn end only when the session has no background shell of its own left (Claude's Bash tool runs each command as a shell that sources `~/.claude/shell-snapshots/snapshot-*`, found in the session's process tree): a session that ends its turn to wait on its own build, test or TLC run is not stopped, and reporting each such turn end woke the orchestrator for nothing; an exit, `blocked` or `error` is always reported.
- Applies at: Start and resume step 7, `scripts/watch.sh`
- Case (2026-12-16 00:00–01:50): ws-680, ws-684 and ws-689, each waiting on its own unit-select, smoke or TLC record run in the background, ended a short turn at every background-task notice; the P44 watcher reported each one (status `done` or `N shells still running`) and the orchestrator re-read a screen with nothing to do about a dozen times. The user: "야 감시알림 진짜 완료를 hc에서 구분할수있는방법없냐". hc's status alone does not tell the two apart; the process tree does.
- Source: the user, to the orchestrator session

### P47 — the orchestrator asked whether to fix our own harness breaking a house rule
- Rule: A defect a session finds in our own tooling (harness, scripts, justfile, skills) that breaks a house rule or can corrupt verification evidence is fixed without asking: a small one (a test or test-helper defect) by the session that found it, inside its own ticket; a larger one gets a new issue only when it blocks the map's final gate (#662 for map #618), and the orchestrator then opens a session at once and tells the user afterwards. P36's "only explicitly asked work" covers gaps in other authors' work and follow-up candidates, not our own tools breaking our own rules.
- Applies at: Answering a work session (P36)
- Case (2026-12-16): ws-680 reported that 20 trace/record scripts (101 harness scripts in all) under `tools/fold-v2/harness/` start servers without a per-run `CUBRID_TMP`, so the adoption socket sits in `/tmp` shared by every process of the user, and one r680 trace record had mixed in another channel; the orchestrator asked the user "고칠까요?". The user: "아까 고칠까요 물어본거 고쳐. 왜 물어보고 앉아있어?" Filed #739 and opened ws-739.
- Source: the user, to the orchestrator session
- Case (2026-12-16, amended): five fold issues were filed in one day (#741–#745), three of them test-side defects found by other lanes; the user: "머 이슈가 계속 추가되냐..?", then agreed to "테스트 쪽 작은 결함은 찾은 세션이 자기 티켓 안에서 같이 고치고, 새 이슈는 #662를 실제로 막는 것만 낸다" with "fold좀 빨리 끝내줘".

### P48 — fold lanes kept writing harness scripts after the user moved fold checks to unit tests
- Rule: Every fold (map #618) handoff block says that checks are `unit_tests/fold` items and that no script is added under `tools/fold-v2/harness/`: the user's one-form decision (#697) left the map's Notes line "smoke(스크립트는 tools/fold-v2/harness/ 에 보존)" in place, and lanes kept adding harness scripts beside the unit suite until #739 removed the harness and `just hygiene-check` refuses new files there.
- Applies at: Handoff step 5
- Case (2026-12-16): `tools/fold-v2/harness/` still held 74 entries after #697 had closed, and on 12-15/16 ws-680 (r680 smoke and trace), ws-731 (r731 probes), ws-689 (r689 ends.sh) and ws-684 (fp684 paths) added more; the orchestrator then opened #739 to put a per-run `CUBRID_TMP` into 101 harness scripts. The user: "하네스랑 유닛테스트랑 왜 두개가 공존해? 유닛 테스트만 남기라고 했을텐데?" #739 was turned into removing the harness.
- Source: the user, to the orchestrator session

### P49 — an agy session held the orchestrator's messages until its whole task ended
- Rule: An `hc send` to an agy session that is `working` is queued under its input box and reaches the model only when the turn ends, and an agy turn can be the whole task; every send to a working agy session is followed by `hc keys <route> alt+m` and a read that shows the text above `Generating`.
- Applies at: Channels (agy session)
- Case (2026-12-16 02:30–03:07): the #740 merge into #739 and the #730/#732 check sat queued in ws-739 for about 40 minutes while it migrated harness tests under its old step list; the user: "머하는데 아직도안됨?" `hc keys ws-739 alt+m` delivered both at once.
- Source: the user, to the orchestrator session

### P50 — the orchestrator held a perf ticket for the perf servers' hours although the principles measure locally first
- Rule: A ticket is never paused or held until the perf servers' hours (13:00–22:00 KST): a number it needs, a p99 or a cause split included, is measured on this host now under principles.md ("Measure locally first, perf servers later"; "A review's regression check may time on this host when the perf servers are closed": builds alternated, three or more rounds each, host load recorded, median against the spread, cores pinned to the node's count), the report says it is this host's number, and only the perf-server confirmation waits for the window; the perf servers are waited for only when the host load is well above the cores the run needs.
- Applies at: Handoff step 2 (pausing and resuming a fold session), Answering a work session
- Case (2026-12-16 21:2x → 12-17 09:18): #727's head raised YCSB C read p99 on perf-node0 (base 24.4–26.8 ms, head 28.9–31.7 ms). The orchestrator held the landing and paused ws-727 until the 12-17 13:00 window for a base/head/a/b split. The host stood at load 9–13 on 32 cores with one heavy seat busy, and the split's builds were already installed, so the seat sat idle all night and morning. The user: "성능 서버 말고 이 환경에서는 측정못하나? 일 미루려는것처럼 보이네". ws-727 was reopened at 09:2x for a local split (Latin square, load recorded, 8 pinned cores) plus a per-request query-end count; the 13:00 run became confirmation only.
- Source: the user, to the orchestrator session

### P51 — two design rounds on hot-path counters and a new allocator went up without the C/C++ performance rules
- Rule: A design round or report on engine code is not relayed to the user, nor answered, before it names the `cpp-perf-rules` IDs its options keep or break: a work session that touches hot paths (counters, globals, atomics, allocation, locks, thread-local state) checks the design against that skill before it goes up and every engine edit before the first build (work-session.md), and a round without the IDs goes back to the session first.
- Applies at: Answering a work session; work-session.md ("Performance rules")
- Case (2026-12-17): CBRD-29037 (one data page read counter) went through two rounds on global counters, a "watching?" check and per-thread fields, and the user asked whether the check's global read misses the cache and whether readers could sum the threads' fields instead of sessions writing a global, before anyone cited `cpp-perf-rules`, whose GLOB-09 (sharded counter, sum on read) is exactly the user's proposal and GLOB-02/COH-01 the cache-line question. CBRD-28848 (runtime memory allocator) had grilled and implemented without citing ALLOC-08 (cross-thread frees), which its query_ctx shards deliberately depart from. The user: "cpp perf rules도안봤니??". Both sessions were told to apply the skill and put the IDs in their next round; the handoff protocol now requires it.
- Source: the user, to the orchestrator session

### P52 — fixes for another reviewer on PRs I had approved were routed as incremental reviews
- Rule: A `승인 뒤 변경` line (an engine PR I approved whose author posted after a new push without asking me) is judged on `git diff <approved_commit>..<head>` of the PR: when it changes the behavior I approved — logic on the paths I reviewed, not comments, tests, formatting or a develop merge — the review's session (a new one reads `.claude/review/PR-<N>/`) runs an incremental review limited to critical findings (a wrong result, a crash, data loss, a hang, a large regression) and posts only such a finding; otherwise no session is opened and the user gets one line. A TC PR I approved is looked at again only when the author re-requests me or names me.
- Applies at: Routing a notification (`승인 뒤 변경`), cubrid-orchestrate-notify P15
- Case (2026-12-18): five PRs I had approved (TC #5134, #5145, #5146, #5165, engine #9212) got the author's fixes for other reviewers' findings; the notifier sent each as `증분 리뷰 요청` and the orchestrator had to read each thread to see none asked me. The user: "다시요청받을때만 보되, 우리가 승인한 범위에서 동작이 크게바뀐 경우에만 한정적,보수적으로 증분리뷰(최대한 안하지만 critical 한거만 리뷰하는느낌)". #9212 (f0f8b4cd25 → 3a98295600, Hamkua's q1–q3: the ordered-list marking now reaches the join's other tables and hash build inputs) changes the logic I approved and got the critical-only review; the four TC PRs got nothing.
- Source: the user, to the orchestrator session

### P53 — a session told to measure after 13:00 slept until 19:23
- Rule: A step a session may start only at a later hour (the perf servers' 13:00 window, the end of another's reservation) is woken by the orchestrator: the session ends its turn and nothing else wakes it, so the orchestrator sets a one-shot `CronCreate` at that hour whose prompt sends the wake line down by `hc send`, and writes the hour into `orchestrate-pending.md`, since a cron job dies with this session and Start and resume step 6 sets it again from there.
- Applies at: Answering a work session
- Case (2026-12-18): cbrd-28848 (agy) reported CI green at 07:47 KST and was told to run the perf server A/B "after 13:00"; it ended its turn as its skill says and nobody woke it. A TC Merge Gate line reached it at 19:23, by then both perf nodes were reserved until 21:30, and the A/B slipped to a 25-minute gap before 22:00 or the next day. The orchestrator then set a one-shot cron for 21:31.
- Source: the orchestrator session's own miss

### P54 — two directions on a CI triage went past an ADR and a ctp-run rule
- Rule: A direction the orchestrator sends down on its own judgment (not a relayed answer of the user) is first read against the rule that governs that step — the ADR that may already decide a spec question (`rg` the ADRs for the case's SQL or error), the skill of the run it asks for (`ctp-run` for which CTP may run locally) — and names that rule in the line; a direction that would go past a rule is not sent.
- Applies at: Answering a work session
- Case (2026-12-19): on PR 7837 `/run all` #2 (run 50366898171) the orchestrator told ws-662 (a) to fix the engine if `cbrd_27430_nesting_depth` Case 1 (depth 16384, `-1453` session memory hard limit) ran on develop, and (b) to rerun all 336 failed shell cases locally after the crash fix. ADR 0084 line 106 had already accepted (a) as a #662 spec change (orchestrator 2026-12-15 "Q1 예"), and ctp-run P2 allows one local shell run of only the dirs that crashed (user 12-14 "shell test는 이 환경에서 하지말고 저기 올려서 run all"). ws-662 measured develop, found the ADR line and flagged the P2 difference; both directions were taken back.
- Source: the orchestrator session's own miss

### P55 — after a compaction the orchestrator worked from the skill text of its first invocation
- Rule: After this session's context is compacted (the summary replaces the earlier turns, and the skill text it shows is the copy loaded at the first invocation), the orchestrator reads `SKILL.md` again before the next routing step and starts `$O/watch.sh` when no watcher of its own runs: rules added since that invocation bind from the moment they were pushed.
- Applies at: Context reset
- Case (2026-12-21): the orchestrator ran from a compacted context whose cubrid-orchestrate text predated P40 and P42. It kept agy `cbrd-28848` open after its `CI 대기` (PR 9330, /run all 7905144661) and `cbrd-29127` after its `CI 대기`, and ran no `watch.sh`; reading work-session.md for an unrelated question showed "the orchestrator then closes your session". It closed `cbrd-28848` and started the watcher.
- Source: the orchestrator session's own miss

### P56 — two sessions opened on a PR were told to build and measure beside its verifying session
- Rule: Before a session is opened on a PR another live session already works on, principles.md is searched for that case, and its handoff block says which of the two roles it has: the one verifying session (builds, servers, measurements, crash and HA runs, memory check, push), or a code-only session (reading, design and its model, code with `-fsyntax-only`), which hands over its commits and a `verify.md` (what to run, conditions, pass line) and closes.
- Applies at: Handoff
- Case (2026-12-23): on PR 9330 the handoffs of `log-pool` and `malloc-move` asked for release and optdebug builds, A/B runs, kill -9 and HA tests, a day after the user had settled that one session verifies the merged result (principles.md, "Several sessions on one PR write code only"). The host load reached 393. The user: "세션은 조사 및 구현만 하고 빌드 및 검증은 28848 한 세션이 다하기로 한거 아니었나?"
- Source: user feedback

### P57 — six sessions built and measured side by side until the host load passed 600
- Rule: Heavy work of all sessions takes turns through `tools/heavy/heavy` (work-session.md), one build and one test side by side; an idle lane while work waits is as much a miss as an overload, so `heavy status` is read at every report and the next job is moved up; the load average and `/proc/stat` count every container of the physical host, so our own share is read first from `cpuacct.usage` of `/sys/fs/cgroup/cpu,cpuacct`; when that share is what fills the CPUs it may use (`nproc`), the orchestrator lists the running builds, CTP runs and servers with their owners, tells who goes next and stops work no decision waits for, before the user has to ask.
- Applies at: Handoff
- Case (2026-12-23): two full builds (`-j 24` and `-j 2`), three CTP containers, four servers under measurement and model checkers ran at once on 32 CPUs. A fresh build stood at 70 of 1,786 steps, and cycle counts of one build spread by up to 1.45 times. The orchestrator only asked single sessions to do less. Measured after the turns were set: this container used about 8 cores while the host's 64 CPUs were nearly all busy with other containers; that evening the user gave this container 16 CPUs of its own. With one lock for everything the container then used 1.2 of its 16 CPUs while a build waited 8 minutes for a test: "우리 이제 16코어랑 메모리 따로 받아서 적절히 병렬로 돌려도 되거든? 잘 효율적으로 오케스트레이션해". The user: "야 부하심한것들 오케스트레이션좀 해. 부하가 너무 심해 환경에."
- Source: user feedback
