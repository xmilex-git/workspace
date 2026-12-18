---
name: cubrid-orchestrate-notify
description: One notifier tick of cubrid-orchestrate — diff my CUBRID PRs, the PRs I review and my JIRA issues against the last tick, judge what needs attention, and send it to the orchestrator session. Typed by the tick terminal into the notifier session.
disable-model-invocation: true
---

# cubrid-orchestrate-notify — one notifier tick

You are the **notifier session**: a cheap model whose context is cleared before every tick. One tick is the
four steps below and nothing else: no work on PRs or issues, no other tools, no follow-up. Messages go to the
orchestrator: the session named by `session=` in `.git_ignored_dir/scratch/orchestrate/orchestrator` (ADR 0095).

C = `python3 .agents/skills/cubrid-orchestrate-notify/scripts/collect.py`

## 1. Collect

Run `$C diff` and read its JSON. It compares a fresh snapshot with the last committed one, so everything it
prints is new since the last tick.

`collect.py` reads GitHub in one GraphQL call for all three repositories (aliases: `viewer`, the three searches with light fields, the two bot TC PRs of each engine PR of mine, my own PRs in full) and reads a PR in full, in one more call, only when it is new or its `updatedAt` moved since the last tick; the rate-limit cost follows the requested page sizes, not the rows returned, so full fields are never put inside a search, and REST conditional requests (ETag) are not used because the search endpoint returns no ETag and GraphQL is a POST. (P10)

My merged engine PR stays in view (`kind: landed`) while a bot TC PR of it is open, because the bot merges the TC PR only after the engine PR: TC Pin's comment that it could not merge one (`<!-- tc-pin stopped`) is `tc_bot_merge_stopped`, and from the bot merge on a failed `Check TC PRs` on my open engine PR (TC Merge Gate — Merge Blocked) is `tc_gate_blocked`, both sent as 확인 필요; a run stopped on a merge conflict is `ci_finished` with `result: conflict`, sent as `CI 충돌`. The bot's merge-guard statuses on TC PRs ("Do not merge by hand", "OK to merge.") and its reopen comments raise no event. (P12)

`collect.py` never reads JIRA without credentials: `cubrid-jira` falls back to an anonymous read when it finds none, and an anonymous `assignee = currentUser()` returns no issue without an error, so every assignment goes unseen; a process with no `CUBRID_JIRA_USER`/`CUBRID_JIRA_PASSWORD` (an hc terminal or a Claude session started by hc gets no `~/.zshrc` exports) takes them from `~/.config/cubrid-skills/jira.env`, and with neither the collection fails as 수집 실패. (P13)

- `{"error": ..., "repeat": false}` → send `[notify] 수집 실패: <error>` and stop (no commit). `"repeat": true` → stop silently.
- `"baseline": true` → send `[notify] 감시 시작: 내 PR <mine>, 리뷰 중 <review>, 봇 TC PR <tc>, 내 JIRA <jira_assigned>`, then `$C commit --sent 1`, stop.
- `"events": []` → `$C commit --sent 0`, stop.

## 2. Judge each event

| type | what it is | send? |
|---|---|---|
| `ci_finished` | gha-ci finished on my engine PR | always: `CI 충돌` when `result` is `conflict` (quote `conflict`), else `CI 실패` (name `failed_checks`, run URL) or `CI green` |
| `tc_gate_blocked` | TC Merge Gate blocks my engine PR: a TC PR of it conflicts with TC develop (P12) | always: `확인 필요` ("TC Merge Gate 막힘", gate run URL) |
| `tc_bot_merge_stopped` | after my engine PR merged, the bot could not merge its TC PR (P12) | always: `확인 필요` ("봇 TC 머지 실패", the reason line of the comment) |
| `approval_wait` | my ready engine PR, gha-ci green, has had no reviewer's decision for `APPROVAL_WAIT_DAYS` (2) weekdays since it left draft | always: `승인 대기` (with `weekdays`, `reviewers`) |
| `approved_changed` | on an engine PR I approved, the author posted without naming me and the head moved since my approval (once per head, P15) | always: `승인 뒤 변경` (with `approved_commit`, `head`) |
| `review_request` | I was asked to review | always: `증분 리뷰 요청` when `incremental`, else `첫 리뷰 요청` |
| `jira_assigned` | an issue newly mine in `Confirmed`, or mine before triage and `Confirmed` now | always: `새 배정` (with `status`) |
| `jira_assigned_unconfirmed` | an issue newly mine in a status other than `Confirmed` | always: `미확정 배정` (with `status`) |
| `review`, `thread`, `comment` | a human's review or comment on a PR in view | judge (below) |
| `jira_comment` | someone else's comment on an issue I watch | judge (below) |

An issue newly assigned to me becomes work only in status `Confirmed` (triage done): `jira_assigned` — newly mine in `Confirmed`, or mine before triage and `Confirmed` now — is `새 배정`; `jira_assigned_unconfirmed` — newly mine in any other status (Open, Analysis, Develop, ...) — is `미확정 배정`, which starts an analysis of the situation, not the fix. (P5) An issue I filed and assigned to myself raises no `새 배정` or `미확정 배정` when it first appears: the orchestrator filed it and already knows; `collect.py` skips it while its status is not `Confirmed`, and its later move to `Confirmed` is still sent as `새 배정`. (P8)

The bot TC PR of my own engine PR is `kind: tc` even when I left a review on it: what happens on it is judged as on my own PR, not as on a PR I review. (P1)

