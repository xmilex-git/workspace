# PR #9408 코드 리뷰 보고서 (2차, 증분)

**PR:** [CUBRID/cubrid#9408](https://github.com/CUBRID/cubrid/pull/9408) / **작성자:** soheejung-cs
**HEAD SHA:** `7c52e27d09` (1차 `b959a7bb90`, 범위는 그 사이 커밋 하나)
**JIRA:** CBRD-29195 / **TC PR:** CUBRID/cubrid-testcases#5293 `39da463e22`, private-ex#6055 `59fcea1d5e`(1차와 같음)
**리뷰 일시:** 2026-12-23
**리뷰 결정:** 엔진 PR Approve / TC PR #5293 Approve / private-ex#6055 게시 없음

> **TL;DR** (Non-blocking): 1차의 세 지적이 모두 고쳐졌고 새 문제는 없다. 어떤 자릿수의 NUMERIC 상수도 배치가 받아 행 경로로 넘어가지 않는다.

## Summary

- **변경 요약**: `eb_num_leaf_constant ()` 가 열의 scale 아래 자리를 버리고 나머지가 있었는지만 기억한다. `INDEX_CARDINALITY` 가 든 식은 상수에서 뺀다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

## Findings

없음

## 문제 판정

1차와 같다(실제 문제).

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| NUMERIC 상수를 배치가 싣는다 (1차 Blocking 1) | 모든 자릿수를 받음, 재현 SQL 의 행 경로 0 | 충족 |
| `? / 3.0` 설명과 측정 (1차 2) | 예외 삭제, 본문 고침, 1370 -> 275 명령/행 | 충족 |
| `INDEX_CARDINALITY` lock (1차 3) | `expr_regu_runs ()` 로 제외, 대기 없음 | 충족 |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 39~40자리, scale 이 먼 상수 | 살아남은 행이 있는 페이지는 행 경로 | 배치 | 예 |
| 상수 계산이 실패하고 필요한 행이 없음(`1.0 / 0`) | 배치 | 행 경로 | 예 (1차에서 받아들임) |
| 출력 목록이 40자리 식을 나눠 씀 | `shared NUMERIC too wide`, 0..10쪽 | `scalar NUMERIC too wide`, 0..10쪽 | 같은 수준 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 39~40자리 양수·음수, 38자리를 넘는 값, 앞 조건과 함께 | #5293 Case 14 | 통과 |

- 답안 117블록을 head debug 의 csql 출력과 값으로 비교: Case 14 의 22블록 차이 0. 전체에서는 날짜 표기(JDBC / csql)가 다른 2블록뿐이다.

## TLA+ Verification

**해당 없음.** 이 커밋은 상수를 싣는 함수와 leaf 판정만 바꾼다. 둘 다 스레드 하나의 배치 계획 안에서 끝난다.

## Runtime Verification

- 빌드: gha-ci run 51283990242 의 `284cb2ed62`(head + develop `637375a93c`), 비교는 develop `637375a93c`. `libcubrid.so.11.5` sha256: head debug `df02776507`, release `db8d299fce` / develop debug `e09cf48dd7`, release `d2d2ac2396`.
- 함수 단위: 상수 400,000개, 비교 2,515,192건을 파이썬 분수 계산과 대조, 차이 0(UBSan trap).
- 결과 대조(CS, debug 와 release): 경계 값 720회, 값·타입·NULL·overflow 를 바꾼 397회, 병렬 5회. 차이 0줄. trace 로 720회 모두 배치(develop 은 338회)를 확인. 397회 중 44회는 두 빌드 다 `interpreted data filter` 라 배치를 지나지 않는다.
- `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 head debug 재실행: 차이 0, core 없음.
- 재현 SQL(release, CS): develop `139..192 (row path 0..7)`, head `139..192 (row path 0..0)`, 둘 다 599.
- 병렬 워커 4개: head `574..576 (row path 0..0)`, 결과 같음.
- lock: 상대 세션이 `ALTER TABLE u` 를 9초 쥔 동안 develop 0.04초, head 0.08초에 끝남.
- 행당 `instructions:u` (release, SA 직렬, 40만 행, 1회):

| 조건 | develop | head |
|---|---|---|
| `id > 380000 AND n > ? * (10.0 / 110)` | 459 | 204 |
| `k < 9 AND n > ? * (1.0 / 3)` | 1357 | 260 |
| `k < 9 AND n > ? - 1.0 / 3` | 1369 | 252 |
| `k < 9 AND n > ? / 3.0` | 1370 | 275 |
| `k < 9 AND n > ? * 10`, 38자리 값 | 432 | 263 |
| `k < 9 AND n > ? * 1.5` (대조) | 383 | 243 |

- 표가 1차(160만 행)와 달라 1차 값과 바로 비교하지 않는다.
- #5293 의 컨테이너 CTP 는 이 호스트에서 돌리지 않았다. 같은 빌드와 TC 를 CI run 51283990242 가 돌린다(리뷰 시점에 sql 샤드는 시작 전).
