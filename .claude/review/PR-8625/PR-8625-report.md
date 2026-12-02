# PR #8625 코드 리뷰 보고서 (2차)

**PR:** [CUBRID/cubrid#8625](https://github.com/CUBRID/cubrid/pull/8625)
**제목:** [CBRD-28066] Decide the element domains of a collection constructor at XASL generation, and match element collation flags in the set domain cache
**작성자:** soheejung-cs
**HEAD SHA:** `da38099a7` (develop merge-base `2e67e1d94`; 1차 리뷰 `cc1a69380`, 그 뒤 커밋 3개)
**JIRA:** CBRD-28066 (Correct Error, Confirmed, CBRD-27817 회귀) / 연관: CBRD-27817, CBRD-27583, CBRD-27932
**TC PR:** CUBRID/cubrid-testcases#4316 (`tc/pr-8625` `681b263fc`, 아직 draft) / cubrid-testcases-private-ex#5005 (빈 draft)
**리뷰 일시:** 2026-11-20 (1차 2026-11-19, Request changes 5970897815, 보고서 `PR-8625-report-r1.md`)
**리뷰 결정:** 엔진 PR #8625 Approve (1차 Request changes 해소) / TC #4316 Comment (Non-blocking 1·2) / #5005 리뷰 없음(빈 draft)

> **TL;DR** (Non-blocking): 1차의 두 요청이 반영됐다. 표 집합은 모든 열의 도메인을 모으고(51c5b00a1), MAYBE·미결정 피연산자가 있으면 원소 도메인을 두지 않아(594d76feb) develop 이 잘못 읽던 `SET{?, 1}` 등도 맞는 값이 된다. 회귀 TC 가 들어왔지만, 원소 타입이 섞인 집합을 드라이버가 `null` 로 찍어 맞는 값인지는 답안이 보여 주지 않는다.

## Summary

- **변경 요약(1차 이후)**: `pt_decide_collection_domain ()` 이 `F_TABLE_*` 의 출력 열마다 `domain_list_column_of ()` 로 도메인을 모으고, MAYBE·미결정 피연산자가 있으면 원소 도메인을 비운다. `pt_coerce_node_collation ()` 은 콜레이션이 없는 값(NUMERIC 리터럴)을 그대로 돌려준다(+70 -7).
- **주요 이슈**: 없음
- **확인 필요 사항**: TC #4316 이 draft 상태다. 원소 값을 직접 비교하는 형태 제안(Non-blocking 1).

---

## Findings

### Non-blocking (should consider)

1. TC #4316 `cbrd_28066.sql` Case 10·11·13 — 드라이버가 원소 타입이 섞인 집합을 `null` 로 찍으므로, 답안은 "다른 타입으로 읽혀 숫자로 찍히지 않음" 만 보여 준다. 값을 바꾸는 다른 회귀가 와도 `null` 이면 통과한다. WHERE 절의 집합 비교는 head 에서 값을 가린다: `select 'eq1' from db_root where list (select id, nvl (?, 'x') from t2 order by 1) = {1, 'zz', 2, 'zz'}` 는 1행, `{1, 'yy', 2, 'zz'}` 는 0행(head optdebug SA). 같은 비교를 선택 목록에 두면 develop·head 모두 클라이언트 assert(`db_cp_query_type_helper`)가 나므로 WHERE 절이어야 한다.
2. TC #4316 머리 주석 31행 `... keep their types; a value read ...` — 머리 주석의 `;` 는 CTP 가 문장을 나누는 기준이다. 쉼표나 마침표로 바꾸는 것이 안전하다.

## JIRA -> Engine PR

기준: JIRA Expected Result 가 재현 조건에서 성립하고, 1차 리뷰의 차단 사유가 해소되었는가.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| JIRA 재현이 결과를 돌려줌 | TC Case 1 head CI ok(3행), 리뷰 SA trace run 같은 3행 | 충족 |
| IN 목록, `= ANY {}`, 행 값 IN, `SET{}`·`LIST{}`, 파생 표 | TC Case 2~9 head CI ok | 충족 |
| 1차 차단: 다열 표 집합이 첫 열 도메인만 씀(H1) | `(id, nvl)` -> `{1, 'zz', 2, 'zz'}`, `(id, v, nvl)` -> `{1, 'a', 'zz', 2, 'b', 'zz'}`, `(nvl, id)` -> `{'zz', 1, 'zz', 2}`(head optdebug SA) | 충족 |
| 594d76feb: develop 이 잘못 읽던 MAYBE 원소 | `SET{?, 1}` 2.5 -> `{1, 2.5}`, `SET{(- ?), 1}` -> `{-2.5, 1}`, `LIST (SELECT c1, TO_CHAR (?))` -> `{NULL, '2.5', 1, '2.5', 7, '2.5'}` | 충족 |
| da38099a7: SUBSETEQ 의 NUMERIC 리터럴 assert | TC Case 12, 리뷰 SA trace run 에서 optdebug assert 없음 | 충족 |

판정: 충족. 연관 이슈 중 같은 결함을 다루는 것은 없다.

## TC PRs

기준: 작성자 답글과 PR 본문의 검증 꼴이 TC 에 있는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| JIRA 재현 | #4316 Case 1 | 통과 |
| 운반 자리(IN, `= ANY`, 행 값, `SET{}`, 파생 표, INSERT·UPDATE) | #4316 Case 2~7, 9 | 통과 |
| 캐시가 찬 뒤 바인드 없는 같은 꼴 | #4316 Case 8 | 통과 |
| 다열 표 집합(리뷰 꼴) | #4316 Case 10·13 | 통과(값은 `null` 로만 확인, Non-blocking 1) |
| MAYBE 원소, SUBSETEQ | #4316 Case 11·12 | 통과 |

#4316 은 아직 draft 다. 케이스·답안은 짝을 이룬다. 머리 주석의 `;` 는 Non-blocking 2. #5005 는 변경 없는 draft 다. 판정: 승인 가능(draft 해제는 작성자 몫).

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8625/tla/collection-domain-r2/` (1차 모델 `../collection-domain/` 은 `RESULT: FAILED (1)`, H1)
- 속성: C1 safety(계획 적재) TLC 통과 / C2 safety(캐시가 다른 플래그의 도메인을 건네지 않음) TLC 통과 / C3 equivalence(표 집합의 모든 열이 제 타입) TLC 통과 / C4 equivalence(MAYBE·미결정 피연산자면 원소 도메인 없음, 값마다 제 타입) TLC 통과 / C5 safety(SUBSETEQ 의 NUMERIC 리터럴 assert 없음) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음. 1차 H1 은 `mutant-prev-head` 로 남아 거부된다.
- mutant: 11개 모두 위반 검출(merge-base 4, 1차 head, 51c5b00a1 단독, 중첩·리더·미결정 유지·한 단계 캐시 비교·da38099a7 되돌림). 살아남은 mutant 없음.
- 경계: 피연산자 int·str·nvl·bind 1~2개(scale 3), 종류 lit·table·row, 리더 유무, 캐시 none·same·other, 바인드 값 INTEGER·문자열·NUMERIC, SUBSETEQ 강제 없음·문자열·NUMERIC.
- trace validation: 수용 1건(45 이벤트: Decide 11, Find 23, Load 11), 거부 4건. `da38099a7` + TLATRACE, optdebug, SA 모드.
- 반례: 계측 오류 1건(첫 기록의 `Find` 가 SET 원소를 위치로 비교해 `same=0`; 코드는 순서와 상관없이 짝을 지음) — 계측을 고쳐 다시 기록, 23건 모두 `same=1`.
- `RESULT: OK` (22 cfg, 2026-11-20)

## Runtime Verification

- CI: run 44514284378(head `da38099a7`, 전체, tc `b79225d0e`) 와 rerun 44680278786(같은 head, 122 케이스, tc `681b263fc`) 모두 통과. `cbrd_28066.sql:ok`.
- 리뷰 SA smoke(head optdebug CI 타볼 `6b9fcc03`, merge-base optdebug `ee3d490b`): 위 JIRA 표의 값. WHERE 절 집합 비교는 head 에서 같음 1행·다름 0행, merge-base 는 abort.
- 범위 밖 관찰: `SELECT <집합> = {...} FROM db_root` 를 prepare 하면 develop·head optdebug 모두 `db_query.c:1483 db_cp_query_type_helper` assert 로 csql 이 abort 한다(이 PR 과 무관).
- trace 기록 run: 계측 빌드(`libcubridsa.so` incr 재빌드 뒤), SA.

## Existing Comments

| # | 코멘트 | 상태 |
|---|---|---|
| 1 | greptile 4623925642 / Codex 4623913219 (`F_TABLE_*` 첫 열만) | 작성자 답(51c5b00a1·594d76feb), 리뷰 재현 꼴 모두 맞는 값 |
| 2 | 1차 리뷰 Request changes 5970897815 | 작성자 답(11-20 05:33), 이 보고서로 재검토 |
