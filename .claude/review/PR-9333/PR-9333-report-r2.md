# PR #9333 코드 리뷰 보고서 (2차, 증분)

**PR:** [CUBRID/cubrid#9333](https://github.com/CUBRID/cubrid/pull/9333)
**제목:** [CBRD-29150] Leave NULL elements out of the common type of an IN list
**작성자:** soheejung-cs
**HEAD SHA:** `557e26c03b` (1차와 같음, develop merge-base `b474721aa0`)
**JIRA:** CBRD-29150 (Correct Error, Confirmed, 담당 soheejung) / 연관: 없음
**TC PR:** CUBRID/cubrid-testcases#5200 (`tc/pr-9333` `8cbb5a4a5`) / CUBRID/cubrid-testcases-private-ex#5945 (`6fe560cc7`, 변경 없음)
**리뷰 일시:** 2026-12-22
**리뷰 결정:** 엔진 PR Approve / TC PR 5200 Approve(제목·스쿼시 본문 제안 1건) / TC PR 5945 변경 없음, 리뷰 없음

> **TL;DR** (Non-blocking): 1차에서 요청한 세 가지(TC, `cbrd_28283` 답안, PR 본문)가 모두 들어왔습니다. 새 TC 는 merge-base 에서 대조용 Case 11 을 뺀 14 케이스가 실패하고 head 에서 모두 통과합니다. 남은 것은 TC PR 의 제목과 스쿼시 본문뿐입니다.

## Summary

- **변경 요약**: 엔진 diff 는 1차 뒤로 바뀌지 않음. TC 15 케이스 추가, `cbrd_28283` 답안 2줄 갱신, PR 본문 정정
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)
- TC PR 5200 제목·본문 — 스쿼시 커밋 본문을 정하는 `<!-- squash-message -->` 구간이 없어, 봇이 커밋 메시지를 이어 붙임. 그러면 `The answer file is a placeholder until the CI run ...` 이 develop 이력에 남음(다음 커밋에서 이미 해소된 내용). 제목도 룰북(`sql/AGENTS.md` The PR)의 `Add and revise testcases for ...` 꼴이 아님. 이력을 고치지 않고 PR 편집만으로 끝남.

## 문제 판정

**실제 문제.** 1차 판정 그대로. 이번에도 merge-base `b474721aa0` CI optdebug 에서 `btree.c:6091` assert, release 에서 Query execution failure 를 다시 봄.

## JIRA -> Engine PR

기준: Expected Result 가 재현 조건에서 성립하고, design.md 변경과 미정 항목이 처리되어야 한다(JIRA 첨부 없음).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Acceptance: 재현이 assert 없이 리터럴 판과 같은 행 | TC Case 1, head optdebug 통과. release 는 CI `sql_by_cci`(release 빌드) 통과 | 충족 |
| JIRA 댓글 4781844(2026-12-21) 표 7행 | 7행 모두 TC Case 12~15 에 있고 head 에서 기대값. ENUM 2행은 72393bfb9 에서 틀리고 557e26c03 에서 맞음 | 충족 |
| DoD: TC 등록 | TC PR 5200, 엔진 PR 머지 때 봇이 머지 | 충족 |

1차 요청의 반영:

| 요청 | 반영 |
|---|---|
| `cbrd_28283` 답안 607·609행 | 두 줄 갱신, head 에서 OK |
| 본문에 `i IN (e, ?)` 3.4, `c0 IN (e, ?)` `'abc'` 오류 문구, 플랜 출력 순서 | 세 가지 모두 본문에 있음 |
| `from_members` 를 `true` 로 넘기는 함수 이름 | 본문과 JIRA 댓글이 `pt_coerce_range_expr_arguments ()` 로 고쳐짐 |

## develop 대비 달라지는 것

엔진 head 가 같아 1차 보고서(`PR-9333-report.md`)의 표가 그대로 유효하다.

## TC PRs

기준: 시나리오는 PR 검증표 행과 JIRA 댓글 표. TC PR 본문이나 변경 파일에 나와야 통과.

| 시나리오 | 근거 | merge-base debug / release | 판정 |
|---|---|---|---|
| NUMERIC 다중 열 키 `IN (NULL, ?)`, 둘째 열, DESC, 부질의, 드라이버 바인드, `= ANY` | Case 1~6, 8~10 | assert / 오류 | 충족 |
| BIT(8) 키 | Case 7 | `object_primitive.c:13781` assert / 맞음 | 충족 |
| NULL·리터럴·호스트 변수 혼합(바뀌지 않는 꼴) | Case 11 | 맞음 / 맞음 (대조용) | 충족 |
| `IN (NULL, 1, ?)`, `(NULL, 1, c0 + ?)`, `i IN (NULL, i + ?)`, `= ANY {NULL, i + ?}` | Case 12~13 | 틀린 행 / 틀린 행 | 충족 |
| ENUM 원소, `i IN (e, ?)` 3.4 | Case 14 | 틀린 행 / 틀린 행 | 충족 |
| 분할 테이블 `IN (NULL, c0 + ?)` | Case 15 | `query_executor.c:17824` assert / 맞음 | 충족 |

파일 검토: 답안이 케이스마다 있고, 준비문 결과가 바로 뒤 리터럴 짝과 모두 같다. 헤더 블록에 `;`, `'`, `?` 가 없고, 정리(`deallocate`, `drop variable`, `drop table`)가 빠짐없다. 본문의 "develop 은 Case 1 에서 assert" 는 실행과 맞다. 판정: 충족.

## TLA+ Verification

해당 없음: 엔진 diff 는 컴파일 시점의 형 결정(`type_checking.c`, `parser.h`)뿐이고 스레드·트랜잭션이 나누는 상태가 없다.

## Runtime Verification

새로 빌드하지 않고 gha-ci 빌드만 썼다(케이스별 결과 `evidence/r2-tc-cases.txt`).

- 빌드: base = develop `b474721aa0` optdebug (libcubridsa `778c2d4e`)·release (`851da6ff`). 첫 커밋 = 72393bfb9 + `b474721aa0` 머지 `ba4efc02b8` optdebug (`f92e1be8`). head = 557e26c03 + develop `78cfe38` 머지 `6cf19b798f` optdebug (`090e0552`).
- `just ctp sql`, `tc/pr-9333` `8cbb5a4a5` 의 두 파일만 담은 adhoc 트리: base release 2건 NOK, 첫 커밋은 `cbrd_29150` Case 14 만 NOK(3줄), head 2건 OK. Case 14 가 557e26c03 의 조건을 지킨다.
- SA csql 로 케이스마다 따로 실행(debug 는 Case 1 의 assert 가 뒤를 막으므로): base optdebug 는 Case 1~10, 15 assert, 12~14 틀린 행. Case 9 는 csql 에 드라이버 바인드가 없어 PREPARE 로 바꿔 돌림(드라이버 바인드는 CTP 실행이 확인).
- CI 런 51011903562(`tc/pr-9333` `8cbb5a4a5` 포함): sql, sql_by_cci, medium 통과. shell 실패 2건(`cbrd_28270`, `cbrd_27594`)은 이 PR 의 판정 근거가 아님. 두 케이스 모두 다른 PR 의 런에서도 실패함(예: 50946862833, 51017183862).

## Existing Comments

답이 없는 코멘트 없음. greptile 의 TC PR 코멘트 2건(`order by 1`, 커밋 분리)은 작성자가 답했고, 앞의 것은 greptile 이 철회했다. 커밋 분리는 되풀이하지 않는다.
