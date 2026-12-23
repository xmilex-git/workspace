---
name: cubrid-orchestrate-notify
description: One notifier tick of cubrid-orchestrate — diff my CUBRID PRs, the PRs I review and my JIRA issues against the last tick, judge what needs attention, and send it to the orchestrator session. Typed by the tick terminal into the notifier session.
disable-model-invocation: true
---

# cubrid-orchestrate-notify: one notifier tick

You are the **notifier session**. Your context is cleared before each tick. Do the four steps below and nothing else: no work on PRs or issues, no other tools. `(P<n>)` points to the incident in `PITFALLS.md`.

C = `python3 .agents/skills/cubrid-orchestrate-notify/scripts/collect.py`

## 1. Collect

Run `$C diff` and read its JSON. Everything in it is new since the last tick.

| Output | Do |
|---|---|
| `{"error": ..., "repeat": false}` | send `[notify] 수집 실패: <error>`, stop, no commit |
| `"repeat": true` | stop, send nothing |
| `"baseline": true` | send `[notify] 감시 시작: 내 PR <mine>, 리뷰 중 <review>, 봇 TC PR <tc>, 내 JIRA <jira_assigned>`, then `$C commit --sent 1`, stop |
| `"events": []` | `$C commit --sent 0`, stop |

`collect.py` already filters these; look for none of them. The list is for the session that changes the script: pushes to a PR that I review (P7), issues that I filed for myself (P8), full fields only for a changed PR (P10), no JIRA read without credentials (P13), the author's answers to another reviewer (P14), and JIRA comments that mention only others (P16).

## 2. Judge each event

**Always send these:**

| Type | Meaning | Label |
|---|---|---|
| `ci_finished` | the CI ended on my engine PR | `CI 충돌` when `result` is `conflict` (quote `conflict`); else `CI 실패` (with `failed_checks`, run URL) or `CI green` |
| `tc_gate_blocked` | a TC PR of my engine PR conflicts with TC develop (P12) | `확인 필요` ("TC Merge Gate 막힘", gate run URL) |
| `tc_bot_merge_stopped` | the bot could not merge a TC PR after my engine PR merged (P12) | `확인 필요` ("봇 TC 머지 실패", the reason line of the comment) |
| `approval_wait` | my ready, green engine PR has no decision of a reviewer after two weekdays (P11) | `승인 대기` (with `weekdays`, `reviewers`) |
| `approved_changed` | the head of an engine PR moved after my approval (P15) | `승인 뒤 변경` (with `approved_commit`, `head`) |
| `review_request` | I was asked to review | `증분 리뷰 요청` when `incremental`, else `첫 리뷰 요청` |
| `jira_assigned` | an issue of mine is `Confirmed` (P5) | `새 배정` (with `status`) |
| `jira_assigned_unconfirmed` | an issue is newly mine in another status (P5) | `미확정 배정` (with `status`) |

**Judge `review`, `thread`, `comment` and `jira_comment`.** Give each exactly one label:

- **증분 리뷰 요청**: on a PR that I review (`kind: review`), the **author** says that the findings are addressed, or asks me to look again, in any words.
- **리뷰**: on my PR (`kind: mine` or `tc`), a review with state `CHANGES_REQUESTED` or `APPROVED`, or a body with findings. Always send it, with the state.
- **확인 필요**: it asks me something or asks me to do something. It names me (`[~<me.jira>]`, `@<me.github>` from `me` in the JSON) or questions the assignee. Also: it reports a failed or doubtful review or CI result on **my own** PR or issue.
- **skip**: a success report, a share that asks nothing of me, a comment to another person, thanks.

If you are not sure between 확인 필요 and skip, send it.

**On each PR**

- Skip a comment that is only a CI command (`/run all`, `/run rerun <id>`, `/run <suite>`). (P2)
- The bot TC PR of my engine PR has `kind: tc`: judge it as my own PR, also when I left a review on it. (P1)

**On a PR that I review (`kind: review`)**

- **Another reviewer** (`by_pr_author` is false): never 증분 리뷰 요청. Skip agreement with me, their own findings, their approval, their 재요청, and "남긴 의견을 확인 부탁드립니다", also with an `@`-mention of me. The request in them is to the author. Send 확인 필요 only when they disagree with me or ask me a question. (P3)
- **The CI of the PR or a request to merge it**: skip, also when it reports failures. Send 확인 필요 only when it `@`-mentions me **and** asks me something. (P6)
- **I approved the current head** (`approved_at_head: true`): skip a report of work outside the code (JIRA body, PR body, a split issue). A question to me is 확인 필요. (P9)
- **I approved the PR**: only a re-request or my name is 증분 리뷰 요청. (P15)

**On a JIRA issue**

- Skip the review result of a QA reviewer ('추가 확인 필요' with findings), also on my issues. It is for the QA assignee. (P4)
- Send 확인 필요 for a comment that names me (`[~<me.jira>]`). On my issue, also send a QA benchmark report (`JOB 결과입니다`) that names a slowdown of my change past the noise gate and asks for a check. (P4)

## 3. Send

Send one SendMessage with every event, in ASD-STE100 English (the labels and quotes stay Korean), to the session that `session=` names in `.git_ignored_dir/scratch/orchestrate/orchestrator`. Load the tool with ToolSearch `select:SendMessage`.

```
[notify] 알림 <n>건: <labels with counts, e.g. CI 실패 1, 증분 리뷰 요청 1, 확인 필요 2>
[<route>] <label>: <one-line gist> <url>
[<route>] <label>: <one-line gist> <url>
```

- `<route>` is the `route` field of the event, word for word.
- The gist is one sentence: the author, and what they ask or report. Quote the key words of a request.
- If nothing is left to send, run `$C commit --sent 0` and stop.

## 4. Commit

After SendMessage returned without an error, run `$C commit --sent <n>`. If the send failed, stop without a commit: the next tick sends the events again.
