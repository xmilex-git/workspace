# PR #4979 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#4979](https://github.com/CUBRID/cubrid-testcases/pull/4979)
**제목:** [CUBRIDQA-1704] Update three medium answers to the NUMERIC and FLOAT text the consolidated CTP prints
**작성자:** soheejung-cs
**HEAD SHA:** `accb6ce65d1f09f513132179a8e0e0aaffdc188e` (develop merge-base `d4ba9523ee`, 리뷰 시점 develop tip 과 같음)
**JIRA:** CUBRIDQA-1704 (assignee hikwon, Open) / 연관: cubrid-testtools#820 (`2617cc4`), cubrid-testcases#4938 (`bfe6a0dcd9`)
**TC PR:** 이 PR 자체가 TC-only PR (엔진 PR 없음)
**리뷰 일시:** 2026-12-11
**리뷰 결정:** CUBRID/cubrid-testcases#4979 Approve (지적 없음, 리뷰 세션 판단)

> **TL;DR** (Non-blocking): 지적 없음. 새 CTP 가 develop 엔진에서 찍는 글자와 세 답안이 같고, medium 975건이 모두 통과한다.

## Summary

- **변경 요약**: cubrid-testtools#820 이 NUMERIC 을 지수 없이, FLOAT 를 JDK 19 규칙으로 찍게 된 뒤 실패하던 medium 답안 3개(19줄)를 새 글자로 바꾼다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## TC PRs

엔진 PR 과 `test.md` 가 없어 시나리오는 PR 본문의 주장으로 잡았다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 새 CTP 에서 세 케이스가 새 답안으로 통과 | 로컬 `just ctp medium`: develop `e091df158e` optdebug, CTP `2306858dd4`, TC `accb6ce65d` -> 975/975 OK, core 0. `6670`, `num_minmax`, `test_to_number_QA` 줄이 `[OK]` | 충족 |
| develop 답안으로는 같은 세 케이스만 실패 | gha-ci 48580278146 (develop `33b619a06`, TC develop `3982efe208`) 와 48701082935 (`17c7097b1`, `tc/pr-9093`) 의 `medium/collect/failed.list` 가 둘 다 이 세 줄 | 충족 |
| 값은 같고 글자만 다름 | diff 19줄 모두 `0E-10` -> `0.0000000000`, `0E-15` -> `0.000000000000000`, `1.23E-13` -> `0.000000000000123`, `1.2E-14` -> `0.000000000000012`, `1E-15` -> `0.000000000000001`, `1.11111111E12` -> `1.1111111E12` (같은 FLOAT 의 가장 짧은 표기) | 충족 |
| #4938 은 medium 답안을 안 바꿈 | `git show --name-only bfe6a0dcd9 -- medium` 0줄 (2341 파일 중) | 충족 |

- 바뀐 것은 `.answer` 3개뿐이고 case 파일은 그대로다. medium 은 `sql_by_cci` 로 돌지 않아 `.answer_cci` 는 해당 없다.
- 판정: 통과.

## TLA+ Verification

해당 없음. diff 는 `medium/_02_xtests/answers/` 의 답안 3개이고 엔진 코드가 없다.

## Runtime Verification

- 재사용: gha-ci 48580278146, 48701082935 의 `medium/collect/failed.list` (각 3줄, 위 세 케이스).
- 새로 돌린 것: run `medium-20261211T033714Z-3813140`. 엔진은 CI 타르볼 develop `e091df158e` debug 슬롯(`build_mode=optdebug`, `libcubrid.so` sha256 `4faa07e9...8d185`), CTP 는 cubrid-testtools `origin/develop` `2306858dd4` 를 scratch 에 풀고 호스트 conf 차이를 얹은 사본, TC ref `accb6ce65d`. 결과 `RESULT: PASSED (fail=0, total=975)`, cores 0.
- 호스트의 기본 CTP worktree 는 `8af4f3b` (#820 이전, 14 커밋 뒤) 라서 쓰지 않았다.
- release 빌드는 돌리지 않았다. 답안 글자는 CTP 의 출력 형식이 정하고 엔진 빌드 종류와 무관하다.
