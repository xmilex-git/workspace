# PR #8625 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8625](https://github.com/CUBRID/cubrid/pull/8625)
**제목:** [CBRD-28066] Decide the element domains of a collection constructor at XASL generation, and match element collation flags in the set domain cache
**작성자:** soheejung-cs
**HEAD SHA:** `cc1a69380` (develop merge-base `2e67e1d94`)
**JIRA:** CBRD-28066 (Correct Error, Confirmed, CBRD-27817 회귀) / 연관: CBRD-27817, CBRD-27583, CBRD-27932
**TC PR:** CUBRID/cubrid-testcases#4316 (draft, 변경 없음) / cubrid-testcases-private-ex#5005 (draft, 변경 없음)
**리뷰 일시:** 2026-11-19
**리뷰 결정:** 엔진 PR #8625 Request changes (top-level, 기존 bot 스레드 재현 + 회귀 TC 요청) / TC #4316·#5005 리뷰 없음(빈 draft) — 게시 2026-11-19 review 5970897815

> **TL;DR** (Blocking): JIRA 재현과 PR 본문의 꼴은 head 에서 결과를 돌려준다. 그런데 열이 여럿인 표 집합(`LIST (SELECT id, NVL(?, 'x') FROM t2)`)은 develop 이 `-1383` 으로 거부하던 계획을 head 가 첫 열 도메인만으로 적재해 틀린 값을 돌려준다. greptile·Codex 가 이미 지적했고 답이 없으며, 런타임으로 재현했다.

## Summary

- **변경 요약**: `pt_decide_collection_domain ()` 이 미결정 집합 생성자의 원소 도메인을 피연산자 regu 의 확정 도메인으로 다시 만들고, `pt_reader_domain ()`·`pt_make_regu_subquery ()` 가 집합 원소까지 판정하며, `tp_domain_find_set ()`·`tp_is_domain_cached ()` 가 원소 콜레이션 플래그를 중첩까지 비교한다.
- **주요 이슈**: `F_TABLE_*` 생성자가 첫 열 도메인 하나만 남겨 다른 열 값이 깨진다(기존 bot 코멘트, Existing Comments 1).
- **확인 필요 사항**: 회귀 TC 가 없다(TC PR 두 개 모두 빈 draft).

---

## Findings

새 항목 없음. 차단 사유는 이미 달린 bot 코멘트(Existing Comments 1)이고, 리뷰에서 런타임으로 재현했다. `F_TABLE_*` 의 피연산자는 부질의 regu 하나이고 그 도메인은 첫 열이다(`pt_make_regu_subquery ()` 의 `domain_list_column_of (xasl, 0)`). 그래서 `pt_decide_collection_domain ()` 이 표 집합을 다시 만들면 나머지 열의 타입이 빠지고, `qdata_convert_table_to_set ()` 은 그 도메인으로 값을 저장한다.

## JIRA -> Engine PR

