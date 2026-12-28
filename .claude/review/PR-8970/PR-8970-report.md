# PR #8970 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8970](https://github.com/CUBRID/cubrid/pull/8970)
**제목:** [CBRD-28637] Leave a value out of the plan cache key only when its string is long, so a long folded expression no longer keeps the statement from being prepared
**작성자:** soheejung-cs
**HEAD SHA:** `3c37a5287e` (develop merge-base `46a1e782fb`, 최신 develop `7cd16b3706`)
**JIRA:** CBRD-28637 (Correct Error, Confirmed, 담당 soheejung) / 연관: CBRD-28426 (Regress), CBRD-28019 (Relates)
**TC PR:** CUBRID/cubrid-testcases#4748 (`tc/pr-8970` `247cc16e3b`) / CUBRID/cubrid-testcases-private-ex#5477 (빈 draft, 변경 파일 0)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** 엔진 PR #8970 Approve (Non-blocking 인라인 1) / TC PR #4748 Request changes (인라인 1) / private-ex#5477 리뷰 없음 — 게시는 확인 요청 후

> **TL;DR** (Blocking): 엔진 변경은 맞고, 막는 것은 TC #4748 입니다. 키에서 값을 빼는 조건에 AND 하나를 더해 develop 보다 빠지는 값이 늘지 않고, 새로 준비되는 문장은 접힌 식 텍스트를 키에 그대로 담습니다. 이 PR 이후 `cbrd_28019` Case 1~5·20·31 이 준비 경로를 타서, CBRD-28019 결함(JDBC `-10012`)이 다시 생겨도 이 케이스들은 통과합니다.

## Summary

