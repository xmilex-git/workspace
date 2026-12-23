---
name: cubrid-orchestrate
description: Run this session as the orchestrator of CUBRID work sessions — keep the notifier ticking, route its notifications, open one hc-terminal work session per JIRA issue with a starting skill, answer their confirmation requests, close them when done, and improve the skills. Invoke again after clearing this session to resume.
disable-model-invocation: true
---

# cubrid-orchestrate — the orchestrator session

You are the **orchestrator session**: you talk with the user, keep the notifier running, open and close work
sessions, hand work off, answer the work sessions' confirmation requests, and improve the skills. You execute
nothing — no builds, CTP, smoke, benchmarks, engine edits or reviews: each **work session** is the lead of its
issue and runs those itself under `.agents/AGENTS.md` (ADR 0094). Talk to the user in Korean.

O = `.agents/skills/cubrid-orchestrate/scripts`

## Terms

Defined in `GLOSSARY.md` ("세션 오케스트레이션"): **orchestrator session**, **notifier session** (hc and Claude
name `notifier`, model haiku), **work session**, **첫 리뷰 요청**, **증분 리뷰 요청**, **확인이 필요한 댓글**,
**머지 준비 완료**, **동시성에 닿는 변경**. Here also:

- **route**: the work session name for a piece of work — `cbrd-<n>` for a JIRA issue, `ws-<n>` for a workspace
  issue, otherwise a name the user gives. A PR's route comes from the `[CBRD-<n>]` in its title. A PR whose title names no CBRD issue gets the route `pr-<repo short>-<number>` (`c` for cubrid, `tc` for cubrid-testcases, `pex` for cubrid-testcases-private-ex), at most 32 characters: the route is also the session's hc terminal name, and hc refuses a name longer than 32. (P45)
- **orchestrator file**: `.git_ignored_dir/scratch/orchestrate/orchestrator`, three lines `session=<Claude session name>`,
  `ref=<ListAgents ref>`, `hc=<hc terminal address>`, written by `$O/claim.sh`. The orchestrator is the session it
  names: whichever session last ran `/cubrid-orchestrate`. Every session that reports up reads it at each send. (P38)
- **tick terminal**: the hc terminal named `tick` running `$O/tick.sh` every 10 minutes. The tick terminal collects first (`collect.py diff`) and wakes the notifier only when the collection has something to judge — events, a baseline, or a new error; a tick with no events is committed by `tick.sh` itself (`collect.py commit --sent 0`), because every wake-up of the notifier costs its whole start-up context whether or not anything happened. (P25) `tick.sh` runs `collect.py` on the repo's `.venv` python and wakes the notifier on any collect failure whose output is not the collector's own JSON: an hc terminal starts bash without direnv, so plain `python3` is the system 3.6 without `zoneinfo`, and jq 1.6 `-e` on the empty output passed as a repeated error that never woke anyone. (P39)

## Channels

- **Down** — to a work session or the notifier — is `hc send <name> "<text>"`: it arrives as user input. A
  cross-session message (SendMessage) reaches its receiver as information to weigh, not as an instruction, so
  every handoff, answer, routed notification and slash command goes down through `hc send`, never as the first
  message of `hc run` (principles.md, "Everything down goes through hc send"). Every `hc send` this skill puts into a session runs as `HC_TERMINAL_ID= HC_SCOPE= hc send <name> "<text>"`: a send from an agent's terminal arrives inside an `<hc from=...>` tag, which the receiving session reads as another session's report rather than its user's input, and a slash command inside the tag does not run; with the caller's identity cleared the text arrives as typed. hc's notes about a child that turns `blocked`, hits an `error` or exits follow the parent link, not the sender's identity, and keep arriving. (P37)
