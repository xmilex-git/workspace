# PR #9191 코드 리뷰 보고서 (2차, 증분)

**PR:** [CUBRID/cubrid#9191](https://github.com/CUBRID/cubrid/pull/9191)
**제목:** [CBRD-28839] Evaluate the correlated subqueries of the SELECT list after ORDER BY ... LIMIT
**작성자:** shparkcubrid
**HEAD SHA:** `7f6e99a405` (develop merge-base `d0cfb4d37e`, 1차 리뷰 head `f29cb75024` 위 1 커밋)
**JIRA:** CBRD-28839 (Improve Function/Performance, Develop, 담당 shpark) / 연관: CBRD-24046(부질의 결과 캐시), CBRD-28847(윈도 함수 필터 형태, 분리)
**TC PR:** CUBRID/cubrid-testcases#5015 (`tc/pr-9191` `4d6d48581`, Case 17 추가) / CUBRID/cubrid-testcases-private-ex#5765 (draft, 변경 파일 0)
**리뷰 일시:** 2026-12-17
**리뷰 결정:** 엔진 #9191 APPROVE 6385477969 (7f6e99a405), TC #5015 REQUEST_CHANGES 6385478938 (4d6d48581, 인라인 4957559085), TC-EX #5765 리뷰 없음(변경 없음). 리뷰 세션 판단(P41)

> **TL;DR** (Blocking): 엔진의 7f6e99a405 는 Hamkua 님이 찾은 결과 캐시 오답을 고친다. 바깥 블록만 읽는 부질의가 든 항목을 더는 미루지 않아, 그 항목이 읽는 바깥 컬럼이 캐시 키에 다시 들어간다. TC #5015 의 Case 17 은 Case 16 이 만든 인덱스 때문에 정렬을 건너뛰는 계획으로 돌아서, 결함이 있는 f29cb75024 에서도 통과한다. 그래서 이 결함을 잡지 못한다.

## Summary

- **변경 요약**: `pt_ordby_post_item_pre ()` 가 항목 바로 아래 부질의의 `correlation_level == 1`(이름 해석이 매기는 상관 깊이, 1 은 정렬 블록에 상관)일 때만 항목을 미룬다. `pt_make_sq_cache_key_struct ()` 는 `ordby_post_outptr_list` 가 있는 블록을 캐시하지 않는다. `qexec_orderby_post_output ()` prototype 을 정의 순서 자리로 옮겼다(1차 NIT 반영).
- **주요 이슈**: 엔진 없음. TC Case 17 이 고친 결함을 다시 만들지 못한다.
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. (TC #5015) `sql/_36_guava/cbrd_28839/cases/cbrd_28839.sql:218` - Case 16 이 204 행에서 만든 `i28839_a_v (v, id, g)` 가 Case 17 까지 남는다. 그래서 Case 17 의 블록은 `t28839_a` 를 covering index 로 읽고 ORDER BY 를 건너뛴다(trace `SCAN (index: dba.t28839_a.i28839_a_v) ... covered: true`, ORDERBY 없음). 그 결과 첫 문장은 f29cb75024 debug 에서도 답지와 같은 행을 돌려주고, 헤더가 말하는 "결과 캐시가 다른 행의 값을 주지 않게 지킨다"는 목적을 채우지 못한다. Case 17 앞에 `drop index i28839_a_v on t28839_a;` 를 넣고 답지에 `0` 블록 하나를 더하면 f29cb75024 에서 첫 문장 id 2, 3, 5 행이 197, 197, 195 로 나와 실패하고, head 와 develop 에서는 통과한다(CTP 로 확인). 셋째 문장도 그때 정렬 뒤 평가를 탄다(부질의 실행 head 6 회, develop 60 회. 인덱스가 있으면 둘 다 6 회).

## 문제 판정

실제 문제(1차와 같음). develop `d0cfb4d37e` debug CS 에서 이슈 Q1 형태(sa 2,000 행, sb 1,000 행, LIMIT 5)는 부질의를 2,000 번 실행해 sb 를 2,000,000 행 읽는다. CTE 형태도 같다. 반환 행은 5 개다.

## JIRA -> Engine PR

기준: Expected Result 가 JIRA 재현 조건에서 성립, `design.md` 변경 구현, 미정 항목 해소. design 행은 1차 보고서와 같아 이번 커밋이 바꾼 것만 적는다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected: Q1 부질의가 남은 행에서만 | head 병합 빌드 trace: sb `readrows: 5000`(5 회), develop 2,000,000 | 충족 |
| Expected: Q2(CTE) 같은 동작 | 같은 데이터 CTE: head 5,000 행, develop 2,000,000 행 | 충족 |
| design 5.3 항목 조건(상관 부질의가 든 항목) | 정렬 블록에 상관된 부질의로 좁힘. 바깥만 읽는 부질의는 캐시를 꺼도 블록 실행마다 1 번 돈다(sb 1,000 행, 세 빌드 같음) | 충족 |
| 리뷰 지적(Hamkua): 미룬 항목만 읽는 바깥 컬럼이 캐시 키에서 빠짐 | 재현 SQL head 12/22/32 = develop, f29cb75024 는 둘째 행 12 | 충족 |

판정: 충족.

## develop 대비 달라지는 것

1차에서 본 두 줄(남은 행에서만 부질의 실행, LIMIT 이 버리는 행의 부질의 오류가 사라짐)은 그대로다. 이번 커밋이 바꾼 것만 적는다.

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 항목의 부질의가 정렬 블록 바깥만 읽음 | 행에서 평가 | 행에서 평가(f29cb75024 는 미룸) | 해당 없음, develop 과 같다 |
| 미룬 항목이 있는 블록의 상관 부질의 결과 캐시 | 블록에 자기 상관 부질의(`dptr_list`, 블록 행마다 다시 도는 부질의 목록)가 있어 캐시 안 함 | 캐시 안 함(dptr 검사 + 새 검사) | 해당 없음, develop 과 같다 |

## TC PRs

기준: PR 검증 목록과 JIRA `test.md`(첨부 없음)의 시나리오가 TC PR 에 있는지. Case 1-16 은 1차와 같다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Case 1-16(1차 표) | #5015, head 병합 빌드 PASS | 충족 |
| 블록이 상관 부질의이고 미룬 항목만 바깥 컬럼을 읽음(결과 캐시) | Case 17 첫 문장. f29cb75024 에서도 PASS | 미충족(Blocking 1) |
| 같은 형태에서 부질의가 블록을 읽어 항목을 미룸 | Case 17 셋째 문장. 인덱스 계획이라 head 와 develop 이 같은 경로 | 부분(Blocking 1 로 함께 풀림) |

파일 검토: 새 헤더 주석과 `--` 주석에 `;` 없음, 답지는 정수만 출력해 `sql_by_cci` 답지가 따로 필요 없다. 판정: #5015 Request changes, #5765 변경 없음.

## TLA+ Verification

해당 없음. 이번 커밋은 XASL 생성 중 한 스레드가 항목을 미룰지 정하는 조건과 결과 캐시 키 수집의 거절 조건만 바꾼다. 여러 스레드가 함께 쓰는 상태는 바꾸지 않는다.

## Runtime Verification

- 빌드(모두 gha-ci optdebug "debug" tarball): head 병합 `b067b26d38` = 7f6e99a405 + develop c05ce4c (run 49977345011, libcubrid `532dd8adf1b85ed2`), `f29cb75024` (run 49202785138, `52601610aed8f2a9`), develop `d0cfb4d37e` (run 48757682987, `64bda9e394a0ba3b`).
- develop drift: d0cfb4d37e..develop 에 CBRD-28635(#8921, ORDERBY_NUM 하한) 등 같은 파일 커밋이 있다. 모두 c05ce4c 에 들어 있고, head 병합 빌드에서 TC(Case 3, 16 offset)와 offset probe Q7 이 develop 과 같다.
- TC: `just ctp sql _36_guava/cbrd_28839`, `PR=9191`(tc `4d6d48581`). head PASS 1/1, f29cb75024 PASS 1/1(Case 17 이 결함을 못 잡음), develop FAIL 1/1(기존 `-459` 문장).
- 제안 검증: adhoc 트리 `_99_review_adhoc/cbrd_28839fix`(Case 17 앞 `drop index` 1 줄 + 답지 `0` 블록 1 개). head PASS, f29cb75024 FAIL(차이 6 줄, 첫 문장 id 2, 3, 5).
- Probe(CS, 세 빌드 같은 데이터, SELECT 10 개: Hamkua 재현, 블록을 읽는 부질의 + 바깥 컬럼, 두 종류 부질의 혼합, 중첩, UNION 부질의, 조인 블록, offset, 이슈 Q1, 바깥만 읽는 부질의 2 종): head 와 develop 차이 0 줄. f29cb75024 는 2 줄(Hamkua 재현 둘째 행 12). `max_subquery_cache_size=0` 에서는 세 빌드 모두 develop 과 차이 0 줄.
- trace: Hamkua 형태에서 f29cb75024 는 바깥 부질의 `SUBQUERY_CACHE (hit: 1, miss: 2)`(상관 부질의 결과 캐시), head 와 develop 은 그 캐시가 없다. UNION 부질의와 중첩 부질의 형태는 head 에서 미뤄진다(부질의 3 회, develop 5 회).
- 메모리 점검: head install 복사본 `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 같은 probe 와 trace. 결과 차이 0 줄, 서버 로그 assert 0, core 없음.
- CI: run 49977345011 의 build 2 종과 test_medium pass. test_sql 등은 리뷰 시점에 실행 중이었고 판정 근거로 쓰지 않음(P40).
