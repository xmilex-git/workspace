# PR #9032 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9032](https://github.com/CUBRID/cubrid/pull/9032)
**제목:** [CBRD-28530] A BIND_SENSITIVE prepared statement fails with 'Accessing deleted object' on its first execute after the table it reads is dropped and created again
**작성자:** soheejung-cs
**HEAD SHA:** `6b9ab96bfa` (develop merge-base `d5ae84f661`, 기능 커밋 `06679b3edb`)
**JIRA:** CBRD-28530 (Correct Error, Confirmed, 담당 soheejung) / 연관: CBRD-26959 (회귀 원인), CBRD-28205 (FK 조인 제거 PK 테이블 검사), CBRD-28311 (통계 신선도, 같은 결함 아님)
**TC PR:** CUBRID/cubrid-testcases#4832 (`tc/pr-9032` `76fe0e8c45`) / cubrid-testcases-private-ex#5562 (빈 draft, 변경 없음)
**리뷰 일시:** 2026-12-09
**리뷰 결정:** 엔진 PR Approve (게시 6257768084) / TC PR #4832 Approve (게시 6257768446) / #5562 리뷰 없음 (변경 없음)

> **TL;DR** (Non-blocking): 재계획 전 검사를 보관 트리(컴파일 때 보관한 parse tree)의 모든 spec 클래스로 넓혀, drop 후 재생성된 테이블을 가리키는 트리를 버리고 문장 텍스트를 다시 컴파일하게 했다. JIRA 재현은 기준 빌드에서 실패하고 head 에서 두 실행 모두 1, TC 는 기준 NOK / head OK 로 갈린다. 지적 사항 없음.

## Summary

- **변경 요약**: `pt_has_modified_fk_reduced_class ()` 를 `pt_has_modified_kept_class ()` 로 넓혀 `PT_SPEC` 의 `flat_entity_list` 도 CHN (클래스 객체의 캐시 일관성 번호) 비교 대상에 넣음
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

JIRA 에 `design.md` / `test.md` 첨부가 없어 Expected Result 한 줄과 본문의 원인 설명으로 판정한다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 재생성 뒤 두 실행 모두 1 (SA, `--no-auto-commit`) | 리뷰 SA 재현: 기준 `ERROR: Accessing deleted object 0\|204\|5.` 후 1, head 1 / 1 | 충족 |
| 원인: 재계획 전 보관 트리의 테이블 변경 검사 없음 (FK 제거 PK 테이블만 검사) | `compile.c` helper 가 `PT_SPEC` 도 `pt_check_modified_classes (..., true)` 로 검사, `do_replan_statement_internal ()` 이 MODIFIED 면 `ER_QPROC_INVALID_XASLNODE` | 충족 |

- 연관 이슈 중 같은 결함을 기술한 것은 없다. CBRD-28205 는 FK 제거 PK 테이블 한정의 선행 수정이고, 이 PR 이 같은 검사를 나머지 spec 으로 넓힌다.
- 판정: 승인.

## TC PRs

시나리오는 엔진 PR 본문의 검증 목록 (JIRA `test.md` 없음).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 이슈 꼴, 테이블 하나 drop·재생성 | #4832 Case 1 (서버 모드에서는 수정 전에도 통과, 결과 고정용) | 통과 |
| 조인의 두 번째 테이블 drop·재생성 | #4832 Case 2 (fail-before 판정 케이스) | 통과 |
| 뷰와 그 테이블 drop·재생성 | #4832 Case 3 | 통과 |
| UPDATE, 테이블 drop·재생성 | #4832 Case 4 | 통과 |
| 인덱스 drop, 컬럼 drop (ALTER) | #4832 Case 5 | 통과 |
| 스키마 변화 없는 롤백 뒤 실행 | TC 없음. 리뷰 SA 실행: 기준·head 모두 2000 / 9, head 는 재컴파일 0 회 | 해당 없음 (develop 도 같은 결과라 TC 로 가를 수 없음) |
| 한 트랜잭션 안의 drop·create 롤백 뒤 실행 | TC 없음. 리뷰 SA 실행: 기준·head 모두 2000 / 2000 / 9, head 는 재컴파일 1 회 | 해당 없음 (같은 이유) |

- #4832 파일: 케이스와 답안이 짝을 이루고, 헤더 주석에 `;` 없음 (`evaluate` 문자열 안의 `;` 는 답안에 그대로 찍혀 문제없음). 결과는 모두 집계 한 행이거나 `order by` 가 있다. 본문의 "수정 전 NOK (Case 2 -21019) / 수정 OK" 주장은 리뷰 실행과 같다.
- #5562: 변경 없는 draft, 리뷰 불필요.
- 판정: 승인.

## TLA+ Verification

해당 없음. 변경은 클라이언트(csql, CAS) 한 스레드가 자기 parse tree 를 걷는 컴파일 경로 (`src/parser/compile.c` helper, `src/compat/db_vdb.c` `do_replan_statement_internal ()`) 뿐이고, 스레드·트랜잭션이 공유하는 상태나 그 순서를 바꾸지 않는다.

## Runtime Verification

- CI 재사용: gha-ci run 48004232480 (엔진 `6b9ab96bfa`, optdebug), sql `tc_sha=76fe0e8c45` (#4832 head) pass, sql_by_cci / medium / build debug·release pass. shell 3 건 NOK (`bug_bts_14565` = CBRD-28653 flake, `cbrd_28483` = 엔진 수정 a8998548a1 이 merge-base 뒤에 들어간 skew, `cbrd_27239_roundtrip`) 은 P40 에 따라 판정 근거로 쓰지 않음.
- CI tarball (debug = optdebug): head `pr/6b9ab96bfa` libcubrid sha256 `48abb7ac...`, 기준 `develop/d5ae84f661` libcubrid sha256 `68663552...`.
- TC fail-before / pass-after: `just ctp sql _99_review_adhoc/cbrd_28530` (adhoc 트리, #4832 `76fe0e8c45` 의 케이스·답안), 기준 FAILED (Case 2 첫 실행 `Error:-21019`, 차이 4 줄), head PASSED.
- SA 프로브 (`csql -S --no-auto-commit`, 두 빌드), 재컴파일 횟수는 `pt_class_pre_fetch` / `pt_has_modified_kept_class` 반환값 uprobe 로 셈:
  - JIRA 재현: 기준 첫 실행 -48 오류, head 1 / 1.
  - 뷰 + 기본 테이블 인덱스 drop, 컬럼 drop, drop·재생성, 스키마 롤백: 기준은 재생성 뒤 첫 실행 `Accessing deleted object`, head 는 모든 실행 정답 (49, 59, 2000, 9, 1/7 x4), 재계획 전 검사 6 회 중 MODIFIED 3 회.
  - 스키마 롤백 뒤 뷰 문장 (unstamped 이름 노드 우려 확인): 기준·head 컴파일 횟수와 결과 같음, MODIFIED 0 회.
- 확인하지 않은 것: JDBC/CCI 드라이버 준비문 경로 (`db_execute_and_keep_statement_local ()` 의 재계획)는 돌리지 않았다. 코드상 CAS 는 pooled 문장의 `ER_QPROC_INVALID_XASLNODE` 를 `ER_HEAP_UNKNOWN_OBJECT` 와 같이 `CAS_ER_STMT_POOLING` 으로 돌려 드라이버가 다시 prepare 한다 (`cas_execute.c` `ux_execute`). develop 최신 (CBRD-28311 포함) 과 합친 빌드는 돌리지 않았다 (merge-tree 충돌 없음).