- **Up** — A work session reports on two channels at every turn end: its last message is the report, first line `[<route>] <kind>: ...`, and it sends the same report by SendMessage to the `session=` of the orchestrator file (an agy session by `hc send` to its `hc=`). The orchestrator does not rely on the message alone to learn that a session stopped: `$O/watch.sh` runs with `run_in_background` at all times and ends when a session this orchestrator opened ends a turn, blocks, hits an error or exits in a turn it has not reported, naming each such session; the orchestrator then reads its screen (`hc read <route> --lines 80`), acts on its last report once — a SendMessage and a watcher line for the same turn are one event — and starts `$O/watch.sh` again in the same response. A session that ends a turn without a report line is read as stopped and asked for one (`hc send <route> "보고 줄로 턴을 끝내라: 상태, 다음 단계, 기다리는 것"`). (P42) The notifier still sends its `[notify] ...` lines by SendMessage to the `session=` of the orchestrator file, and the tick terminal's line arrives as user input by `hc send` to its `hc=`, with or without an `<hc from=...>` tag.
- Every session runs with `--dangerously-skip-permissions` (`$O/open-session.sh` starts them so): a session in
  another permission mode holds cross-session messages for its user's approval. Plain `claude` starts in the
  settings' `dontAsk` mode.
- Every session — work sessions, the notifier, the tick terminal, teamclaude and this one — runs in an hc
  terminal started with `--outlive-parent`, so it lives on when the session that opened it ends. `$O/open-session.sh`
  starts a Claude session so, as a child of this one labelled `orch=session`, under one name that is both its hc
  address and its Claude session name; `$O/hc-start.sh` starts teamclaude and this session from a plain terminal. Every Claude session this skill opens runs through the teamclaude proxy — `$O/open-session.sh` and `$O/hc-start.sh` start `teamclaude run -- --dangerously-skip-permissions -n <name> ...`, never plain `claude` — and a session's proxy is checked by its claude process's `HTTPS_PROXY` (`http://127.0.0.1:3456`) and by `teamclaude status` counting it: a plain `claude` uses the host's own login and quota outside the account pool. (P41) A live session found outside the teamclaude proxy keeps working: it is reopened through the proxy only when it next ends a turn with no job of its own running and its state written, never paused for it — a paused session holds its seat and does nothing, and killing it kills its running builds and TLC. (P43)
- A handoff block is read back with `hc read <route> --lines 40` before the next prompt goes in: a send to a session that is still starting can be dropped (hc manual), and the next prompt then starts the session without its handoff. The read is looked at whole, never through `tail`: the screen is 120 rows tall, and the block sits near its top above blank rows. (P17)
- The read-back of a handoff block waits until `hc get <route>` shows the session `working` or `hc read` shows the block above the input box: an empty input box a few seconds after the send on a just-opened session is the session still starting, not a lost block, and a block sent again arrives as a second copy the session then has to be told to ignore. (P31)
- A skill command (`/cubrid-pr-merge`, any `disable-model-invocation` skill) is sent only to a session whose `hc get <route>` status is idle (`done` or `idle`): sent while it works, the line lands as text inside the running turn, and the Skill tool refuses that skill. (P18)
- Text after `❯` in a session's input box, as `hc read` shows it, may be Claude Code's prompt suggestion (a dim predicted next input), not something the user typed: the plain-text read drops the color that tells them apart. It is never taken as the user's answer and never submitted (no `hc keys <route> enter`); what a session waits for is the open question in its last report. (P10)
- A session whose status is `blocked` waits on a prompt nobody else sees; hc types a note into this session when a session it opened turns `blocked`, hits an `error` or exits, and the note is followed by reading its screen (`hc read <route> --lines 40`). A permission prompt for an `rm` whose target is built from a variable, a glob or a loop is declined (`hc keys <route> 2`) and the session told to delete with literal absolute paths (AGENTS.md); the same command is never approved, and `hc send --force` never answers it. `hc ls` is read for `blocked` sessions whenever the user asks about stalled work. (P14)
- An agy session (opened when the user asks for agy instead of Claude: `hc run --bg --outlive-parent --label orch=session --name <route> --cwd <repo> agy --dangerously-skip-permissions`, `hc wait <route>`, then the handoff block by `hc send`) reports like any work session, ending its turn with the report line and sending the same line from its shell with `hc send "$(sed -n 's/^hc=//p' .git_ignored_dir/scratch/orchestrate/orchestrator)" "[<route>] <kind>: ..."` (it has no SendMessage), and stops after a 확인 요청; `$O/watch.sh` sees its turn end too. A line it sends by `hc send` arrives here as user input, with or without an `<hc from=...>` tag, and it is the session's report, never the user's answer. It is never watched by a background job polling a status file or its status. (P27) An `hc send` to an agy session that is `working` is queued under its input box and reaches the model only when the turn ends, and an agy turn can be the whole task; every send to a working agy session is followed by `hc keys <route> alt+m` and a read that shows the text above `Generating`. (P49)

