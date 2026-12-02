# cubrid-testcases-private-ex #4845 TC 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#4845](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/4845)
**제목:** [CBRD-26930] Enhancing testcase scenarios for Clamp parallel sort degree to actually-reserved workers
**작성자:** ssihil
**HEAD SHA:** `6bb70ef88` (base develop, develop 보다 46 커밋 뒤)
**JIRA:** CBRD-26930 (Correct Error, 엔진 PR #7289 머지됨) / 원 TC: #4355 (머지됨)
**리뷰 일시:** 2026-11-18
**리뷰 결정:** Approve, 원 TC 줄 지적은 게시 안 함 -- 게시 2026-11-18 review 5951950268

> **TL;DR** (Non-blocking): 추가한 검사 5·6·7 에서 결함을 찾지 못했다. 최신 develop optdebug(`406d2d87a`)에서 8/8 OK 이고, PR 본문의 엔진 주장(GROUP BY·분석 함수 분기의 clamp, trace 의 워커 수 = 정렬 태스크 수)은 코드와 맞는다.

## Summary

- **변경 요약**: `cbrd_26930` 에 GROUP BY 정렬(검사 5), 분석 함수 정렬(검사 6), 한 질의의 GROUP BY -> ORDER BY 두 정렬(검사 7)의 부분 예약 검사를 더하고, 서버 상태 검사를 8번으로 옮겼다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 원 TC(#4355, 우리 작성)에 남은 룰북 위반 3건을 이번 PR 에 요구할지 (grill)

---

## Findings

없음 (추가된 줄 기준)

원 TC 에서 온 줄의 룰북 위반 (writing-rules "Changing an existing TC": 바꾸는 TC 는 New TC 규칙에 맞춘다). 모두 #4355 에서 우리가 쓴 줄이다:
- `cbrd_26930.sh:2` 빈 줄 -> DESCRIPTION 블록이 3행에서 시작 (룰북: 2행).
- `cbrd_26930.sh:84`, `:175` abort 경로가 `exit 0` (룰북: `exit 1`).
- `cbrd_26930.sh:159`, `:276` `grep "${dbname}"` (shell-rules 12: `grep "Server ${dbname} "`).

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| A/C: `push_task` 수가 예약 수를 넘지 않음 (ORDER BY) | 검사 2·3, 원 TC | 통과 |
| issue 의 질의 모양 DISTINCT + ORDER BY | 검사 4, 원 TC | 통과 |
| 같은 A/C, `SORT_GROUP_BY` 분기 | 검사 5: `GROUPBY (... hash: false, sort: true` 다음 줄 `parallel workers: 2`, 300행 = 직렬 | 통과 |
| 같은 A/C, `SORT_ANALYTIC` 분기 | 검사 6: `ANALYTIC #1` 다음 줄 `parallel workers: 2`, 60,000행 = 직렬 | 통과 |
| 한 질의 안 두 정렬의 예약·반납 (bagus-kim 제안) | 검사 7: GROUPBY·ORDERBY 모두 2. `sort_listfile()` 의 cleanup 이 `release_workers()` 를 부르므로 반납이 늦어지면 ORDER BY 가 직렬이 되어 NOK | 통과 |
| `SORT_ORDER_WITH_LIMIT` | 제외 (top-N 정렬로 병렬 정렬에 가지 않음, 본문에 사유) | 통과 |
| 서버 abort·코어 | 검사 8 (마지막에 둬서 5~7 의 abort 도 잡음) | 통과 |

- 엔진 근거: develop `sort_check_parallelism()` 의 두 분기 모두 `get_reserved_workers()` 를 돌려주고, `sort_end_parallelism()` 은 `gstats->parallel_num`·`astats->parallel_num` 에 `px_parallel_num`(태스크 수)을 쓴다. GROUP BY·분석 함수 분기는 `47fcc321f`(CBRD-26795)에 처음 들어올 때부터 clamp 가 있었다. 그래서 "검사 5~7 은 fail-before 를 보일 빌드가 없다"는 본문 설명이 맞다.
- 헤더 주석: shell 이라 `;` 규칙 해당 없음. `bash -n` 통과.
- 판정: 승인 가능.

## TLA+ Verification

면제: TC 파일만 바뀌었고 엔진 diff 가 없다.

## Runtime Verification

- `TC_REF=6bb70ef88 BUILD=develop 406d2d87a optdebug (gha-ci archive) just ctp shell _06_issues/_26_2h/cbrd_26930`: **8/8 OK**, 코어 0, 10초 (run `shell-20261118T062655Z-1259729`).
- pre(`2c66b9a`) 1/8 OK 는 작성자 표를 인용하고 다시 돌리지 않았다. 검사 5~7 을 clamp 를 뺀 변형 엔진으로 NOK 를 보이는 실행은 하지 않았다 (코드로만 확인).

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| bagus-kim | 한 질의에 두 정렬 시나리오 추가 | 반영 (검사 7) |
| bagus-kim | 검사 6 결과 `sort` 후 비교 | 반영 (검사 5 에도) |
| kiho-um, bagus-kim | APPROVED (`a99e22d6e`) | 현재 head `6bb70ef88` 이전 커밋 |
