# PR #8478 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8478](https://github.com/CUBRID/cubrid/pull/8478)
**제목:** [CBRD-28024] Bucket a NUMERIC operand of WIDTH_BUCKET by its fraction of the range, and give count + 1 below a descending range
**작성자:** soheejung-cs
**HEAD SHA:** `47cf0d54b` (develop merge-base `6a54287e7`)
**JIRA:** CBRD-28024 (Correct Error, Confirmed) / 연관: 없음 (CBRD-28020 은 다른 함수의 0 나누기로 중복 아님)
**TC PR:** CUBRID/cubrid-testcases#4127 (`tc/pr-8478` `c4a817c06`) / cubrid-testcases-private-ex#4828 (빈 draft, 변경 없음)
**리뷰 일시:** 2026-11-17
**리뷰 결정:** 엔진 PR #8478 Approve (JIRA 본문 갱신 요청 포함) / TC PR #4127 Approve + 제안 1건 / #4828 리뷰 없음 — 게시 2026-11-17

> **TL;DR** (Non-blocking): 엔진 코드에서 결함을 찾지 못했다. merge-base 는 JIRA 재현 질의에서 `cub_server` 가 SIGFPE 로 죽고(core 1개), head 는 3 을 돌려준다. 정확한 정수 계산과 대조한 203,850 호출에서 head 의 불일치는 merge-base 보다 늘지 않았다. PR 본문이 TC 에 더했다고 적은 경계값 변화가 TC 에 없고, JIRA 본문이 스펙 변화를 None 으로 두고 있다.

## Summary

- **변경 요약**: `db_width_bucket_calculate_numeric ()` 가 버킷 너비로 나누는 대신 범위 안 비율에 버킷 수를 곱하고, 내림차순 갈래의 범위 끝 판정을 `value1` 대 `value3` 비교로 고친다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 경계값 변화(1000 -> 1001)의 TC 추가, JIRA 본문의 Specification Changes 갱신

---

## Findings

