# PR #9506 코드 리뷰 보고서 (2차, 증분)

**PR:** [CUBRID/cubrid#9506](https://github.com/CUBRID/cubrid/pull/9506)
**제목:** [CBRD-28710] Keep the order of an ordered inline view only for ROWNUM in the block that reads it
**작성자:** HyunukLee
**HEAD SHA:** `253b4d8e1d` (develop merge-base `531e34d0c7`), 증분 범위 `08d0c83733..253b4d8e1d` (3개 파일, +48)
**JIRA:** CBRD-28710 / 연관: CBRD-29244
**TC PR:** CUBRID/cubrid-testcases#5418 (`82ee95521`)
**리뷰 일시:** 2026-12-29
**리뷰 결정:** 엔진 PR Request changes (Finding 1, P29 기준), TC PR Approve

> **TL;DR** (Blocking): 최상위 SELECT 의 행 순서는 요청대로 지켜집니다. 그런데 순서가 없는 UNION ALL 을 읽는 SELECT 까지 직렬이 되어, develop 보다 2.9배 느린 질의가 생깁니다. UNION 의 ORDER BY 유무만 보면 이 손해가 없어집니다.

## Summary

- **변경 요약**: 정렬된 뷰 하나만 읽어 그대로 돌려주는 최상위 SELECT 가 그 list 를 직렬로 읽는다.
- **주요 이슈**: 정렬 없는 UNION ALL 도 직렬이 된다 (Finding 1)
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. `src/query/parallel/px_scan/px_scan_checker.cpp:1656`: 병렬로 남기는 조건이 테이블 하나를 순차로 읽는 블록뿐이라, ORDER BY 없는 UNION ALL 의 list 도 직렬로 읽는다.
   `if (is_plain_scan_block (src) && src->instnum_val == nullptr && src->spec_list->type == TARGET_CLASS ...)`
   -> develop 은 이 list 를 워커 4개로 읽는다. 지킬 순서가 없는데 행마다 식을 계산하는 질의가 느려진다.
   UNION 의 ORDER BY 는 `pt_to_union_proc ()` 가 `orderby_list` 에 그대로 남기므로 XASL 에서 가릴 수 있다. 가지까지 같은 조건으로 보는 함수로 바꾼 빌드의 결과:

   | 질의 (`vplain`: 정렬 없는 UNION ALL, 16만 행) | develop | head | 바꾼 빌드 |
   |---|---|---|---|
   | `select a, id, md5(md5(md5(b))) from vplain` | 122 | 357 | 128 |
   | `select a, id from vplain` | 46 | 88 | 51 |
   | `/*+ NO_PUSH_PRED */ ... where md5(md5(b)) like '%abcde%'` | 101 | 258 | 103 |

   release, 교대 9회의 중앙값(ms), load 88~95. 질의 시간은 trace 의 최상위 SELECT 시간이다.

   바꾼 빌드에서도 순서 질의 26개(가지에만 ORDER BY 가 있는 UNION ALL 포함)는 3회 모두 0곳이다.

## 문제 판정

**실제 문제.** 1차 보고서와 같다. 이번 증분은 shparkcubrid 의 요청(최상위 SELECT 의 순서)을 다룬다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 정렬된 뷰를 바로 읽는 블록의 ROWNUM, LIMIT | 4개 형태 모두 0곳 | 충족 |
| 행을 그대로 돌려주는 최상위 SELECT 의 순서 | 21개 형태 모두 0곳. 이 커밋이 없는 빌드는 13개가 2~7곳 | 충족 |
| 나머지는 병렬로 되돌림 | `INSERT ... SELECT`, COUNT/SUM, `GROUP_CONCAT`, `row_number() over ()` 의 temp scan 이 워커 4개. 정렬 없는 UNION ALL 은 직렬 | 부분 (Finding 1) |
| 보장하지 않는 형태를 안내 | Remarks 에 1차 리뷰의 두 형태와 조인, IN, `NO_MERGE`, UNION ALL 가지를 적음 | 충족 |

## develop 대비 달라지는 것

16만 행, 병렬도 8. 숫자는 뒤바뀐 인접 행의 수.

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 조인, IN 부질의가 있는 최상위 SELECT, `NO_MERGE` 통과 뷰 | 0곳 | 3곳 | 예 (정한 범위, Remarks 에 있음) |
| 정렬 없는 UNION ALL 을 읽는 최상위 SELECT | 워커 4개 | 직렬 | 아니오 (Finding 1) |
| ORDER BY 없는 GROUP BY 뷰를 읽는 최상위 SELECT | 병렬, 158 ms | 직렬, 206 ms | 아니오. ORDER BY 를 GROUP BY 가 덮은 경우와 XASL 에서 구분되지 않아 요청하지 않음 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 최상위 SELECT 가 UNION ALL 뷰, DISTINCT 파생 테이블, CTE 의 순서로 행을 돌려줌 | Case 28, 29 (값과 trace) | 충족 |
| `INSERT ... SELECT` 는 병렬 | Case 30 (trace) | 충족 |

- `just ctp sql _13_issues/_26_2h _13_issues/_26_1h`, TC `82ee95521`, optdebug. `cbrd_28710` 은 head 빌드에서 답안과 다른 줄 0, `253b4d8e1d` 가 없는 빌드에서 42줄. 다른 줄은 모두 Case 28, 29 의 행 순서와 trace 이다. 새 케이스가 이 커밋을 잡는다.
- `_26_1h`, `_26_2h` 381건 중 두 빌드에서 똑같이 NOK 인 6건(cbrd_27993, 28247, 28372, 28659, 28709, 28749)은 TC 브랜치가 develop 보다 오래되어 나는 차이다. TC develop 에서 6건의 답안이나 케이스가 바뀌어 있다.

## TLA+ Verification

해당 없음. 증분은 클라이언트가 만든 XASL 의 access spec 에 표시 하나를 더할 뿐, 스레드가 함께 쓰는 상태를 바꾸지 않는다.

## Runtime Verification

- 빌드: head 를 develop `be3d5f9991`(#9330 포함)과 합친 `1af28c23df`(optdebug, release), 같은 방법으로 합친 `08d0c83733`(optdebug), develop `be3d5f9991`(CI tarball, optdebug, release). head 에는 #9330 이 없고, 충돌 없이 합쳐지고 두 모드 모두 빌드된다.
- 순서: 최상위 질의 28개. develop optdebug 2회, head optdebug, release 3회, 이 커밋이 없는 빌드 2회. 비교 기준은 `(a, id)` 의 인접 역전 수와 행 집합의 해시이고, 행 집합은 모두 같다.
- 플랜 캐시를 끈 서버(`max_plan_cache_entries=-1`, `do_select_internal ()` 경로)에서도 0곳.
- FROM 없는 SELECT, `table()`, `json_table`, 재귀 CTE, 거짓 WHERE, SHOW 등 22개 문장(develop 도 거절하는 3개 포함)은 develop 과 출력 차이 0줄. assert 와 core 없음.

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| shparkcubrid (Changes requested) | 최상위 SELECT 의 순서 | 반영됨. 재리뷰 대기 |
| beyondykk9 | 같은 건 | 반영됨 |
