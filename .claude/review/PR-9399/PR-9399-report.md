# PR #9399 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9399](https://github.com/CUBRID/cubrid/pull/9399)
**제목:** [CUBRIDQA-1806] Match the TC PR title example and the reopen text to the TC rulebooks and the code
**작성자:** tw-kang
**HEAD SHA:** `1b81e3eb55` (develop merge-base `b702ce4075`)
**JIRA:** CUBRIDQA-1806 (In Progress, 담당 twkang) / 연관: CUBRID/cubrid-testcases#5279, CUBRID/cubrid-testcases-private-ex#6037 (룰북)
**TC PR:** CUBRID/cubrid-testcases#5282, CUBRID/cubrid-testcases-private-ex#6042 (둘 다 변경 파일 0)
**리뷰 일시:** 2026-12-22
**리뷰 결정:** 엔진 PR Approve (review 6453483923). TC PR은 변경이 없어 리뷰 없음

> **TL;DR** (Non-blocking): 봇이 하는 일은 그대로이고, 새 TC PR 본문의 제목 예 한 줄과 문서 두 곳의 문장만 바뀐다. 바뀐 문장은 워크플로 코드와 두 룰북에 맞는다.

## Summary

- **변경 요약**: 제목 예를 `Add testcase for ...`로 통일하고, 엔진 PR을 reopen하면 TC 변경이 되살아난다고 적음
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## 문제 판정

실제 문제. develop `b702ce4075`의 `docs/pull-requests.md`와 `tc-merge-gate.yml` 주석은 닫은 엔진 PR의 TC 변경을 잃는다고 적지만, 같은 커밋의 `tc-branch-sync.yml` reopened 분기는 닫힌 TC PR의 head sha로 `tc/pr-<N>`을 다시 만든다. 제목 예도 `Add sql testcase for`, `Add shell testcase for`로 나와 룰북과 다르다. 엔진 동작이 아니라 다른 DB와 비교할 것은 없다.

## JIRA -> Engine PR

이슈 본문의 할 일은 다른 PR의 몫이고, 이 PR의 범위는 2026-12-22 12:42 코멘트가 적는다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 봇이 적는 제목 예를 `Add testcase for ...` 꼴로 | `tc-branch-sync.yml` 제목 예 줄 | 충족 |
| `docs/pull-requests.md`에 reopen하면 되살아난다고 적음 | :38 | 충족 |
| `tc-merge-gate.yml` 주석에도 같은 내용 | :28-31 | 충족 |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 새 TC PR 본문의 제목 예 (sql repo) | `Add sql testcase for ...` | `Add testcase for ...` | 필요 |
| 새 TC PR 본문의 제목 예 (private-ex) | `Add shell testcase for ...` | `Add testcase for ...` | 필요 |

그 밖의 동작은 같다. `KIND`는 그 한 줄에서만 쓰였고, `tc-pin.yml`과 `tc-merge-gate.yml`은 제목 예 문구를 읽지 않는다. `tc-merge-gate.yml`은 `#` 주석 줄을 빼면 develop과 같다.

바뀐 문장과 코드 대조:

| 문장 | 실제 | 판정 |
|---|---|---|
| 머지 없이 닫으면 TC PR을 닫고 `tc/pr-<N>`을 지움 | `tc-branch-finalize.yml` "Close the TC PR and delete TC branch" | 맞음 |
| reopen하면 되살리고 TC PR을 다시 엶 | `tc-branch-sync.yml` reopened 분기. 2026-12-09 #8985, #9072의 TC PR 넷에 봇의 `head_ref_restored`, `reopened` 이벤트가 있음 | 맞음 |
| revert PR이면 되살리는 대신 머지된 TC PR을 다시 revert | `is_revert`면 `sync-tc-branch`를 건너뛰고 `revert-tc-branch`가 새로 revert해 force push | 맞음 |
| 새 엔진 PR은 TC 변경 없이 시작 | 새 번호의 브랜치를 TC base에서 만들고 빈 커밋만 넣음 | 맞음 |
| 룰북의 제목 꼴과 reopen 설명 | sql :7, :29 (`2280de8eb5`), shell :20, :36 (`ed4d6fc6ce`) | 맞음 |

## TC PRs

검증할 TC 시나리오가 없다. 봇이 연 TC PR 둘은 변경 파일이 0이다.

## TLA+ Verification

해당 없음: diff는 워크플로의 문구, 주석과 markdown이고 엔진 코드가 없다.

## Runtime Verification

- `create-tc-pr` step의 스크립트를 develop과 head에서 꺼내, `gh`만 인자를 찍는 가짜로 바꿔 돌렸다. TC repo 2개와 이슈 키 유무 2가지, 모두 4쌍에서 exit 0이고, 본문은 쌍마다 제목 예 한 줄만 달랐다.
- 실제 GitHub Actions에서는 돌리지 않았다. `pull_request_target`은 base 브랜치의 파일로 돌므로 새 제목 예는 머지 뒤에 여는 PR부터 나온다.
- 엔진 소스가 바뀌지 않아 빌드와 CTP는 없다.

## 우리 스킬과 다른 곳 (로컬 기록)

`cubrid-tc-author/references/pr-and-jira.md` :14, :21, :51은 `Add sql testcase for ...`, `Add shell testcase for ...`를 쓴다. 룰북과 이 PR은 `Add testcase for ...`이다. 고치지 않고 보고만 한다.