기준: JIRA Expected Result 가 재현 조건에서 성립하고, PR 본문의 원인 1·2 수정과 "결과는 CBRD-27817 이전과 같다" 가 성립하는가. `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| JIRA 재현(`(- NULLIF(?, ?)) NOT IN (NULLIF(?, CASE ...), 1)`) 이 결과를 돌려줌 | head optdebug 2행; develop release `-1383`, develop optdebug `stx_map_stream_to_xasl` assert | 충족 |
| PR TO-BE: IN 목록, `= ANY {}`, 행 값 IN, `SET{}`·`LIST{}`·`MULTISET{}`, 파생 표 리더 | head 에서 모두 결과, develop release 는 모두 `-1383` (리뷰 smoke 12 문장) | 충족 |
| PR TO-BE: 결과는 CBRD-27817 이전과 같음 | 리터럴 생성자는 바인드·리터럴 짝이 같음. `F_TABLE_*` 다열(서로 다른 타입)은 `{1, 41581056, 2, 41581056}` 같은 깨진 값 | 부분 (Existing Comments 1) |
| 원인 2: 캐시가 다른 플래그의 도메인을 건네지 않음 | TLA+ C2, trace `Find same=1` 전부; PR 본문의 세션 간 오염 재현은 SA 한 세션에서 develop 도 재현되지 않음(CS 결과는 Runtime 절) | 충족 |

판정: 부분. 같은 결함을 다루는 연관 이슈 없음(CBRD-27817 은 원인 커밋).

## TC PRs

기준: PR 본문 검증 목록(1,456개 꼴 매트릭스, 세션 간 캐시 오염)의 시나리오가 TC 에 있는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| JIRA 재현 | 없음 | 미충족 |
| IN·`= ANY`·행 값·`SET{}` 등 운반 자리 | 없음 | 미충족 |
| 세션 간 캐시 오염 | 없음 | 미충족 |

#4316·#5005 는 모두 변경 파일이 없는 draft 다. 판정: 회귀 TC 없음(게시 여부는 grill 에서 결정).

## TLA+ Verification

TLA+ 검증: 실패 — `.claude/review/PR-8625/tla/collection-domain/`
- 속성: C1 safety(계획 적재, JIRA Expected) TLC 통과 / C2 safety(캐시가 다른 플래그 도메인을 건네지 않음, PR 원인 2) TLC 통과 / C3 equivalence(다시 만든 생성자의 값이 그대로 읽힘, PR TO-BE) TLC 실패(H1). IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: H1 코드 cfg 실패, 런타임 재현(head optdebug `cc1a69380`, `libcubrid.so` `db1afff6`: 2열 `{1, 41581056, 2, 41581056}`, 3열 `{1, 23134208, 41581056, ...}`), 후보 수정 cfg(표 집합은 모든 열의 확정 도메인, 미결정 열이 있으면 원소 도메인 없음) 통과.
- mutant: 7개 모두 위반 검출(merge-base 2, 중첩 미결정, 리더 미처리, 미결정 피연산자 유지, CBRD-27016 한 단계 비교, H2 의 merge-base 재현). 살아남은 mutant 없음.
- 경계: 피연산자 클래스 4(int, str, NVL 계열, 맨 바인드) × 1~2개(scale 3개), 종류 lit·table·row, 리더 유무, 캐시 항목 3가지, 바인드 값 타입 2.
- trace validation: 수용 2건(클라이언트 32 이벤트, 서버 17 이벤트), 거부 3건; H1 이 기록된 run 에도 보인다. `cc1a69380` + TLATRACE, optdebug, CS 모드.
- 반례: H1(구멍, 런타임 재현, bot 지적과 같음), H2(선재: `LIST (SELECT id, ? FROM t2)` 는 develop release 도 같은 깨진 값, 범위 밖).
- `RESULT: FAILED (1)` (22 cfg 중 H1 코드 cfg 1개, 2026-11-19)

## Runtime Verification

- CI (run 44450063481, head `cc1a69380`): build debug·release, sql, medium, shell, sql_by_cci 통과. TC 브랜치는 변경 없음.
- 리뷰 smoke(SA, 문장마다 새 프로세스, CI 타볼): head optdebug(`db1afff6`), develop optdebug(`ee3d490b`), develop release(`6d379399`). JIRA 재현과 PR 꼴 12개는 head 결과, develop release `-1383`, develop optdebug assert. 표 집합 다열은 head 깨진 값, develop release `-1383`. 리터럴 생성자의 바인드·리터럴 짝 7쌍은 head 에서 같음.
- 캐시 오염: PR 본문의 "다른 세션의 `SELECT SET{c0, 1}` 도 실패" 는 리뷰에서 재현하지 못했다. develop release 에서 IN 목록 준비문이 `-1383` 으로 실패한 뒤 같은 세션의 `SELECT SET{c0, 1}` 은 SA(`varchar(10)`, `varchar`)와 CS(CTP 컨테이너, 새 서버) 모두 결과를 돌려준다. 세션 둘을 쓰는 CS 조건은 돌리지 않았다. 같은 CS run 에서 head 는 2열 표 집합에 `1,41581056,2,41581056` 을 낸다.
- trace 기록 run: 위 TLA+ 항목의 계측 빌드(`libcubrid.so` `3d6b5c5e`, `libcubridcs.so` `6b70e971`).

## Existing Comments

| # | 코멘트 | 상태 |
|---|---|---|
| 1 | greptile 4623925642 / Codex 4623913219 (`xasl_generation.c:9213`, `F_TABLE_*` 는 첫 열만 집합에 반영) | 작성자 답 없음. 리뷰에서 재현: head 는 깨진 값, develop release 는 `-1383` |
