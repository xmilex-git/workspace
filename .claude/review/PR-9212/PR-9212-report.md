# PR #9212 코드 리뷰 보고서 (r3)

**PR:** [CUBRID/cubrid#9212](https://github.com/CUBRID/cubrid/pull/9212)
**제목:** [CBRD-28710] Scan an ordered list serially when its row order is observed
**작성자:** HyunukLee
**HEAD SHA:** `68d67c9b2f0a2a8f115827a180eeea1cb340c8d9` (r1 head `58ab6799a9`, develop 머지 3ba0ee2234)
**JIRA:** CBRD-28710 (Correct Error, Confirmed, assignee hulee) / 연관: CBRD-26722 (회귀 원인), CBRD-28446 (ROWNUM 형태, 머지됨), CBRD-28345 (hash probe exchange)
**TC PR:** CUBRID/cubrid-testcases#5040 (`tc/pr-9212` 1b6057d05b) / CUBRID/cubrid-testcases-private-ex#5790 (draft, 변경 없음)
**리뷰 일시:** 2026-12-15 (r1·r2 2026-12-14: 엔진 Approve 6327628545 + 인라인 4910638489, 답글 4911146451, TC Approve 6327628840)
**리뷰 결정:** 엔진 PR Approve 6345002091 (68d67c9b2f), TC #5040 Approve 6345002286 (1b6057d05b), private-ex #5790 리뷰 없음

> **TL;DR** (Non-blocking): r2에서 권한 hash probe exchange 차단(ec2cc94a4)과 자기 ORDER BY 블록 예외(68d67c9b2), 집계 인자 세션 변수 검사가 들어갔고, head optdebug CS(10만 행)에서 네 형태 모두 3/3 직렬 정답과 같습니다. 새 결함은 없습니다.

## Summary

- **증분 요약**: `process_xasl_node_recursive ()`가 블록을 평가할 때 `XASL_HASH_PROBE_EXCHANGE_ELIGIBLE`(CBRD-28345 probe exchange 승격 허용 플래그)을 지우고, 순서에 기대는 블록이 정렬된 list로 hash join을 구동하면 다시 걸지 않는다. 자기 ORDER BY로 출력 순서를 정하는 BUILDLIST는 예외로 exchange를 유지한다. ROWNUM 블록은 바깥이 순서를 보지 않아도 순서를 보는 블록으로 다룬다. `mark_list_sources_unobserved ()`는 BUILDVALUE 집계 인자의 세션 변수 대입도 본다.
- **주요 이슈**: 없음.
- **확인 필요 사항**: 없음. 두 번 참조한 CTE 본문을 직렬로 두는 판단(greptile 4909659900 답글)은 공유 결과를 순서에 기대는 독자도 읽으므로 맞다.

---

## Findings

없음

## JIRA -> Engine PR

기준은 r1과 같다(JIRA 첨부 없음, 본문 "3. 수정"을 설계로 읽음). r1의 Q1~Q5 행은 r1 판정(base 3/3 NOK -> head 3/3 OK)을 그대로 쓰고, 증분이 바꾼 행만 적는다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Q1~Q5 (r1) | 증분은 exchange 조건과 미관측 전파만 바꾼다. CI `cbrd_28710` Case 1~7 ok | 충족 |
| r2 지적: 정렬된 뷰가 구동하는 hash join INSERT | head 3/3 `333340552025067`(= `row_number() over (order by a, id)`), probe 줄에 `input: exchange queue` 없음 | 충족 |
| 같은 조인 위 `rownum`, `row_number() over ()` | head 3/3 같은 값 | 충족 |
| 자기 ORDER BY 블록 예외(68d67c9b2) | `... order by x.a, x.id` INSERT 3/3 같은 값, probe 줄 `parallel workers: 2 ... input: exchange queue` 유지 | 충족 |
| COUNT·SUM 아래 병렬 유지 | 같은 조인의 `count(*), sum(cast(x.a as bigint))`: temp scan `parallel workers: 4 ... gather: buildvalue` | 충족 |
| 집계 인자 세션 변수(greptile 4909659882) | ec2cc94a4가 `agg_list` 피연산자를 검사. TC Case 13이 쌍둥이 값 `900133566` | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| r1 시나리오(Case 1~10) | r1 판정, answer 줄 불변 | 충족 |
| hash join INSERT / ROWNUM | Case 11, 12 (`PARALLEL(1)` 쌍둥이 `13333692393720`) | 충족 |
| 통과 뷰 위 `sum(@s := @s + c)` | Case 13 (`NO_PARALLEL_SCAN` 쌍둥이 `900133566`) | 충족 |
| exchange 부재 trace | Case 14 (probe 줄에 병렬 줄 없음) | 충족 |
| index로 생략된 ORDER BY 확인(greptile 4909646234) | Case 15 (`skip order by: true`, ORDERBY 줄 없음, 뷰 scan 직렬) | 충족 |

파일 검토: case·answer 한 쌍, 헤더 주석에 `;` 없음. gha-ci 49441563253(엔진 68d67c9b2f debug, `tc/pr-9212` 1b6057d05b)에서 `cbrd_28710.sql:ok`, 관련 `cbrd_28345`(4건)·`cbrd_26258`(3건)·`cbrd_28446`·`cbrd_27135`도 ok. 판정: 충족.

## TLA+ Verification

해당 없음: 증분도 XASL 생성 단계에서 클라이언트 스레드 하나가 `thread_local` 집합으로 spec·XASL 플래그를 정하는 `px_scan_checker.cpp`만 바꾼다. 스레드 사이에 공유하는 상태나 그 순서는 바뀌지 않는다.

## Runtime Verification

- CI 재사용: gha-ci 49441563253 (head 68d67c9b2f). build debug/release, medium pass. sql 실패 2건(`cbrd_28841`, `cbrd_26006_float_numeric/1_nl_join`)은 다른 PR 런 49459043624·49461708400·49465365926에도 있고, shell 6건은 49459043624에도 같은 목록이 있어 이 PR과 무관하다.
- 로컬 CS 서버 한 대: CI tarball pr/68d67c9b2f debug(optdebug, libcubrid sha256 c5502654…), conf는 엔진 기본값 + `data_buffer_size=512M`, `sort_buffer_size=2M`. 10만 행 `t`(a 고유, md5 8개)와 같은 id의 `t2`.
  - P1 r2 INSERT, P2 같은 INSERT + `order by x.a, x.id`, P3 조인 위 `rownum`, P4 조인 위 `row_number() over ()`: 각 3/3 `333340552025067`.
  - trace: P1 probe 줄 병렬 없음, P2 `input: exchange queue` 유지, COUNT·SUM 형태 temp scan `gather: buildvalue`.
- 실행 스크립트와 출력은 리뷰 뒤 정리했다(위 수치가 기록).

## Existing Comments

| 코멘트 | 요지 | 리뷰어 확인 |
|---|---|---|
| 4910638489 / 작성자 답 4924591235 | exchange 차단 수정 | 위 P1~P4로 확인 |
| greptile 4909659882 / 4924591423 | 집계 인자 세션 변수 | ec2cc94a4 코드와 Case 13으로 확인 |
| greptile 4909659900 / 4924591605 | 두 번 참조한 CTE 본문 직렬 | 결과는 같고 공유 결과의 다른 독자를 지키는 판단이라 받아들임 |
| greptile 4909646234 (TC) / 4924591741 | Case 5 정렬 생략 미확인 | Case 15로 확인 |
