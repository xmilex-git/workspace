# PR #8891 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8891](https://github.com/CUBRID/cubrid/pull/8891)
**제목:** [CBRD-28563] Keep a bind copy that an equality reduction made from typing its user position
**작성자:** soheejung-cs
**HEAD SHA:** `317b40eea9` (develop merge-base `9506a1b8e2`)
**JIRA:** CBRD-28563 (Correct Error, Open, 첨부 없음) / 연관: CBRD-28603 (같은 축소 경로의 MERGE -621, 이 PR로 안 풀림), CBRD-27583 (파생 위치 장치), CBRD-27932 (SQLancer 캠페인)
**TC PR:** CUBRID/cubrid-testcases#4645 (`tc/pr-8891` `e01d964fcc`) / cubrid-testcases-private-ex#5358 (빈 draft, 변경 없음)
**리뷰 일시:** 2026-12-05
**리뷰 결정:** 엔진 PR Approve (review 6201729823, commit 317b40eea9) / TC PR #4645 Approve (review 6201729913, commit e01d964fcc) / private-ex #5358 리뷰 없음(빈 draft)

> **TL;DR** (Non-blocking): 바인드 복사본이 사용자 위치의 형을 정하지 못하게 막아, 준비문의 `? = n AND SUBSTR(c, n, n) …` 이 리터럴과 같은 답을 냅니다. JIRA 재현과 TC 8케이스, 추가 프로브 34개에서 head 결과가 리터럴과 같고, head에서만 생긴 회귀는 없습니다. TLA+ 검증은 `RESULT: OK` 입니다.

## Summary

- **변경 요약**: `qo_reduce_equality_terms` 가 만든 바인드 복사본에 `bind_copy` 표지를 단다. 이 복사본은 preset(형 검사가 위치의 기대 형을 미리 적는 것), bind domain 기록, 첫 노드 판정에서 빠지고, 문맥 형이 있으면 그 형의 파생 위치(클라이언트가 바인드 값을 그 형으로 바꿔 넣는 별도 자리)를 읽는다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준: Expected Result가 JIRA 재현 조건에서 성립하고, `design.md` 변경과 미정 항목이 처리되었는가.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: `EXECUTE s USING 0.9` 가 0행 (JIRA 재현 SQL 그대로, SA `PREPARE`/`EXECUTE`) | head 317b40 debug CI 빌드에서 0행, 0.4는 0행, 1은 n = 1 행, `UPPER` 대조 0행. merge-base 9506a1b8 debug에서는 n = 1 행 (R01) | 충족 |
| `design.md` 변경 항목 | JIRA 첨부 없음 (design.md / test.md 둘 다 없음) | 해당 없음 |
| `design.md` 미정 항목 | 첨부 없음 | 해당 없음 |

연관 이슈: CBRD-28603(MERGE 의 ON 을 UPDATE WHERE 의 `SUBSTR` 로 축소한 복사본이 NUMERIC 바인드를 그대로 읽어 -621)은 같은 축소 경로의 다른 결함이고 이 PR로 풀리지 않는다. 드라이버 NUMERIC 1과 SA `EXECUTE … USING 1.0` 모두 head와 base에서 -621이다(P23, trace `merge-char`). PR은 이 나중 번역을 develop 동작 그대로 둔다고 적었고 코드도 그렇다. 판정: 충족.

## TC PRs

기준: PR 검증 표의 각 행과 JIRA `test.md` 시나리오가 TC PR에 있는가 (`test.md` 첨부 없음).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 이슈 질의 `NOT (? <> n) AND NOT (SUBSTR(c, n, n) IN (…))`, NUMERIC 0.9 | #4645 Case 1 (리터럴 짝 포함) | 통과 |
| `? = n AND SUBSTR(c, n, n) IS NOT NULL`, NUMERIC 0.9 / 1.5 | Case 2 | 통과 |
| 드라이버 DOUBLE 0.9 | Case 3 | 통과 |
| NUMERIC(10,2) 열 | Case 4 | 통과 |
| BIGINT 열, `EXECUTE … USING 0.9` | Case 5 | 통과 |
| 같은 WHERE 의 UPDATE·DELETE | Case 6 | 통과 |
| 대조: 리터럴 짝, VARCHAR·CHAR 열, 문맥 형 없는 복사본, MERGE | Case 1~4 리터럴 짝, Case 8, Case 6 MERGE | 통과 |

`cbrd_28563.sql` / `.answer` 는 짝이 맞고, 헤더 주석에 `;` 가 없고, PR 본문 주장(develop NOK Case 1~6, PR 빌드 OK, CCI 같은 답)은 아래 실행과 맞는다. private-ex #5358 은 변경 없는 빈 draft라 따로 리뷰할 것이 없다. 판정: 통과.

## TLA+ Verification

