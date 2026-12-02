# PR #8661 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8661](https://github.com/CUBRID/cubrid/pull/8661)
**제목:** [CBRD-28165] Pin an auto-parameterized number compared with a wider number column, as a literal is
**작성자:** soheejung-cs
**HEAD SHA:** `7ef968e660` (develop merge-base `de4bb116e5`)
**JIRA:** CBRD-28165 (Sub-task of CBRD-27361, Confirmed, 첨부 없음)
**TC PR:** CUBRID/cubrid-testcases#4356 (빈 draft) / cubrid-testcases-private-ex#5051 (`tc/pr-8661` `833235c08`)
**리뷰 일시:** 2026-11-24
**리뷰 결정:** 엔진 #8661 Approve, private-ex #5051 Approve (본문 없음) / #4356 리뷰 없음(빈 draft). JIRA DoD 의 sql TC 차이는 게시 안 함(P19)

> **TL;DR** (Non-blocking): 결함을 찾지 못했다. 자동 파라미터화된 수 리터럴을 실행마다 한 번 열 타입으로 바꾸고, 그 값은 query id 로 실행을 가리며, 실행 끝 final clear 에서 지워진다. 같은 clone 을 다른 세션이 같은 query id 로 집어도 지난 값을 읽지 않는다.

## Summary

- **변경 요약**: `expr_scan_pred_build ()` 가 `TYPE_POS_VALUE` 오른쪽도 바꿀 수 있는 쌍(`expr_pin_hostvar_safe ()`)이면 같은 타입 잎으로 만들고, `expr_pred_pin_hostvar ()` 가 실행마다 한 번 바인드 값을 변환한다(+237 -22).
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준: JIRA Acceptance Criteria(첨부 `design.md`·`test.md` 없음).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| `q < 24`·`disc between 0.03 and 0.07` 이 배치 잎으로 실행 | PR 표(400만 행 0.70 s -> 0.15 s), trace `twoexec` 의 `Prepare`·`Hit` | 충족 |
| 같은 꼴이 DOUBLE 리터럴 꼴과 같은 수준 | PR 표: `q < 24` 0.15 s, `q < 24.0e0` 0.15 s | 충족 |
| 타입 쌍(INTEGER·BIGINT·NUMERIC·문자열 × DOUBLE, 2^53, NULL 바인드)의 결과가 develop 과 같음 | PR Remarks, beyondykk9 (2^53+1, 긴 NUMERIC); 문자열 리터럴은 고정하지 않아 develop 경로 그대로 | 충족 |
| 변환 실패 값은 행 경로와 같은 오류 | 실패할 수 없는 쌍만 고정(`expr_pin_hostvar_safe ()`) | 충족 |
| DoD "sql TC" | 배치 경로는 `;plan detail` 에서만 보여 shell TC(private-ex #5051)로 둠 | 부분(형식 차이, 코멘트 안 함) |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 정수·NUMERIC 리터럴 꼴 14문장이 `batch: active` | #5051 `cbrd_27361` (`batch_agg`, `batch_serial`, `coverage.answer`) | 통과 |
| `cbrd_27215_expr_program` 의 `lc.d > ?` 가 `active` | #5051 `coverage.answer` 한 줄 | 통과 |
| fail-before | merge-base `de4bb116e5` optdebug 에서 두 디렉터리 NOK(로컬) | 통과 |

파일 검토: 바뀐 답안마다 짝이 되는 case 가 있다. `cbrd_27863.sh` 는 develop 의 #5063 과 내용이 같다(develop merge). #4356 은 빈 draft 다.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8661/tla/pin-hostvar/`
- 속성: C1 equivalence(행마다 그 실행의 바인드 값을 변환한 값과 비교, PR Purpose) TLC 통과 / C2 safety(다른 실행·세션의 값을 읽지 않음, PR Implementation) TLC 통과 / C3 safety(query id 가 있는 실행은 한 번만 변환, JIRA, ghost 카운터) TLC 통과 / C4 safety(고정한 변환은 실행 때 실패하지 않음) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음
- mutant: 5개 모두 위반 검출(merge-base, no-reset, stamp-ignored, no-prepare, unsafe-pair) / 살아남은 mutant: 없음. stamp 비교와 reset 은 각각 혼자서도 실행 사이를 지키므로 stamp-ignored 는 reset 도 함께 뺀다(MAP.md).
- 경계: 실행 2, scan open 2, 행 2, query id {0, 1, 2}, 값 {NULL, 1, 2}; scale 3·3·3, {0..3}.
- trace validation: 수용 4건(세 번 실행 batch 336, NUMERIC·BIGINT 172, 상관 부질의 334, UPDATE 행 경로 1606), 거부 3건. `7ef968e660` + TLATRACE, optdebug, SA.
- 반례: 없음
- `RESULT: OK` (17 cfgs, run `.git_ignored_dir/scratch/tla/pin-hostvar-20261124-135011-1707710`)

## Runtime Verification

- CI run 44732007561 (`7ef968e660`): build debug·release, sql, medium, shell(`tc/pr-8661` `833235c08`), sql_by_cci 통과.
- 로컬 fail-before (`just ctp shell _06_issues/_26_2h/cbrd_27361 _04_misc/_05_query_cache/cbrd_27215_expr_program`, `PR=8661`): merge-base `de4bb116e5` CI optdebug 타볼에서 두 case NOK.
- 계측 빌드 SA 실행: `d < 24`, `d < 10`, `d < 24` 가 4800 / 2000 / 4800 (2만 행), 상관 부질의 x = 1..3 이 각 200, `UPDATE ... WHERE d < 3` 뒤 `d < 5` 가 20행. 실행마다 `Conv` 1번, 상관 부질의는 바깥 3행에 `Conv` 1번이다.

## Existing Comments

| # | 코멘트 | 상태 |
|---|---|---|
| 1 | beyondykk9 (`expr_compile.c:3350`): `pred->compare` 가 assert 로만 지켜져 release 에서 NULL 이면 다음 줄에서 크래시, 오류 반환 방어 제안 | 작성자 답 없음. 빌드의 `pins` 판정이 `compare->conv[1] != NULL` 을 보장하고 debug 대조가 `compare` 를 비교해 닿지 않는다는 데 동의. 방어는 작성자 판단 |
