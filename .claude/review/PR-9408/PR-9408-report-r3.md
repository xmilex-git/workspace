# PR #9408 코드 리뷰 보고서 (3차, 증분)

**PR:** [CUBRID/cubrid#9408](https://github.com/CUBRID/cubrid/pull/9408) / **작성자:** soheejung-cs
**HEAD SHA:** `67c0192c03` (2차 승인 `7c52e27d09`, 범위는 `cee3ac4bed` 와 develop 병합의 충돌 해결)
**JIRA:** CBRD-29195 / **TC PR:** CUBRID/cubrid-testcases#5293 `c8d9f38e24`, private-ex#6055 `59fcea1d5e`
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 승인 유지, 게시 없음

> **TL;DR** (Non-blocking): 상수 계산이 실패한 조건만 행마다 평가하고 나머지 조건은 배치에 남긴다. 결과와 오류가 develop 과 같고, 막을 문제는 없다.

## Summary

- **변경 요약**: 상수 계산이 실패하면 스캔 전체를 행 경로로 보내던 것을, 그 조건(OR 이면 OR 전체)만 배치 안에서 행마다 평가하게 바꿨다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

## Findings

없음

확인한 곳:
- `kid_leaf[]` 를 실행 중에 읽는 곳은 `eb_filter ()` 의 두 곳이고, 둘 다 `eb_kid_leaf ()` 를 거친다. runtime filter 코드(-2 이하)는 그대로 나온다. 조건 순서를 실행 중에 바꾸는 코드는 없다. trace 의 raw/row 수는 계획을 만들 때 정해진다.
- 상수를 나눠 쓰는 프로그램은 실패한 값을 읽지 않는다. 그 조건이 TRUE 인 행이 없어 `eb_run_chunk ()` 가 `eb_load_scalars ()` 전에 끝난다.
- `runs_per_row` 는 `eb_load_leaf_constants ()` 가 시작할 때마다 지운다. 스캔을 다시 열거나(`expr_batch_plan_reset_scan ()`) 되감으면(`expr_batch_plan_reset_consts ()`) 이 함수가 다시 돈다.
- 보관한 계획을 다시 쓸 때 `scan_batch_keep_matches ()` 가 `pred_attr_cache` 까지 비교하므로, 이제 늘 저장되는 포인터가 낡지 않는다. 속성 캐시가 없으면 전처럼 행 경로로 간다.
- 병렬 워커는 저마다 계획을 만들고, 계획을 나눠 쓰지 않는다.

## 문제 판정

1차와 같다(실제 문제).

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 결과와 오류가 develop 과 같다 | 직렬 3,822회 차이 0 | 충족 |
| 상수 계산이 실패해도 develop 보다 느리지 않다 | 아래 표 | 충족 |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 상수 계산이 실패하고 필요한 행이 없음 | 배치 | 배치 | 2차에서 받아들인 차이가 없어짐 |
| `k >= 0 OR i > 1000 / ?`, 값 0 | 1805..1824 명령/행 | 787..799 명령/행 | 예 |

## TC PRs

#5293 은 Case 15 가 늘었다. SQL 은 읽었고 답안은 이번에 돌려 대조하지 않았다. 범위가 엔진 커밋이라 TC 승인은 그대로 둔다.

## TLA+ Verification

**해당 없음.** 바뀐 상태(`lsrc[].runs_per_row`, `pred_attr_cache`)는 스레드 하나가 갖는 배치 계획 안에 있다.

## Runtime Verification

- 빌드: gha-ci run 51483345990 의 `99248bda47`(head + develop `531e34d0c7`)과 develop `531e34d0c7`. `libcubrid.so.11.5` sha256: head debug `7cf0db8ab8`, release `e12c44ef6a` / develop debug `abaf7d12eb`, release `b5886d0aa9`.
- 결과 대조(CS): 실패하는 값과 실패하지 않는 값을 번갈아 준 준비문 실행 3,822회. AND, OR, NOT, BETWEEN, IN, 두 조건이 함께 실패, 출력 목록·집계가 같은 식을 씀, GROUP BY, LIMIT, EXISTS, 상관 부질의, NL·해시 조인, 분할 표, UPDATE, DELETE, CTE 재귀, 빈 표, NULL 열.
  - 직렬(`parallelism=1`, `max_parallel_workers=1`): debug 와 release 모두 31,882줄 중 차이 0.
  - 기본 설정: debug 72줄, release 68줄이 다르다. 순서를 정하지 않은 LIMIT·ROWNUM 의 행이고, 직렬에서는 없어진다. develop 의 debug 와 release 사이에도 80줄이 다르다.
- 메모리: head debug 를 `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 직렬 재실행, 차이 0. 네 빌드 모두 assert·core 없음.
- 병렬 워커 4개(40만 행): 결과와 오류가 같다. `k = 5000 AND i > 1000 / ?`, 값 0 은 head 도 `batch pages: 574..576 (row path: 0..0)`.
- 행당 `instructions:u` (release, SA 직렬, 40만 행, 3회의 범위. 빈 세션을 뺀 값이라 25 안팎으로 흔들린다):

| 조건 | 값 | develop | head |
|---|---|---|---|
| `k = 5000 AND i > 1000 / ?` | 0 | 219..252 | 219..276 |
| `k = 5000 AND (n > 5 OR i > 1000 / ?)` | 0 | 212..250 | 249..271 |
| `k >= 0 OR i > 1000 / ?` | 0 | 1805..1824 | 787..799 |
| `k = 5000 AND i > 1000 / ?` | 20 | 222..254 | 229..259 |
| `k = 3 AND i > 1000 / ?` | 20 | 236..274 | 225..260 |

- 벽시계 시간은 재지 않았다.