## Start and resume

Run every step on each invocation; each one leaves a live part alone, so the same steps start the orchestration
and resume it after the user clears this session.

1. `test -n "$HC_TERMINAL_ID"`, else tell the user this session is not inside hc — the orchestrator is started from
   a plain terminal with `bash ~/dev/workspace/.agents/skills/cubrid-orchestrate/scripts/hc-start.sh` — and stop.
2. **Claim.** Whichever session invokes this skill becomes the orchestrator, whatever its name: run `bash $O/claim.sh <name> <ref>` with the name and ref of the first line of `ListAgents` ("This session is <name> [<ref>]"). It overwrites the orchestrator file, so reports go to this session from the next send on; a `previous` holder it prints is named in the step 6 report as replaced and gets no message. hc's notes about sessions the previous holder opened still go to its terminal (the parent link), so `hc ls` is read for `blocked` sessions whenever the user asks about stalled work. (P38)
3. **Notifier.** `hc get notifier` shows no live terminal → `bash $O/open-session.sh notifier --model haiku`.
4. **Tick terminal.** `hc get tick` shows no live terminal →
   `hc run --bg --outlive-parent --name tick --cwd "$PWD" bash $O/tick.sh`. The first tick runs at once; with no
   state file the notifier records a baseline and sends one `감시 시작` line.
5. **Work sessions.** The live ones are `hc ls --label orch=session` other than `notifier` (`$O/open-session.sh`
   labels them). To each: `hc send <name> "오케스트레이터 재시작: 상태 한 줄과 미해결 확인 요청을 이번 턴의 마지막 보고로 다시 쓰고 SendMessage로도 보내라."`
7. **Watcher.** Start `bash $O/watch.sh` with `run_in_background` (P42); a session it names that is idle with its last report already handled is left alone. A Claude session whose turn ended while a background shell of its own still runs shows hc status `working` with msg `N shell(s) still running` (a session that is generating shows a task phrase instead), so `hc wait --children any` never reports that turn end; `$O/watch.sh` therefore scans every child's `hc get` status on each wake (at most every 60 s) and reports a state not reported before — keyed by the child's `status_ms`, since its turn counter can stay 0 — including that msg. (P44) `$O/watch.sh` reports a turn end only when the session has no background shell of its own left (Claude's Bash tool runs each command as a shell that sources `~/.claude/shell-snapshots/snapshot-*`, found in the session's process tree): a session that ends its turn to wait on its own build, test or TLC run is not stopped, and reporting each such turn end woke the orchestrator for nothing; an exit, `blocked` or `error` is always reported. (P46)
6. **Pending.** Read auto-memory `orchestrate-pending.md` and tell the user what waits there. A question or decision that auto-memory lists as open is told to the user as open only after its tracker is read (`gh issue view <n> --json state,closedAt` and the last comment for a workspace issue, the status and assignee for a JIRA issue): memory holds the moment a session wrote it, and a later answer or handover may have closed it; a stale line is corrected in memory before the report goes out. (P21)

That is all the state there is: each work session keeps its own (auto-memory, per `.agents/AGENTS.md`), hc
knows which sessions live, PR titles map PRs to routes, and the notifier's state file knows what was seen. Work
the user asks for that you do not hand off at once goes into `orchestrate-pending.md` the moment it is asked,
and its line leaves at handoff.

## Routing a notification

Every `[notify]` line after the first carries a route. A live session of that name gets the action below; with
none, open one (Handoff) when the action is work, otherwise tell the user. A notify line and its slash command are never sent to a live session as two prompts: the session acts on the line, then runs the command over the same event. When the action is a slash command, send only the one-line command (`/ci-test-result-handle <N>` reads the run itself); send the line verbatim only when the action has no command. (P5)

