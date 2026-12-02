# PR #8578 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8578](https://github.com/CUBRID/cubrid/pull/8578)
**제목:** [CBRD-26846] Fix parallel MEDIAN(DISTINCT) operand domain and keep DISTINCT in printed MEDIAN
**작성자:** HyunukLee
**HEAD SHA:** `2f8106c5b` (develop merge-base `b299cefdf`)
**JIRA:** CBRD-26846 (Improve Function/Performance, Confirmed) / 연관: CBRD-28153 (같은 QA 보고의 결함 1, BIT_* DISTINCT, 별도 이슈로 분리됨)
**TC PR:** CUBRID/cubrid-testcases#4257 (`tc/pr-8578` `5129eb1dc`, 2026-11-19 리뷰) / cubrid-testcases-private-ex#4955 (draft, 변경 없음)
**리뷰 일시:** 2026-11-17 (엔진), 2026-11-19 (TC #4257; 엔진 head 그대로 `2f8106c5b`)
**리뷰 결정:** 엔진 PR #8578 Approve (본문만) / TC #4257·#4955 리뷰 없음(draft, 사용자 지시로 제외) — 게시 2026-11-17 review 5939470696 / TC #4257: Approve 2026-11-19 review 5970898919

> **TL;DR** (Non-blocking): 결함을 찾지 못했다. merge-base optdebug 는 병렬 `MEDIAN(DISTINCT INT)` 첫 질의에서 서버가 죽고 직렬에서도 `MEDIAN(a)` 와 `MEDIAN(DISTINCT a)` 가 서로의 계획을 쓰는데, head 는 타입 10가지에서 병렬과 직렬 결과가 같고 캐시·뷰도 DISTINCT 를 지킨다.

## Summary

- **변경 요약**: 병렬 buildvalue 의 `write ()` 가 `MEDIAN(DISTINCT)` 를 raw DISTINCT 삽입 대신 `accumulate_node<PT_MEDIAN>` (함수 도메인으로 cast 후 삽입)으로 보내고, `pt_print_function ()` 이 `median(distinct a)` 를 찍는다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준: JIRA 코멘트(2026-11-16 QA 보고 결함 2)의 Expected Result 가 재현 조건에서 성립하고, JIRA Specification Changes("병렬 결과는 직렬과 동일")와 PR 본문이 말하는 변경이 구현되었는가. 이 이슈는 기능 이슈라 `design.md`·`test.md` 첨부는 없다(첨부는 성능 xlsx 2개와 `CBRD-26846_testcases.sql`).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 결함 2 Expected: `PARALLEL(8) median(distinct a)` 49.5 | head optdebug 49.5 (`parallel workers` + `gather: buildvalue`), merge-base 는 서버 종료(`-21019`) | 충족 |
| 결함 2 Expected: 이어서 실행한 일반 `median(a)` 정답 | head: DISTINCT 48 / ALL 0 데이터에서 두 순서 모두 정답. merge-base 직렬도 48/0 을 서로 바꿔 냄 | 충족 |
| 병렬 = 직렬 (Specification Changes) | INT·BIGINT·SMALLINT·FLOAT·DOUBLE·NUMERIC·VARCHAR·DATE·식·혼합 집계·빈 입력 11쌍 같음 | 충족 |
| 변환 실패 값은 직렬과 같은 오류 | 'abc' 가 섞인 VARCHAR 의 `median(distinct v)`: CS 병렬(`parallel workers: 4`)과 SA 직렬 모두 `The argument of "MEDIAN" can not be coerced to desired domain "double".` (계측 빌드 trace run) | 충족 |
| 출력 텍스트(XASL 캐시 키, 뷰 정의)에 DISTINCT | head 뷰 정의 `select median(distinct ...)`, merge-base 는 `median(...)` | 충족 |
| 결함 1 (BIT_* DISTINCT) | CBRD-28153 으로 분리, 이 PR 범위 밖 | 해당 없음 |

판정: 전 항목 충족. 같은 결함을 다루는 연관 이슈는 없다(CBRD-28153 은 다른 결함).

## TC PRs

기준: PR 본문 검증 목록과 JIRA 결함 2 의 시나리오가 TC PR 에 있고, 그 TC 가 merge-base 에서 NOK, head 에서 OK 인가. #4257 은 11-19 에 draft 가 풀려 이번에 리뷰했다(head `5129eb1dc`, 11-17 과 같음).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 타입별 병렬 vs 직렬 `MEDIAN(DISTINCT)` (INT, NUMERIC, VARCHAR) | #4257 Case 1: `PARALLEL(8)` 과 `NO_PARALLEL_SCAN` 결과를 `<=>` 로 맞추고 기대값 48/12/48/0 도 확인, trace 의 `gather: buildvalue` 가 답안에 있음 | 충족 |
| 캐시 오염(DISTINCT 뒤 일반 MEDIAN, 그 반대) | Case 2·3: 표를 따로(`mda`, `mdb`) 써서 순서마다 캐시 키가 새로 생김, 48/0 과 0/48 | 충족 |
| 뷰 정의에 DISTINCT | Case 4: `db_vclass.vclass_def like '%median(distinct %'` | 충족 |
| QA TC Case 29 주석 해제 | JIRA 코멘트: 머지 후 QA 가 해제 | 해당 없음 |

파일 검토: case 1개, 답안 1개 짝이 맞다. 헤더 주석에 `;` 없음. 데이터는 `k` 가 NULL 10%, 0..96 의 4 배수 25%, 나머지 0 이라 DISTINCT 를 빼거나 더한 계획은 다른 값을 낸다. 표·열 이름에 숫자가 없어 CTP 마스킹을 피한다. 6,000행에 md5 세 개로 페이지가 `test_mode=yes` 의 병렬 임계(32페이지)를 넘는다.
fail-before / pass-after(`just ctp sql _36_guava/cbrd_26846`, `PR=8578`, CI optdebug 타볼): merge-base(`af034d21`) 는 `cbrd_26846_median_distinct` NOK(Case 1 `-21019` 서버 종료, 뒤는 `-677`, core 1, 답안 대비 다른 줄 76), head(`0dd07518`) 는 2/2 OK. CI run 44010478267 의 `test_sql` 도 `5129eb1dc` 로 통과. #4955 는 변경 파일이 없다.
판정: 충족. 지적 사항 없음.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8578/tla/median-distinct/`
- 속성: C1 safety(MEDIAN 리스트에 들어가는 값은 리스트 컬럼 도메인, JIRA 결함 2) TLC 통과 / C2·C6 equivalence(병렬 결과·오류 = 직렬, JIRA Spec Changes·PR 본문) TLC 통과 / C3 safety(문장은 자기 DISTINCT 옵션의 계획을 씀, PR 본문 B) TLC 통과 / C5 safety(공유 peek 값은 바뀌지 않음, PR 본문) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음
- mutant: 5개 모두 위반 검출(merge-base write 2, merge-base print, 제자리 cast, 모든 DISTINCT 를 accumulate 로). 살아남은 mutant 없음.
- 경계: 행 <<1,2,2>>, 워커 2, 행 분배 전부, 타입 4, MEDIAN·SUM, DISTINCT·ALL, 숫자 아닌 문자열 1행; scale 행 4개. Apalache 는 본검사 행에서 한 스텝.
- trace validation: 수용 2건(서버 636 이벤트 5문장, 클라이언트 Print 15), 거부 4건. `2f8106c5b` + TLATRACE, optdebug, CS 모드, `parallel workers: 4`.
- 반례: 없음
- `RESULT: OK` (18 cfg, 2026-11-17)

## Runtime Verification

- CI (run 44010478267, head `2f8106c5b`, `tc/pr-8578` `5129eb1dc`): build debug·release, sql, medium, shell 통과. sql_by_cci NOK 7건(`filtered_index_basicfunction_delete_004`, `rtrim_002`, `_05_select_subquery_t`, `cbrd_25984`, `join_orderby_skip`, `cbrd_27101`, `cbrd_27683`)은 다른 PR 실행 44039774332(`436d1cd5b`)에서도 같은 7건이라 무관.
- 리뷰용 SQL(`just ctp sql`, `TC_REF=develop` + adhoc, `parallel_scan_page_threshold=32`, CI optdebug 타볼, 10,000행 97페이지):
  - head(`libcubrid.so` `0dd07518`): 타입 10가지 + 식 + 혼합 집계 + 빈 입력 병렬/직렬 11쌍 일치, 캐시 순서 2가지 정답(48.0 / 0.0), 뷰 `median(distinct ...)` 48.0, core 0.
  - merge-base(`af034d21`): 첫 병렬 `median(distinct a)` 에서 `Error:-21019`(서버 종료) 뒤 전부 `-677`, core 1. 직렬 전용 케이스는 `median(a)` 48.0(정답 0), `median(distinct a)` 0.0(정답 48), 뷰 `select median(...)` 0.0.
- trace 기록 run 은 위 TLA+ 항목과 같은 계측 빌드(`libcubrid.so` `47050c7a`).

## Existing Comments

없음 (greptile 요약 1건, 결함 없음)
