# PR #6037 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid-testcases-private-ex#6037](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/6037)
**제목:** [CUBRIDQA-1806] Follow the bot's TC PR flow and complete the commit words in the shell rulebook
**작성자:** tw-kang
**HEAD SHA:** `ed4d6fc6ce` (1차 리뷰 head `2618713e71`, 추가 커밋 `c7aefa721`, `ed4d6fc6c`)
**JIRA:** CUBRIDQA-1806
**TC PR:** 이 PR 자체가 TC repo 문서 PR. 엔진 PR 없음
**리뷰 일시:** 2026-12-22
**리뷰 결정:** Approve (review 6453395945)

> **TL;DR** (Non-blocking): 1차 리뷰의 두 코멘트가 :46에 반영됐고, 바뀐 문장이 모두 엔진 워크플로와 맞는다. 남은 지적은 없다.

## Summary

- **변경 요약**: `shell/AGENTS.md`의 :40, :46 두 문단만 바뀜 (나머지 줄은 1차 때와 같음)
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

바뀐 문장과 엔진 repo develop `b702ce4075`의 코드 대조.

| 룰북 문장 | 실제 | 판정 |
|---|---|---|
| :40 revert PR의 TC PR에는 양식이 없음 | `tc-branch-sync.yml`의 "Create open PR for revert"가 만드는 `PR_BODY`에 표시가 없음 | 맞음 |
| :40 두 줄을 직접, 각각 한 줄에 따로 넣음 | `tc-pin.yml` squash body의 정규식이 줄을 혼자 차지한 표시만 받음 (앞뒤 공백은 허용) | 맞음 |
| :46 충돌이거나, 브랜치를 만든 뒤 base에 추가된 TC를 고칠 때 merge | 뒤의 경우 CI는 충돌이 아니라 NOK를 냄 (1차 Finding 2, `tc/pr-8782`) | 맞음 |
| :46 push 뒤 `/run <suite>`, push 전 CI 결과가 엔진 PR에 남음 | gha-ci는 엔진 head sha에 status를 달고, `tc/pr-<N>` push로는 돌지 않음 | 맞음 |
| :46 "When the engine PR is still open" | `docs/pull-requests.md` "`/run` needs an open PR". 머지 뒤에는 `tc-pin.yml` `stopped()` 코멘트대로 push하면 봇이 5분마다 다시 머지함. `gha-ci.yml`에는 PR 상태를 보는 코드가 없어 문서가 정한 제한임 | 맞음 |
| :46 `Check TC PRs`가 충돌을 알렸으면 `/run` 뒤에 다시 돌림. TC를 돌리지 않고 `/run`만으로는 막힘이 안 풀림 | `tc-merge-gate.yml` `Merge Blocked` 코멘트 2, 3단계, `docs/pull-requests.md` "`/run` alone does not lift it" | 맞음 |

작성자가 유지한 :20과 CUBRID/cubrid#9399(head `1b81e3eb55`, 열림)는 사실만 확인했다. `tc-branch-sync.yml` reopened 분기가 브랜치를 되살리고 TC PR을 다시 연다. #9399의 diff는 "the changes on it are lost"를 빼고 같은 동작을 적는다. revert PR을 reopen하면 되살리는 대신 다시 revert한다는 예외는 #9399에만 있다. #9399는 리뷰하지 않았다.

## TC PRs

옮기거나 고친 TC 없음.

## TLA+ Verification

해당 없음: diff는 `shell/AGENTS.md` markdown 한 파일이고 엔진 코드가 없다.

## Runtime Verification

문서 PR이라 엔진 빌드와 CTP는 돌리지 않았다. 워크플로 코드와 문서를 읽어 확인했다.

## 우리 스킬과 다른 곳 (확정 문장 기준, 로컬 기록)

| 스킬 | 우리 규칙 | 룰북 |
|---|---|---|
| `cubrid-pr-sync` P10 | `/run all`마다, 실패한 run 뒤의 push마다 세 repo sync | base merge는 충돌이거나 나중에 추가된 TC를 고칠 때만 (:46) |
| `ci-test-result-handle` P19 | P10과 같음. TC만 고쳤으면 `/run rerun <run id>` | 위와 같음. TC를 고친 뒤 `/run <suite>` (이 문장은 base merge를 한 경우에 대한 것) |
| `cubrid-pr-sync` P11 | TC 충돌은 세 repo sync와 `/run all` | `tc/pr-<N>`에만 merge하고 `/run <suite>`, 그다음 `Check TC PRs` 재실행. P11에는 재실행 단계가 없음 (엔진 head가 안 움직이면 필요) |
| `cubrid-pr-merge` P20 | P11과 같음 | P11과 같음 |
