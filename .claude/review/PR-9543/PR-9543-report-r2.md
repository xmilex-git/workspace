# PR #9543 추가 리뷰 (승인 뒤 변경)

**HEAD SHA:** `98d3ca5607` (앞 승인 `9fb40ad10a`) / TC PR CUBRID/cubrid-testcases#5455 `6c3bdee959`
**리뷰 결정:** Request changes (review 6525366663, inline 5069865750). TC PR 은 승인 유지, 답글만.

> **TL;DR** (Blocking): 세션 변수 검사를 `pt_check_order_by ()` 앞으로 옮긴 뒤, `ORDER BY` 에만 있는 대입을 놓쳐 `INDEX_LS` 질의가 틀립니다. develop 은 맞습니다. 검사 이동은 우리가 앞 리뷰에서 제안했습니다.

## Findings

### Blocking (must fix)
1. `src/parser/semantic_check.c:13056`: `pt_check_order_by ()` 가 붙이는 숨은 열을 검사가 보지 못합니다. `order_by` 도 함께 찾으면 됩니다.

## Runtime Verification

빌드: develop `73d88e9c26` release, `b1008f7aa9`(9fb40ad10a 병합), `ebc5e047c2`(98d3ca5607 병합, run 52210429882), 뒤의 둘은 release 와 debug. 모두 `csql -S`.

| 확인 | develop | 9fb40ad10a | 98d3ca5607 | 수정 시험 |
|---|---|---|---|---|
| `t_loose`, 대입이 `ORDER BY` 에만, `limit 1` (힌트 없으면 1) | 1 | 1 | **2** | 1 |
| 같은 표, 끝난 뒤 `@y` (힌트 없으면 2000) | 2000 | 2000 | **2** | 2000 |
| `ORDER BY` 의 `max ()` 안 부질의 속 대입 (`o.sql` 13번) | 2002 | 2002 | **2** | 2002 |
| 상관 부질의가 선택 목록에 있음 (`o.sql` 10번) | 2 | 2002 | **2** | 2002 |
| 883쌍 중 다른 쌍 | 383 | (앞 리뷰 72) | 0 | 0 |

- 집계 밖의 대입(`order by @x := @x + 1`)은 묶음마다 한 번 계산되어 모든 빌드가 같습니다. `DISTINCT` 는 그런 `ORDER BY` 를 거절합니다.
- 상수 집계(`AVG`, `STDDEV`, `VAR_SAMP`, `GROUP_CONCAT`, `JSON_ARRAYAGG`, `BIT_*`, `MEDIAN`): head 는 힌트 유무가 같습니다. `MIN (1)`, `MAX (1)`, `COUNT (DISTINCT 1)` 은 루스 인덱스 스캔 유지.
- TC `cbrd_29405.sql`: head release 와 debug 의 Case 6~8 값이 답안과 같음(csql, CTP 아님).
- 수정 시험: `semantic_check.c` 한 파일을 release `cubridsa` 에 덧댐, 단독 모드. 대조군은 회귀가 그대로 남습니다.
- 서버-클라이언트 방식과 CTP 는 이번에 돌리지 않았습니다.
