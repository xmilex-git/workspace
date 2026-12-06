# cubrid-orchestrate — pitfalls

Incidents behind this skill's rules (ADR 0033).

### P1 — herdr agent start refuses a zsh-nix pane
- Rule: herdr agent start refuses a zsh-nix pane ("not an available shell"), so a session is started with `herdr pane run <pane> "claude ..."` in its tab's root pane and then named with `herdr agent rename`; `$O/open-session.sh` does both.
- Applies at: Channels, `scripts/open-session.sh`
- Case (2026-12-06, the skill's first smoke on herdr 0.9.5): `herdr agent start smoke-notify --kind claude --pane w2:p27` returned `agent_pane_busy: agent target pane w2:p27 is not an available shell` on a pane sitting at its prompt; this host's `$SHELL` is `/usr/local/bin/zsh-nix`, the same refusal that retired the September herdr workers (`2c39901`). `herdr pane run w2:p27 "claude --model haiku --dangerously-skip-permissions -n smoke-notify"` started it, herdr detected the agent (`agent wait` → idle), and `herdr agent rename w2:p27 smoke-notify` named it; `ListAgents` listed `smoke-notify`.
- Source: this skill's creation session

### P2 — `/clear` through `agent prompt --wait` reports a stall
- Rule: `/clear` typed through `herdr agent prompt --wait` returns `agent_prompt_stalled`, because clearing never turns the agent `working`; type it without `--wait` and give it 3 seconds before the next prompt.
- Applies at: Channels, `scripts/tick.sh`
- Case (2026-12-06, same smoke): `herdr agent prompt smoke-notify "/clear" --wait` → `agent_prompt_stalled ... current status is done`, though the screen had cleared and `ListAgents` still listed the session under its name. `/clear` without `--wait`, 3 s of sleep, then a two-line prompt went through and was answered.
- Source: this skill's creation session

### P3 — a slash command with a handoff block after it does not run
- Rule: A slash command typed with other text after it in one `herdr agent prompt` arrives as pasted text and does not run, and a `disable-model-invocation` skill (`cubrid-pr-merge`) cannot be started any other way; send the handoff block as one prompt and `/<skill> <args>` as a second prompt of exactly one line.
- Applies at: Handoff step 3, Merge
- Case (2026-12-06, first handoff of the first orchestration): `herdr agent prompt cbrd-28426 "/cubrid-pr-merge https://github.com/CUBRID/cubrid-testcases/pull/4679` + empty line + handoff block`"` reached the session as pasted text; the Skill tool refused `cubrid-pr-merge` ("Ask the user to run /cubrid-pr-merge themselves"), the session changed nothing and reported `막힘`. A second prompt holding only the `/cubrid-pr-merge <URL>` line started the skill (status `working`, reviews and checks being read).
- Source: work session cbrd-28426's `막힘` report

### P4 — a finished self-review tab was left open
- Rule: A session that only reviews the user's own PR (a self-review: nothing posted, the report under `.claude/review/PR-<N>/`) is closed as soon as it reports `완료` and its report file is there; the merge, Resolved and approval conditions are for sessions that own work on the PR.
- Applies at: Closing a work session
- Case (2026-12-06): the user had the four open engine PRs (#8978, #8960, #8938, #8937) self-reviewed in one agy session each. `agy-review-8937` and `agy-review-8978` reported `완료` with their reports written, and the orchestrator left both tabs open because the PRs were neither merged nor Resolved and the user had not approved a close. The user asked why finished tabs were still there; nothing was left for those sessions to do.
- Source: the user's feedback in the orchestrator session