- **변경 요약**: `pt_print_value ()` 가 CHAR/BIT, VARCHAR/VARBIT 값을 텍스트로 찍을 때, 텍스트 256자 이상에 더해 데이터(`data_value.str->length`)도 256 이상일 때만 키에서 뺀다
- **주요 이슈**: TC `cbrd_28019` 가 CBRD-28019 결함 경로 커버리지를 잃음(측정); 주석과 PR Remarks 의 리터럴 부수 변화 설명이 측정과 다름
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. (TC #4748) `sql/_13_issues/_26_2h/cases/cbrd_28019.sql:88-96` — Case 1~5·20·31 이 이 PR 이후 CBRD-28019 결함을 잡지 못합니다.
   - CBRD-28019 는 준비되지 않은 집합 연산이 실행 때 값으로 다시 타입 검사되며 값으로 접히던 결함입니다(JDBC `-10012 No more data`). 이 케이스들은 접힌 CASE 텍스트가 256자를 넘어 그 경로를 탔고, 이 PR 은 그 텍스트를 키에 찍어 문장을 준비시킵니다.
   - CBRD-28019 직전 `85d4b5876a` + 이 PR diff 로 만든 debug 빌드: TC PR 의 `cbrd_28019` 는 Case 6 이후에서만 어긋나고 Case 1~5·20·31 은 답지와 같습니다(결함을 놓침). JDBC plandump 에 Case 1 꼴 키(1095자)가 올라가 준비된 것을 확인했습니다.
   - 둘째 갈래를 256바이트 리터럴로 바꾼 변형(`when t.c0 then 'y...'`, 12곳)은 데이터가 길어 계속 준비되지 않습니다. 같은 빌드에서 Case 1·3·5·20·31 이 `-10012` 로 어긋나고, head 빌드에서는 지금 답지 그대로 OK 입니다.
   - 88행 주석 "ambiguous in type, so the statement is typed again at each execution" 와 헤더 7~10행도 이 PR 이후 사실과 다릅니다.

### Non-blocking (should consider)

2. (엔진) `src/parser/parse_tree_cl.c:17899`, `:17983` 주석과 PR Remarks 의 리터럴 설명이 측정과 다릅니다.
   - 문자열 리터럴의 `info.value.text` 는 따옴표를 포함한 텍스트(`pt_print_quoted_value_text ()`)라 바이트 수보다 2자 이상 깁니다. 254~255바이트 리터럴은 develop 에서 빠지고 이 PR 에서 찍힙니다. 주석의 "judged as before" 와 다릅니다.
   - 비트열 리터럴의 `data_value.str` 은 16진 숫자 문자열(`csql_grammar.y` `HEX_STRING`)이라 `r1->length` 는 자리 수입니다. Remarks 의 "`X'...'` 16진 128바이트 이상 256바이트 미만" 은 바뀌지 않고 253~255자리만 바뀝니다.
   - CS debug plandump: `'y'*254`, `X'C'*254` 는 head 에만 캐시 항목이 생기고, `X'AB'*150`(300자리) 은 두 빌드 모두 없습니다. 결과 행은 같습니다.

## JIRA -> Engine PR

JIRA 첨부(design.md, test.md)는 없습니다. Expected Result 한 줄로 판정합니다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 갈래 수와 상관없이 같은 결과 | head: 갈래 셋·둘·하나 모두 -181 (SA, CS csql, JDBC, CTP sql/sql_by_cci) | 충족 |

- CBRD-28426 (Regress): 사전 계산 순서는 그대로입니다. 12-05 JIRA 댓글 4780401 결정과 같습니다. 이 PR 이 해결하는 대상이 아닙니다.
- CBRD-28019 (Relates): 같은 결함이 아닙니다. 그 TC 의 커버리지는 Finding 1.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 갈래 셋·둘·하나가 같은 결과 | `cbrd_28637` (#4748): merge-base NOK(Case 1 0행), head OK | 통과 |
| `cbrd_28019` 답지 유지 | #4748 cases 변경, head OK (CI sql/sql_by_cci, 로컬) | 통과 |
| `cbrd_28019` 가 CBRD-28019 결함을 계속 잡음 | 직전 빌드 + 이 PR 에서 Case 1~5·20·31 통과 | 미충족 (Finding 1) |

- 헤더 주석에 `;` 없음. 새 케이스 `cbrd_28637` 은 답지가 있음. private-ex#5477 은 변경이 없어 별도 리뷰 없음.
- 판정: #4748 Request changes.

## TLA+ Verification

해당 없음: diff 는 `src/parser/parse_tree_cl.c` 의 `pt_print_value ()` 조건 두 곳(클라이언트 파서 출력, `{sa,cs}`)뿐이고, 스레드나 트랜잭션이 공유하는 상태를 건드리지 않습니다.

## Runtime Verification

- CI gha-ci run 47749444894 (head `3c37a5287e`, debug 슬롯 = optdebug, `tc/pr-8970` `247cc16e3b`): sql `cbrd_28637`, `cbrd_28019` ok; sql_by_cci 두 케이스 ok; medium pass. sql NOK `cbrd_28239` 는 해시 조인 trace 형식 답지 차이로, 아래 로컬 base/develop 에서도 NOK.
- 로컬 `just ctp sql _13_issues/_26_2h` (220케이스, `PR=8970` -> `tc/pr-8970` `247cc16e3b`), CI optdebug tarball:
  - base `46a1e782fb` (libcubrid `6a177961`): NOK `cbrd_28637`(Case 1 0행, 3줄 차이), `cbrd_28239`.
  - head `3c37a5287e` (libcubrid `b411d171`): NOK `cbrd_28239` 만.
  - 최신 develop `7cd16b3706` (libcubrid `b6f481ab`): NOK `cbrd_28637`, `cbrd_28239`; `cbrd_28019` OK (drift 영향 없음).
- base/head probe (SA csql, CS csql + plandump, JDBC + plandump): 결과 차이는 갈래 셋 꼴 0행 -> -181 하나. 긴 접힌 문자열 값(상수 'A'/'B', 호스트 변수 바인드, WHERE 자동 매개변수화)은 두 빌드 결과가 같고, 'A'/'B' 꼴은 head 에서 키 두 개로 따로 캐시됨.
- CBRD-28019 커버리지: 직전 `85d4b5876a` CI optdebug (`e0f1f28c`) 와 `85d4b5876a` + #8970 diff 로컬 optdebug (`653097c9`). JDBC: Case 1 꼴은 직전 `-10012`, 직전+PR 0행; 변형은 둘 다 `-10012`. adhoc CTP(`_99_review_adhoc/cbrd_28019v`, `--testcases-as-is`): head PASSED, 직전+PR 은 Case 1·3·5·20·31 포함 NOK.
- 증거: `.claude/review/PR-8970/evidence/`.