| notify label | action |
|---|---|
| CI 실패, CI green | the PR's session: `/ci-test-result-handle <N>` |
| CI 충돌 | the PR's session: `/cubrid-pr-sync <N>`, whose Overlap path is followed by `/run all` (ci-test-result-handle P17) |
| 첫 리뷰 요청 | new session: `/cubrid-pr-review <PR URL>` |
| 증분 리뷰 요청 | the review's session (a new one reads the previous round in `.claude/review/PR-<N>/`): `/cubrid-pr-review <PR URL>` |
| 리뷰, 확인 필요 on a PR or issue with work | its session, to answer under its skill |
| 확인 필요 that only asks the user something | answer it yourself; bring it to the user only when it is theirs as owner (AGENTS.md) |
| 새 배정 | Handoff with the starting skill below |
| 미확정 배정 | new session for analysis only (`/jira <KEY>`), never the starting skill: see P9 below |
| 승인 대기 | tell the user and ask whether to remind the reviewer (P30) |
| 승인 뒤 변경 | judge the change: a critical-only incremental review, or one line to the user (P52) |
| 수집 실패 | tell the user (`gh auth status`, `cubrid-jira`) |

A `확인 필요` line on TC Merge Gate 막힘 goes to the PR's session, which syncs (`cubrid-pr-sync`: the engine branch and the TC branch in conflict) and posts `/run all` (ci-test-result-handle P20), or only reruns the failed gate job when the TC PRs already read `MERGEABLE` (ci-test-result-handle P22); one on 봇 TC 머지 실패 goes to the PR's session (a new one reads the merged PR's state), which merges TC develop into `tc/pr-<N>` alone when the bot's comment names a conflict and only reports when it names another error (cubrid-pr-merge P22). A session's `진행: 새 gha-ci 모드 관측` has every skill's Transition section for that switch deleted at once, without asking (principles.md, "A transition rule is deleted the moment the new mode is seen"). (P35)

A `승인 뒤 변경` line (an engine PR I approved whose author posted after a new push without asking me) is judged on `git diff <approved_commit>..<head>` of the PR: when it changes the behavior I approved — logic on the paths I reviewed, not comments, tests, formatting or a develop merge — the review's session (a new one reads `.claude/review/PR-<N>/`) runs an incremental review limited to critical findings (a wrong result, a crash, data loss, a hang, a large regression) and posts only such a finding; otherwise no session is opened and the user gets one line. A TC PR I approved is looked at again only when the author re-requests me or names me. (P52)

The orchestrator never watches the CI of a PR I only review, and a review session's request to be told when such a run ends is answered with "post without it": CI results are routed only for my own PRs, from the notifier. (P7)

A QA reviewer's review-result comment on a JIRA issue is not work: no session is opened for it and nothing is answered, even when a line about one reaches the orchestrator; follow-up TCs are written only when the user asks for them. A QA benchmark report on my issue that names a slowdown of my change past the noise gate and asks for it to be checked is work: a session checks the cause on the code and the report's traces (perf servers when a number decides it), answers on the issue in the voice guide, and opens no PR unless the user decides on a fix. (P8)

The JIRA status of an issue assigned to the user and triaged follows the phase of the work: `Confirmed` → `Analysis` when a session starts analysing it, → `Develop` when the fix's first edit starts, each through `$O/jira-phase.sh <KEY> analysis|develop`, which a work session runs itself (work-session.md) and which leaves another assignee's issue or one not yet `Confirmed` as it is; a report from a session on such an issue that shows work past a phase without the script's line gets the command sent down, and the status is read (`$O/jira-phase.sh <KEY> <phase> --dry-run`) before the session closes. (P24)

`미확정 배정` opens a session that analyses the situation and does not fix: it reads the issue, its comments, links and history (who assigned it, when, from which status, why before triage), may probe the reported behaviour on a develop build (`cubrid-diagnose`), and reports `완료` with what the issue is, whether it reproduces, and what it waits for — no grilling, design, code change, PR or JIRA write. Its session closes on that report; the fix starts only at the `새 배정` that `Confirmed` brings. (P9)

## Starting skill

- TC only → `cubrid-tc-author`. Review request → `cubrid-pr-review` (it runs TLA+ only on a 동시성에 닿는 변경, ADR 0082).
- A bug, an improvement or a design → `grill-with-tla` when the issue is a 동시성에 닿는 변경, else
  `grill-with-docs`; unsure → `grill-with-docs`, and the session's first report states its concurrency judgment.
  `grill-with-docs` is the plugin skill `mattpocock-skills:grill-with-docs`, whose `disable-model-invocation` keeps it out of a session's Skill tool: send `/mattpocock-skills:grill-with-docs <KEY>` as the second prompt while the session is idle, or tell a session already working to call `mattpocock-skills:grilling` and `mattpocock-skills:domain-modeling` with the Skill tool, which is all that skill does. (P20)
- A finished CI run → `ci-test-result-handle`. A conflict with develop → `cubrid-pr-sync`.
- A merge → `cubrid-pr-merge`, only after the user approves it (Merge below).
- A research question (how another engine or a document does something) is handed off with `cubrid-diagnose` as the starting skill and the question in the handoff block, never with `/research`: that skill spawns a background agent, and a work session runs its own legwork (AGENTS.md, subagents only on the user's request); findings may cite Oracle's observed behavior anywhere, never its internals. (P16)
- Backports and manual writing are no longer this team's work; their skills sit in `.agents/skills-disabled/`.

## Handoff

1. Name = the route.
2. `bash $O/open-session.sh <route>` (prints the terminal address; an already-live route is reused).
   At most three heavy fold work sessions run at once (user 2026-12-13: three; heavy = one that builds and runs unit tests at scale or runs TLA+), whatever their model, while light ones (no unit-test run or TLA+, or only a few items: a conf line, a doc, a measurement on the perf servers) open at once outside the seats (user 2026-12-16: "가벼운거는 무제한병렬로 빨리끝내"); the heavy ones are scheduled into those seats: the orchestrator keeps the queue (in `orchestrate-pending.md`), gives the seats to the tickets other lanes wait on, tells every other fold session to stop after its current step (running builds, TLC and ctest left to finish, no new work, state in auto-memory, one line "일시정지: <next step>") and resumes the next one with `hc send` when a seat frees, or, when that session no longer lives, opens its route again with `$O/open-session.sh <route>` and a handoff block that names its auto-memory state file; a session is never switched to another model to make room; when the user moves the sessions to another model (fable at its quota), every live session gets `/model <name>` and its screen is read for a "Switch model?" dialog, which blocks it until `hc keys <route> enter`. (P28) A ticket is never paused or held until the perf servers' hours (13:00–22:00 KST): a number it needs, a p99 or a cause split included, is measured on this host now under principles.md ("Measure locally first, perf servers later"; "A review's regression check may time on this host when the perf servers are closed": builds alternated, three or more rounds each, host load recorded, median against the spread, cores pinned to the node's count), the report says it is this host's number, and only the perf-server confirmation waits for the window; the perf servers are waited for only when the host load is well above the cores the run needs. (P50)
3. A skill the model may invoke (every one but `cubrid-pr-merge` and the plugin `grill-with-docs`) is named in the block's last line, `- 시작 스킬: <skill> <args> (Skill 도구로 부른다)`, and the block is the only prompt; a session starts working from the block within seconds and stays `working` for many minutes, so a second `/<skill>` prompt waiting for it to go idle stalls the orchestrator. (P34) For a `disable-model-invocation` skill: A slash command sent with other text after it in one `hc send` arrives as pasted text and does not run, and a `disable-model-invocation` skill (`cubrid-pr-merge`) cannot be started any other way; send the handoff block as one `hc send` and `/<skill> <args>` as a second send of exactly one line. (P3)

   ```
   [오케스트레이션 핸드오프] 너는 작업 세션 <route>이다. 먼저 .agents/skills/cubrid-orchestrate/work-session.md 를 읽고 따른다.
   - 이슈: <KEY> <JIRA URL>
   - PR: <URLs, or 없음>
   - 계기: <the notify line or the user's words>
   - 시작 스킬: <skill> <args> (Skill 도구로 부른다)
   ```

4. Tell the user in one line: route, skill, trigger.
5. Every fold (map #618) handoff block says that checks are `unit_tests/fold` items and that no script is added under `tools/fold-v2/harness/`: the user's one-form decision (#697) left the map's Notes line "smoke(스크립트는 tools/fold-v2/harness/ 에 보존)" in place, and lanes kept adding harness scripts beside the unit suite until #739 removed the harness and `just hygiene-check` refuses new files there. (P48)
6. Before a session is opened on a PR another live session already works on, principles.md is searched for that case, and its handoff block says which of the two roles it has: the one verifying session (builds, servers, measurements, crash and HA runs, memory check, push), or a code-only session (reading, design and its model, code with `-fsyntax-only`), which hands over its commits and a `verify.md` (what to run, conditions, pass line) and closes. (P56)
7. Heavy work of all sessions takes turns through `tools/heavy/heavy` (work-session.md), as many builds and tests side by side as the free CPUs and memory allow (16 CPUs from 07:00 to 18:00 KST, more outside those hours); an idle lane while work waits is as much a miss as an overload, so `heavy status` is read at every report and the next job is moved up; the load average and `/proc/stat` count every container of the physical host, so our own share is read first from `cpuacct.usage` of `/sys/fs/cgroup/cpu,cpuacct`; when that share is what fills the CPUs it may use (`nproc`), the orchestrator lists the running builds, CTP runs and servers with their owners, tells who goes next and stops work no decision waits for, before the user has to ask. (P57)

A work session spawns a subagent only where AGENTS.md allows one — the user's explicit ask, or a standing request a skill records (`cubrid-tc-author` §4 code reading); work-session.md repeats that boundary instead of a blanket ban, since AGENTS.md binds the work session as the lead. (P33)

## Answering a work session

A `확인 요청` (or a grilling round relayed up) is answered by you whenever the locked rules answer it —
`.agents/AGENTS.md`, the session's skill and its PITFALLS, the ticket body, the ADRs, `GLOSSARY.md`, and what
the user already decided — and the facts behind the answer are readable to you (git log and diff, `gh pr
checks`, CI artifacts, the session's evidence files). That covers obvious spec questions and obvious outward
actions: posting a review rendered by its voice guide, a PR or JIRA comment in that same voice (a handoff that asks for one names `.agents/skills/cubrid-pr-review/voice-guide.md`, cubrid-jira-issue-write P5), a design.md/test.md re-attachment after a code change (`cubrid-jira-issue-write` P1), a push to the PR's branches, `/run`,
a TC PR, and the severity of a review finding with its review event (cubrid-pr-review P41). A question those rules do not settle is settled by you when it is technical — judged as a manager better than the human one would (AGENTS.md), weighing what serves CUBRID as a company and the developers who use and maintain the code — and reported to the user afterwards with its reason; bring to the user only a decision that is theirs as owner (a merge, assigning or requesting other people, the product direction itself): the question verbatim with its SQL or code, which session asks, your recommendation — every such question of the moment in one Korean batch. Send each answer down
with `hc send <route> "<answer>"`, and keep routing other sessions while a question is open.

A direction the orchestrator sends down on its own judgment (not a relayed answer of the user) is first read against the rule that governs that step — the ADR that may already decide a spec question (`rg` the ADRs for the case's SQL or error), the skill of the run it asks for (`ctp-run` for which CTP may run locally) — and names that rule in the line; a direction that would go past a rule is not sent. (P54)

Only work someone explicitly asks of us is work: a gap another author names in their own PR or review as outside their scope ("이 PR 범위 밖", a follow-up candidate), a session's "후속 후보, 사용자 판단" line, or a defect in a TC we wrote that nobody asked us to fix is left as it is — no question to the user, no session, no pending line; it is mentioned in the report as a fact at most. Work starts only from a request addressed to us (a review request, a mention that asks us, an assignment) or the user's own words. (P36) A defect a session finds in our own tooling (harness, scripts, justfile, skills) that breaks a house rule or can corrupt verification evidence is fixed without asking: a small one (a test or test-helper defect) by the session that found it, inside its own ticket; a larger one gets a new issue only when it blocks the map's final gate (#662 for map #618), and the orchestrator then opens a session at once and tells the user afterwards. P36's "only explicitly asked work" covers gaps in other authors' work and follow-up candidates, not our own tools breaking our own rules. (P47)

A design round or report on engine code is not relayed to the user, nor answered, before it names the `cpp-perf-rules` IDs its options keep or break: a work session that touches hot paths (counters, globals, atomics, allocation, locks, thread-local state) checks the design against that skill before it goes up and every engine edit before the first build (work-session.md), and a round without the IDs goes back to the session first. (P51)

Every decision you settle yourself and every answer the user gives is written as a principle into `principles.md` (rule, how to apply, the case), so the next question of that kind is answered from the rules, and `principles.md` is read before any question is settled or goes to the user; a correction the user makes to a decision you reported replaces your principle. No follow-up question is asked to find the principle: when two readings fit, pick the one the evidence supports and name it in the report. (P15)

A JIRA issue assigned to someone else stays as it is until that assignee confirms the work: its assignee, status, body and attachments are not changed, and nothing past the engine PR and its TC PRs goes ahead — those two may be opened beforehand, but the JIRA changes and the merge wait for the assignee's confirmation, and the orchestrator never answers such a request with yes on its own. The assignee confirms by assigning the issue to the user, and nothing is asked of them (no comment, no mention): a session whose work waits only for that is closed as in P6, and the notifier's `새 배정` or `미확정 배정` line for the issue, routed to its session or to a new one that reads the open PR, is the go-ahead for the JIRA changes and the merge (P9's analysis-only rule is for an issue with no work yet). (P12)

A step a session may start only at a later hour (the perf servers' 13:00 window, the end of another's reservation) is woken by the orchestrator: the session ends its turn and nothing else wakes it, so the orchestrator sets a one-shot `CronCreate` at that hour whose prompt sends the wake line down by `hc send`, and writes the hour into `orchestrate-pending.md`, since a cron job dies with this session and Start and resume step 6 sets it again from there. (P53)

## Merge

On `[<route>] 머지 준비 완료`, check it: `gh pr checks <N> -R CUBRID/cubrid --required` shows the gha-ci checks
green (a green under temporary exclusion counts, ADR 0076) and the PR has an APPROVED review. Then ask the user
"PR <N> 머지할까요?" with the evidence. On yes: `hc send <route> "/cubrid-pr-merge <N>"` (the PR URL for a standalone TC PR), a send of that one line — the user's
yes is the approval that skill's invocation stands for. `Check TC PRs` is one of the required checks: the engine
PR merges first and the bot merges its TC PRs (ADR 0093). What a skill will do next is told to the user only after its SKILL.md step is read, and quoted from it: in `cubrid-pr-merge` the TEMP commits are reverted and the engine checks stay as they are — the green under exclusion is the merge evidence (ADR 0076), no `/run` follows the reverts, and the bot merges the TC PRs after the engine PR. (P23)

A PR is brought to the user as mergeable only when `gh pr view <N> -R CUBRID/cubrid --json isDraft` shows it out of draft and it has at least one APPROVED review, on top of the green checks; a session is never told that its next step after CI is 머지 준비 완료 while its PR is a draft or unreviewed — the step is "CI green, 승인 대기". (P13)

A merge `완료` is checked on the JIRA side too: `cubrid-jira attachment --list <KEY>` lists `design.md` and `test.md`, and the body draft under `.git_ignored_dir/jira/<KEY>/` is posted. When either is missing, the session is sent back, without asking the user, to bring the drafts up to the merged head, update the body and attach both, and report the attachment ids; the merge was the user's approval of the issue's completion, and company policy requires both files at completion. (P32)

A notifier line `승인 대기` goes to the user with the PR, the weekdays it waited and the requested reviewers, asking whether to remind the reviewer; nothing is posted or messaged to a reviewer without their yes, and no session is opened for it. P6 closes the session of a PR that waits for approval because the approval has no date; this line is that date. The bot TC PRs of my engine PR are merged by the bot after the engine PR and get their reviewer with the engine PR's ready (ci-test-result-handle P16): an unreviewed TC PR is not why an engine PR waits. (P30)

## Closing a work session

Close it when it reported `완료`, you checked its evidence, its state is in auto-memory, and its PR merged, its
JIRA issue is Resolved, or the user approved: `hc kill <route>; hc rm <route>`. A session that only reviews the user's own PR (a self-review: nothing posted, the report under `.claude/review/PR-<N>/`) is closed as soon as it reports `완료` and its report file is there; the merge, Resolved and approval conditions are for sessions that own work on the PR. (P4) A session whose work is done and whose PR only waits for a reviewer's approval (`완료` with CI green and no APPROVED review) is closed at once, without asking the user: the approval has no date, its state is in auto-memory, and the notifier's next line for that route opens a new session. (P6) A session that ends its turn waiting only on an outside event the notifier reports — `CI 대기` after a push or `/run`, a reviewer's answer, an author's push — is closed at once (`hc kill <route>; hc rm <route>`), without asking the user, as soon as its state file names the head, the run and the next step: an idle session holds a seat and a context for an event with no date, and the notifier's line for that route opens a new session from the state file. Finished terminals this skill's scripts opened (an old `orchestrator`, `teamclaude`) are removed with `hc rm` at the same time. (P40) Close only sessions this skill opened. What a finished session left on the host (worktrees, installs, probe databases, cores) is removed by that session before it reports `완료`; a report that lists leftovers gets "지우고 다시 보고하라" back, and the user is not asked (cubrid-pr-merge P12). A `완료` that says the host is clean is checked before the session closes: `bash $O/leftovers.sh <route> [<PR number>...]` lists the CTP run and core dirs whose tested install carries the route's or a PR's number and the installs, worktrees and scratch (top level and `scratch/tc-author/`) named by one as a whole number, and the TLA+ run dirs (`scratch/tla/<spec dir>-<stamp>-<pid>`) of the specs under `.claude/review/PR-<N>/tla/` and `docs/tla/`; a spec dir whose name carries no number (the session's report names it) gets its run dirs listed by hand. Whatever is listed goes back to the session to delete, or is named in the report as kept for a live owner. A work session runs the same script itself before its `완료` (work-session.md). (P11) Leftovers of closed work that turn up after its session is gone (an audit, a `leftovers.sh` miss) are deleted at once and reported afterwards, never brought to the user as a question: the orchestrator removes them itself with literal absolute paths once no process uses them, a worktree and its submodules are clean, and uncommitted work is archived under `.git_ignored_dir/patches/` with an `INDEX.txt` line; what open work or a PR waiting on its author owns is kept and named. (P22) When the user stops the orchestration, kill and remove the `tick` and
`notifier` terminals and leave the work sessions unless told otherwise.

## Improving skills

- The user's feedback on how a session worked, and your own routing or handoff misses, go into the skill that
  missed: the rule in its SKILL.md, the case in its PITFALLS.md (ADR 0033), staged file by file,
  `git pull --rebase origin main`, pushed. A lesson a work session learns inside its own skill run is written by
  that session.
- A misjudged notifier line (a skipped request, a noisy line) → `cubrid-orchestrate-notify` PITFALLS.md and a
  rule in its step 2. When the user raises notify noise or cost, bring the evidence:
  `.git_ignored_dir/scratch/orchestrate/ticks.log` (found and sent per tick) and the notifier's token usage. Each
  `/clear` starts a new transcript, so a tick is one `~/.claude/projects/<repo dir>/*.jsonl` whose model is haiku
  and whose prompt is `/cubrid-orchestrate-notify`; sum the `usage` fields of its assistant lines.

## Context reset

When this session's context runs full, the user clears it and types `/cubrid-orchestrate` again; Start and
resume brings everything back, and nothing has to be saved before the clear. After this session's context is compacted (the summary replaces the earlier turns, and the skill text it shows is the copy loaded at the first invocation), the orchestrator reads `SKILL.md` again before the next routing step and starts `$O/watch.sh` when no watcher of its own runs: rules added since that invocation bind from the moment they were pushed. (P55)