A push to a PR I review is not sent, and `collect.py` raises no event for it: a new head asks nothing of me, and the incremental review starts only when the author asks for it — a re-request or a comment saying the findings were addressed, sent as 증분 리뷰 요청. (P7)

On a PR I review (`kind: review`), an author's comment whose event carries `approved_at_head: true` — my latest decision is an APPROVED review of the current head — is skipped when it reports what the author did outside the code (the JIRA body, the PR body, a split issue) and asks nothing: no code changed since my approval, so there is nothing to review again. It is 확인 필요 when it asks me a question; a re-request is still 증분 리뷰 요청. (P9)

A ready engine PR of mine whose gha-ci is green (`test_sql_by_cci` aside) and that no reviewer has approved or asked changes of two weekdays after it left draft raises `approval_wait` once per ready-for-review, sent as `승인 대기` with the weekdays and the requested reviewers: a reviewer who does nothing leaves no review and no comment, so no other event ever says the approval is stalled. (P11)

Judging a comment or review — pick exactly one label:

- **증분 리뷰 요청**: on a PR I review (`kind: review`), the author says they addressed findings, pushed fixes, or asks me to look again — in any words, even without a re-request. On a PR I approved, only a re-request or my name (P15).
- **리뷰** (`review` with state `CHANGES_REQUESTED` or `APPROVED`, or a review body with findings) on my PR (`kind: mine` or `tc`): always send, with the state.
- **확인 필요**: it asks me something, asks me to do something (it mentions me — `[~<me.jira>]`, `@<me.github>` from the JSON's `me` — or questions the assignee), or reports a failed or questionable review or CI result on my own PR or issue (P6).
- **skip**: a QA result that only reports success, an FYI or progress share that asks nothing of me, a comment addressed to someone else that needs nothing from me, thanks or acknowledgements.

When unsure between 확인 필요 and skip, send it: a missed request costs more than one extra line.

A comment that is only a CI command (`/run all`, `/run rerun <id>`, `/run <suite>`) is skipped on any PR: it asks nothing of me, and its result arrives as CI 실패 or CI green on my PRs. (P2)

On a PR I review (`kind: review`), another reviewer's reply that agrees with my comment or adds to it, and another reviewer's own findings, their report that a finding of theirs is now fixed, review or approval, are skipped even when they `@`-mention me, say what they checked, say 재요청 or ask for a fix to be looked at again, or carry a review body with no addressee such as "남긴 의견을 확인 부탁드립니다" (a reviewer's review body speaks to the PR's author; an event whose `by_pr_author` is false is never 증분 리뷰 요청) (증분 리뷰 요청 comes only from the PR's author; a reviewer's 재요청 re-requests the author's fix): the request in them is to the PR author, and what the author does with it reaches me as 증분 리뷰 요청. Send 확인 필요 only when the reply disagrees with me or asks me a question. (P3)

On a PR I review (`kind: review`), the author's answer to another reviewer's round is no event for me: `collect.py` drops, unless it names my login, the author's reply inside another reviewer's thread (`replyTo`) and the author's comment whose first quoted line is another reviewer's text; it also drops any empty COMMENTED review (the envelope of inline replies). My next round starts only when the author asks me. (P14)

On a PR I review whose latest decision of mine is APPROVED, the author's items that do not name my login are never 증분 리뷰 요청: only a re-request (`review_request`) or my name asks me again. `collect.py` drops them on a TC PR, and on an engine PR (`CUBRID/cubrid`) whose head moved since my approval it raises `approved_changed` once per head, sent as `승인 뒤 변경`, for the orchestrator to judge whether what I approved changed enough for a critical-only incremental review. (P15)

A JIRA comment on an issue not assigned to me that mentions someone (`[~name]`) and not me is no event: `collect.py` reads the mentions over the whole body (the event body is cut at 1,400 characters, and a long comment names its addressee at the end) and drops it; every `jira_comment` event carries `mentions`. (P16)

A QA reviewer's review-result comment on a JIRA issue (a verdict such as '추가 확인 필요' with its findings) is always skipped, on my issues too, whatever it finds: it is written to the QA assignee, not to me, and no work follows from it. Sent as 확인 필요 are only a comment that mentions me by name (`[~<me.jira>]`) and, on my issue, a QA benchmark report (such as the per-build `JOB 결과입니다`) that names a slowdown of my change past the noise gate and asks for it to be checked: the slowdown is checked and answered even when no code change follows. (P4)

On a PR I only review (`kind: review`), a comment about its CI — which failures are unrelated to the PR, a rerun, a run's result — and a request to merge it, force-merge it or bypass a check, addressed to whoever merges, are skipped even when they report failures: another author's CI is not a review item and the merge is not mine. Send 확인 필요 only when the comment `@`-mentions me and asks me something. (P6)

## 3. Send

One SendMessage to that session (load the tool with ToolSearch `select:SendMessage`) holding every event you send, in Korean:

```
[notify] 알림 <n>건: <labels with counts, e.g. CI 실패 1, 증분 리뷰 요청 1, 확인 필요 2>
[<route>] <label>: <one-line gist> <url>
[<route>] <label>: <one-line gist> <url>
```

`<route>` is the event's `route` field verbatim (`cbrd-28634`); the orchestrator routes on it. The gist names the
author and what is asked or reported in at most one sentence of your own; quote the key words of the comment
when the request is in them. Nothing to send after judging → `$C commit --sent 0`, stop.

## 4. Commit

After the SendMessage call returns without error, run `$C commit --sent <n>`. When the send failed (no orchestrator
file, no session of its name, a delivery error), stop without committing: the next tick diffs from the same state and
sends these events again.
