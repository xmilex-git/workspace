# PR #5147 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5147](https://github.com/CUBRID/cubrid-testcases/pull/5147)
**제목:** [CBRD-27589] Revise testcase for cbrd_27589: take the quotes out of the header block
**작성자:** ssihil
**HEAD SHA:** `34db175c846f2cd1eca247712c5ea28a7cb2f6e4` (base `develop`, 변경 파일 1개, +1/-1)
**JIRA:** CBRD-27589 (Correct Error, Resolved) / 엔진 PR CUBRID/cubrid#8135 (2026-10-13 머지, `e459b59d4`)
**TC PR:** 이 PR 자체 (기존 TC PR CUBRID/cubrid-testcases#3695 의 후속 수정)
**리뷰 일시:** 2026-12-16
**리뷰 결정:** TC PR #5147: Approve

> **TL;DR** (Non-blocking): 헤더 블록의 `ESCAPE '_', '%'` 를 `ESCAPE _, ESCAPE %` 로 바꿔 블록 주석 안 `'` 금지 규칙을 맞춘다. 실행 문장과 답지는 그대로이고, 최신 develop optdebug 에서 sql, sql_by_cci 둘 다 통과한다.

## Summary

- **변경 요약**: `cbrd_27589.sql` 헤더 11행의 따옴표 제거. 문장과 답지는 바뀌지 않음.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

없음. diff 는 `/** ... */` 헤더 블록 한 줄뿐이다. CTP 는 블록 주석을 첫 문장(`drop table if exists t_bin`)과 함께 보내지만 답지에는 찍히지 않으므로 답지가 바뀌지 않는다.

## TC PRs

기준: 시나리오는 JIRA `test.md` T1~T7. 케이스 본문이 바뀌지 않아 기존 TC PR #3695 의 대응이 그대로 유효하다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1, T2 (이슈 재현, ESCAPE `_` 끝 escape) | Case 1 | 충족 |
| T3 | Case 2 | 충족 |
| T4 | Case 3 | 충족 |
| T5 | Case 4 | 충족 |
| T6 | Case 7 | 충족 |
| T7 | Case 8 | 충족 |

파일 검토:
- 헤더 1~26행에 `'`, `?`, `;`, `--` 가 하나도 없다 (`/usr/bin/grep -nE "['?;]"` 결과 0건). writing-rules "End no line of a `/* */` block comment ... write no `'` and no `?` inside it" 을 충족한다.
- 새 표기 `ESCAPE _`, `ESCAPE %` 는 같은 헤더의 Coverage 줄(Case 1, Case 4)과 같은 표기다.
- "leave a TC that you have no other reason to change as it is" 규칙: JIRA 의 HOIL KWON 코멘트(2026-11-25)가 이 줄을 "표준권고(hard)" 로 짚었으므로 다른 이유가 있는 변경이다. 본문 개요에도 그 이유가 적혀 있다.
- 본문의 검증 표(3478 release sql / sql_by_cci, debug sql 통과, 2660 수정 전 debug Case 1 서버 중단)는 아래 실행과 어긋나지 않는다.

판정: 승인.

## TLA+ Verification

해당 없음. TC 헤더 주석 한 줄만 바꾸는 PR 이며 엔진 코드 변경이 없다.

## Runtime Verification

- 빌드: develop `5ec2446b1c` CI tarball, optdebug (`build_mode=optdebug`, 11.5.0.3515-5ec2446), `libcubrid.so` sha256 `8975eb464bcf…f2347`.
- 테스트케이스: PR head `34db175c84` 의 `cbrd_27589.sql` 과 `cbrd_27589.answer` 를 adhoc 트리 `_99_review_adhoc/cbrd_27589` 에 복사, `--testcases-as-is`.
- `just ctp sql`: PASSED 1/1 (`/home/cubrid/ctp-run-out/workspace/sql-20261216T112640Z-2946277`).
- `just ctp sql_by_cci`: PASSED 1/1 (`/home/cubrid/ctp-run-out/workspace/sql_by_cci-20261216T112856Z-3026000`).
- 수정 전 빌드 실행은 생략: 케이스 본문이 바뀌지 않아 fail-before 는 기존 TC PR #3695 와 JIRA QA 코멘트(a9940d67a NOK, Case 1 assert)가 이미 보였다.
