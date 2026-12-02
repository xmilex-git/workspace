# PR #8578 게시용 리뷰 코멘트

게시 전 확인용. 사용자 승인 뒤에만 GitHub 에 올린다.

## 1. CUBRID/cubrid#8578 (엔진)

- 이벤트: APPROVE
- commit_id: `2f8106c5b9ac07b2c376d377cf7d37da53301937`

### Top-level

`write ()` 의 `MEDIAN(DISTINCT)` 갈래와 `pt_print_function ()` 출력을 head(`2f8106c5b`) 기준으로 읽고 돌려 봤습니다. `parallel_scan_page_threshold=32`, 10,000행 테이블에서 merge-base(`b299cefdf`) debug 빌드는 첫 `PARALLEL(8) median(distinct a)` 에서 서버가 내려가고, 직렬에서도 `median(a)` 가 48, 이어지는 `median(distinct a)` 가 0 을 돌려줍니다(정답 0, 48). 이 PR 의 debug 빌드는 INT, BIGINT, SMALLINT, FLOAT, DOUBLE, NUMERIC, VARCHAR, DATE, 식, 다른 집계와 섞인 경우, 빈 입력까지 병렬과 `NO_PARALLEL_SCAN` 결과가 모두 같고, 두 실행 순서와 뷰(`select median(distinct ...)`)도 정답이었습니다. 숫자가 아닌 문자열이 섞인 `median(distinct v)` 는 병렬과 직렬이 같은 coerce 오류를 냅니다.

### Inline

없음

## 2. CUBRID/cubrid-testcases#4257 (TC, 2026-11-19)

- 이벤트: APPROVE
- commit_id: `5129eb1dcd8eaac120842b5961c6af3af92abf36`

### Top-level

`_36_guava/cbrd_26846` 을 develop(`b299cefdf`) debug 빌드로 돌리면 `cbrd_26846_median_distinct` 의 Case 1 에서 서버가 내려가 NOK 이고(-21019 뒤 -677), 이 PR 의 debug 빌드에서는 두 케이스 모두 OK 입니다. Case 2, 3 이 표를 따로 써서 순서마다 캐시 키가 새로 생기는 것도 확인했습니다.

### Inline

없음