### Non-blocking (should consider)
1. `sql/_13_issues/_26_2h/cases/cbrd_28024.sql` (TC PR #4127) — PR 본문은 경계값 부수 변화를 "TC·단위 테스트에도 더했습니다" 라고 적었지만 TC 에 그 질의가 없다. `WIDTH_BUCKET (CAST (1 AS BIGINT), 0, 3, 3000)` 은 merge-base optdebug 에서 1000, head optdebug 에서 1001 이다. Case 3 에 이 질의를 더하면 이 변화가 답지에 남는다.

### Questions for the author
2. JIRA CBRD-28024 본문은 `Specification Changes: None`, `Implementation: TBD` 다. PR 은 결과가 바뀌는 입력 네 줄(내림차순 범위 아래 14 -> 10, 아주 먼 값의 오류 -> 11 포함)과 경계값 변화를 스펙 변화로 적었고, 내림차순 판정 수정(커밋 2)은 JIRA 에 없다. JIRA 본문을 PR 과 맞출지 확인이 필요하다.

## JIRA -> Engine PR

기준: Acceptance Criteria 가 재현 조건에서 성립하고, JIRA 가 적은 수정 방향을 구현했거나 벗어난 이유를 적었는가. JIRA 에 `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: 재현 질의에서 서버·SA 가 죽거나 멈추지 않음 | merge-base: `cbrd_28024` NOK + `core.transaction` 1개. head: CI sql OK, SA 5개 질의 정상 | 충족 |
| AC2: 수학적인 버킷 번호, 범위가 0 이 아니면 오류 없음 | TC Case 1-2 (3, 3·3, 1073741824, 3, 4, 334). 스윕: 버킷 수 1000 이하 불일치 0 | 충족 |
| AC3: release·debug, SA·CS 같은 결과 | CS optdebug (CI sql), CS release (CI sql_by_cci), SA optdebug (리뷰 실행) | 충족 |
| 수정 방향 (1) 곱을 먼저 | 비율을 먼저 구하는 순서로 바꿈. 곱 먼저는 NUMERIC 최댓값 근처에서 넘친다고 본문에 적음 | 충족 (사유 기재) |
| 수정 방향 (2) `float_numeric_db_value_div ()` 의 0 검사 | 하지 않음. 본문 "바꾸지 않는 것" 에 적음 | 충족 (사유 기재) |
| Specification Changes: None | PR 은 네 줄 + 경계값 변화를 스펙 변화로 적음 | 부분 (Question 2) |

판정: 충족. JIRA 본문 갱신만 남는다.

## TC PRs

기준: PR 본문의 검증 항목과 JIRA 재현이 TC 에 있고, 바뀐 케이스마다 답지가 맞는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| JIRA 재현 6개 질의 (너비가 0 으로 반올림) | #4127 Case 1 | 통과 |
| 너비가 최소 자리 근처 (4, 334) | #4127 Case 2 | 통과 |
| 오름차순·NUMERIC 최댓값 근처 (그대로) | #4127 Case 3 | 통과 |
| 내림차순 범위 아래 = 개수 + 1 | #4127 Case 4 | 통과 |
| 범위 아래 아주 먼 값 (오류 -> 11) | #4127 Case 4 | 통과 |
| 경계값 변화 (1000 -> 1001) | TC 에 없음 | 미포함 (Finding 1) |

`cbrd_28024.sql` 의 헤더 주석은 `/** */` 블록 안에 `;` 가 있지만 답지 첫 결과가 `drop table` 의 0 이라 문장이 잘리지 않았다. 답지는 head 에서 일치하고 merge-base 에서는 Case 1 첫 질의부터 -677 이다. #4828 은 변경이 없다.
판정: 승인 가능. Finding 1 은 추가 제안.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8478/tla/width-bucket-numeric/`
- 속성: C1 safety(0 나누기 없음, JIRA AC1) TLC 통과 / C2 equivalence(정의된 버킷과 같음, JIRA AC2; NUMERIC -> DOUBLE 변환이 가장 가까운 값으로 반올림한다는 가정 A1 아래) TLC 통과 / C3 safety(내림차순 범위 아래는 개수 + 1, PR 커밋 2) TLC 통과 / C4 safety(범위가 비지 않으면 오류 없음, JIRA AC2) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음
- mutant: 7개 모두 위반 검출(merge-base, 너비 공식의 crash, 너비 공식의 틀린 버킷, 내림차순 판정, 곱 먼저, 변환이 버림, 환경 A1). 살아남은 mutant 없음.
- 경계: 인자 -3..3 단위, 버킷 1..4, 비율 소수 4자리, 변환 2자리; scale 은 -4..4, 버킷 1..6. Apalache 는 본검사 상수에서(C2 가 정밀도에 묶인 명제라 정수 상수를 열지 않음).
- trace validation: 수용 2건(scale 250~252 의 5 호출, 정수 19 호출), 거부 2건. `47cf0d54b` + TLATRACE, optdebug, `csql -S`.
- 반례: 없음
- `RESULT: OK` (19 cfg, 2026-11-17)

## Runtime Verification

- CI (run 43164296257, head `47cf0d54b`, `tc/pr-8478` `c4a817c06`): build debug·release, sql, medium, shell 통과. sql_by_cci NOK 20건은 같은 날 #8414 실행에서도 떨어진 20건과 같고 `cbrd_28024` 는 없다.
- 로컬 `just ctp sql _13_issues/_26_2h`, `PR=8478`, merge-base optdebug CI 타볼(`libcubrid.so` `05b05b35`): 110 OK / NOK `cbrd_28024`, core 1개 (fail-before).
- 리뷰용 스윕(CS 모드 optdebug, 값 0..149, 범위 1..150, 버킷 수 18종 2~2147483646, BIGINT·NUMERIC(12,2) 오름·내림, 정수 계산 `(v*k) div n + 1` 과 대조, 갈래당 203,850 호출): merge-base(`05b05b35`) 불일치 560, head(`01c4c0be`) 510. 모두 한 칸 낮은 값이고 버킷 수 2000 이상에서만 난다(2000: 157 -> 157, 3000: 245 -> 195, 65536: 4 -> 4, 1000000: 1 -> 1, 2147483646: 153 -> 153). PR 본문 "남은 것" 과 같은 부류다.
- SA optdebug(head + TLATRACE, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`): 비율이 0 으로 내려가는 `(1e-252, 0, 1e250, 5)` = 1, `(0, -1e-244, 1e-244, 2147483646)` = 1073741824, 범위가 빈 `(5, 5, 5, 3)` = 4. 오류·core 없음.

## Existing Comments

사람이 남긴 미답변 코멘트 없음. jongmin-won 이 2026-11-11 에 Approve 했다.