```
TLA+ 검증: 통과 — .claude/review/PR-8891/tla/bind-copy-position/
- 속성: C1 OrigReadsOwn equivalence TLC 통과 IndInv 귀납성: Apalache (PR TO-BE, JIRA Expected)
        C8 NoRoundedRow safety TLC 통과 Apalache (JIRA Expected Result)
        C2 CopyReadsWant / C2b TypedCopyDerived safety TLC 통과 Apalache (PR 설명 "문맥 형의 파생 위치")
        C3 NoMissingDerived safety TLC 통과 Apalache (PR 설명 c3a71faba assert, pt_derive_host_var_position 주석)
        C4 PlainLaterKeepsUser / C5 UntypedCopyReadsUser equivalence TLC 통과 Apalache (PR 설명 "develop 처럼")
        C6 PadsReadChar, C7 CopyNeverTypes, C9 DecidedOnce safety TLC 통과 Apalache (parse_tree.h bind_copy 주석)
- 결함: 없음
- mutant: 13개 모두 위반 검출 (merge-base 표지 없음, preset 가드, record 가드, seen 가드, copyderive 분기,
  나중 번역 조건(c3a71faba), own != NULL 조건 등) / 살아남은 mutant: 없음
- 경계: NCopy=2 (복사본 1~2개, 등호 위치 전부, 나중 복사본 0~1), scale NCopy=3; IndInv 귀납성은 Apalache(NCopy=3 고정)
- trace validation: 수용 4건 (98, 124, 42, 262 이벤트), 거부 3건 (변조 이벤트 6, 9, 25에서 정지)
- 반례: 없음
- RESULT: OK (28 cfg, run bind-copy-position-20261205-172604-3809174), TLAPS 요청 없음
```

같은 가드를 계측 빌드에서 환경변수 mutant로 끄고 TC와 프로브를 돌린 결과: 표지 제거(19줄), preset+record 가드 제거(19줄), 나중 번역 조건 제거(MERGE -21019 assert)는 답이 깨진다. preset 가드만 제거하면 문자열 바인드 `'1'` 이 -621로 실패한다(앞서 방문한 복사본이 복사본이 적은 INTEGER와 비교해 파생 위치로 가지 않음). record·seen 가드와 copyderive 분기는 제거해도 모든 실행 결과가 같다. copyderive 분기는 값이 있는 컴파일에서 그 아래 일반 규칙(`need = own`)이 같은 파생 위치를 만들고, CTAS 의 `host_var_derive_later` 번역은 복사본에 문맥 형을 주지 않아(trace에서 own=-1) 분기가 실행되지 않는다. 세 경우 모두 PR 설명의 구조 claim(C2b, C7)이 막는 동작이라 질문으로 올리지 않았다.

## Runtime Verification

- CI gha-ci run 47297418261 (head 317b40 debug, `tc/pr-8891` e01d964): build debug·release 통과, medium 통과. sql·sql_by_cci NOK 1건 `cbrd_28239` (최근 다른 PR 런 25건 이상에서 같은 NOK). shell NOK 2건: `cbrd_27099` (CBRD-28593, 다른 PR 런에서 반복), `bug_bts_8907` (다른 PR 4건 49fd9dd·9495d45·7b1239e·d480ee4 에서도 NOK). `cbrd_28563` 은 sql·sql_by_cci 모두 OK.
- fail-before / pass-after (CI tarball, `just ctp sql`, PR=8891): merge-base 9506a1b8 debug NOK (답안과 19줄 차이, Case 1~6 의 0.9→1·1.5→2·1.00·UPDATE/DELETE), head 317b40 debug OK.
- 추가 프로브 (리뷰 전용 adhoc, base·head 각각, JDBC와 CCI): P01~P24 (LEFT·ELT·CONCAT·IS NOT NULL·NVL/CASE·파생 테이블 상수 열·상관 부질의·외부 조인 ON·조인 항·두 바인드·문자열 바인드·DOUBLE 열·UNION/GROUP BY/ORDER BY·인덱스·INSERT SELECT·EXECUTE 형 바꿔 7회·CTAS·드라이버 MERGE·UPDATE), M01~M06 (CTAS PARTITION, INSERT VALUES 후 INSERT SELECT, ON DUPLICATE KEY UPDATE, 함수 인덱스, ADD PARTITION), R01~R04 (JIRA 재현, 범위 밖 바인드, IN 한 원소, PL/CSQL 정적·동적 SQL). base→head 차이는 sql 23줄, CCI 23줄, multi 8줄, more 3줄이고 모두 base가 리터럴과 다르던 행이다. head에서만 달라진 결과는 0건이다. ELT 드라이버 바인드 -454, 드라이버 MERGE -621, 문자열 문맥의 표기 차이, CTAS PARTITION 바인드 -494는 base와 head가 같다.
- 메모리 검사: head debug에 `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` (CTP CS 모드). TC·프로브·multi 결과가 일반 실행과 0줄 차이, core 0.
- release 런타임 실행은 하지 않았다(CI release 빌드 통과만). 변경은 클라이언트 쪽 컴파일 코드다.
- develop drift: merge-base 이후 develop 8커밋 중 4개가 parser/rewriter 를 건드린다(CBRD-28482 CAS statement cache 의 파생 자리 재계산 포함). `git merge-tree` 는 충돌 없음, 합친 빌드는 돌리지 않았다.
