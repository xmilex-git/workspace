# PR #9543 추가 리뷰 3차 (Request changes 뒤 변경)

**HEAD SHA:** `aa37e2ca73` (앞 리뷰 `98d3ca5607`) / TC PR CUBRID/cubrid-testcases#5455 `3b7520f180`
**리뷰 결정:** 엔진 PR Approve, TC PR Approve

> **TL;DR** (Non-blocking): 앞 리뷰에서 막은 `ORDER BY` 대입이 고쳐졌습니다. 검사가 `WHERE`, `GROUP BY`, `HAVING` 도 보면서 develop 에서 틀리던 질의도 맞게 나옵니다. `ON` 절의 대입만 develop 처럼 틀린 채 남습니다.

## Findings

### Non-blocking (should consider)
1. `src/parser/semantic_check.c`, `pt_semantic_check_local ()`: 검사하는 절 목록에 조인의 `ON` 조건이 없습니다. `left outer join ... on v = t_loose.a and (@x := @x + 1 + 0 * t_loose.a) > 1500` 은 힌트가 있으면 `2 NULL`, 없으면 `2 20` 입니다. develop 도 같습니다.

## develop 대비 달라지는 것

| 형태 | develop | 98d3ca5607 | head | 문제 해결에 필요한가 |
|---|---|---|---|---|
| 대입이 `ORDER BY` 의 집계에만, 끝난 뒤 `@x` | 2002 | 2 | 2002 | 예 |
| 대입이 `WHERE` 에만 (`> 1000`) | 0행 | 0행 | 4행, 힌트 없을 때와 같음 | 예 |
| 대입이 `HAVING` 에만 (`> 500`) | 0행 | 0행 | 2행, 힌트 없을 때와 같음 | 예 |
| 대입이 `GROUP BY` 에만, 묶음 수 | 5 | 5 | 5002, 힌트 없을 때와 같음 | 예 |
| `WHERE` 의 상수 대입 `(@x := 5) = 5`, 상관 없는 부질의 속 대입 | 맞음, 루스 | 맞음, 루스 | 맞음, 루스 아님 | 아니오. 힌트와 대입이 함께 있어야 하는 드문 꼴이라 적지 않음 |
| 대입이 없는 질의 (`MIN (1)`, `MAX (1)`, `DISTINCT` 등 9건) | 루스 | 루스 | 루스 | 달라지지 않음 |

## TC PRs

- Case 9: `98d3ca5607` debug 에서 힌트 쪽 네 질의가 모두 답안과 다르고, head 에서 통과합니다.
- `_05_groupby_expression.answer`: 바뀐 20행이 힌트를 뺀 질의의 결과와 같습니다(head release, develop release). 플랜은 루스 인덱스 스캔에서 `sscan` 으로 바뀝니다.
- 판정: 통과.

## TLA+ Verification

해당 없음. 바뀐 곳은 클라이언트의 파스 트리 검사뿐이고, 스레드나 트랜잭션이 함께 쓰는 상태가 없습니다.

## Runtime Verification

- 빌드(모두 CI): develop `418ad73eb6` release, `ebc5e047c2`(98d3ca5607 병합, run 52210429882) release 와 debug, `07f73174a9`(head 병합, run 52222402763) release 와 debug.
- 단독 모드 csql, 883쌍 중 힌트 유무가 다른 쌍: develop 383, 98d3ca5607 0, head 0(release, debug). 힌트 없는 결과는 모든 빌드가 develop 과 같습니다. 3쌍은 양쪽이 오류라 뜻이 없습니다. 883쌍의 루스 플랜 수는 98d3ca5607 과 head 가 같습니다(216).
- `post2.sql`: head 는 1 과 2000, develop 과 같습니다. `o.sql` 18건: head 는 힌트 유무가 모두 같습니다.
- `w.sql` 16건 중 head 에서 다른 것은 셋입니다. 11, 12번은 `ON` 절입니다. 5번은 루스가 아니며, 힌트가 없으면 `b is not null` 조건이 더 붙어 `@x` 가 2000 과 2002 로 다르고 행은 같습니다.
- CTP(컨테이너, 서버 방식, 9건: `cbrd_29405` 와 `issue_9024_loose_index_scan`): head release 9/9, head debug 9/9, 98d3ca5607 debug 7/9, develop release 7/9. 실패는 `cbrd_29405` 와 `_05_groupby_expression` 입니다. 코어 없음.
- 이 PR 의 CI run 52222402763 은 리뷰할 때 돌고 있었습니다. 판정의 근거로 쓰지 않았습니다.
