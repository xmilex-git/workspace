# PR #5165 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5165](https://github.com/CUBRID/cubrid-testcases/pull/5165)
**제목:** [CBRD-27094] Revise testcase for cbrd_24843_1
**작성자:** kiho-um
**HEAD SHA:** `7b283601c9ef3e31f39fcaa8687fad67649da7ce` (커밋 2개: `3f5ba790ce` ORDER BY 추가, `7b283601c9` 헤더 블록과 evaluate 라벨. testcases develop merge-base `e159280d49`, develop보다 2커밋 뒤이고 그 둘은 `_23_1h`를 건드리지 않는다)
**JIRA:** CBRD-27094 (Sub-task, Test, 담당 soheejung) / 엔진 PR CUBRID/cubrid#7622 머지 완료, 이 TC의 행 순서를 바꾼 답지 갱신은 CUBRID/cubrid-testcases#3206
**TC PR:** 이 PR 자체 (TC 전용 수정)
**리뷰 일시:** 2026-12-17
**리뷰 결정:** TC PR #5165 Approve (본문만, 인라인 없음)

> **TL;DR** (Non-blocking): 조인 질의 12개에 `order by c.b`를 붙여 행 순서를 조인 플랜에서 떼어 냈고, 헤더 블록과 `evaluate` 라벨로 sql writing-rules의 New TC 규칙에 맞췄다. 답지는 develop 답지와 같은 행(12블록, 54행)을 블록마다 b 오름차순으로 내고, 플랜과 trace는 `SORT`/`ORDERBY` 줄과 들여쓰기 말고는 같다. 최신 develop `c05ce4ca03` optdebug, release `sql`과 optdebug `sql_by_cci`에서 통과한다. 지적 없음.

## Summary

- **변경 요약**: `cbrd_24843_1.sql`의 조인 질의 12개 끝에 `order by c.b`, 헤더를 `/** ... Coverage: */` 블록으로 바꾸고 Case 1~6에 `evaluate` 라벨, alter 줄 뒤 `/* null */` 주석 제거, 답지 재생성
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

엔진 코드 변경은 없다. 답지(`answer_h2`)를 develop 답지(`e159280d49`)와 기계적으로 비교했다: `SORT (order by)` 줄, `ORDERBY (...)` trace 줄, rewritten query 끝의 ` order by ?`를 지우고 SORT 아래 들여쓰기 2칸을 되돌린 뒤 `evaluate` 라벨 줄을 빼면 차이 88줄이 남고, 그 구성은 아래 표와 같다.

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 조인 결과 행 순서 | 조인 플랜이 내는 순서 (#3206에서 p 구동 -> c 구동으로 바뀌며 답지 재생성) | b 오름차순 고정. 블록별 행 집합은 정렬 후 차이 0줄, 54행 모두 같음 (차이 80줄은 전부 이 재배열) | 필요: 행 순서를 플랜에서 떼는 것이 PR 목적 |
| 플랜/trace | SORT 없음 | 질의마다 `SORT (order by)` + `ORDERBY (time: ?, sort: true, ...)`. 스캔, 조인 순서, `MEMOIZE`, Case 4의 FK 조인 제거 rewritten query는 같음 | 필요: ORDER BY의 결과. `c.b`는 인덱스가 없어 정렬 회피 경로가 없다 |
| 답지 블록 구분 | alter 세 문장이 한 블록(`0 0 0`): `alter ... int; /* null */` 줄이 `;`로 끝나지 않아 CTP가 이어 붙였다 | alter마다 블록 하나 (구분선 2줄) | 규칙 반영 (writing-rules "Statements and comments") |
| `evaluate` 라벨 | 없음 | Case 1~6 라벨 블록 (구분선 6줄) | 규칙 반영 ("Changing an existing TC": 바꾸는 TC는 New TC 규칙에 맞춘다, CUBRIDQA-1692) |

FK 조인 제거(`qo_reduce_joined_tbls_ref_by_fk`, 부모 테이블의 PK를 자식 FK가 전부 참조할 때 부모 테이블을 조인에서 빼는 rewrite)는 develop `query_rewrite_select.c` 2886~4460행 어디서도 `order_by`를 읽지 않고 FROM과 WHERE만 본다. 그래서 `c.b`만 참조하는 ORDER BY는 이 TC가 검사하는 제거 판단을 바꾸지 않는다.

## TC PRs

기준: 이 PR은 엔진 변경 없이 기존 TC의 비결정 출력만 고친다. 시나리오는 CBRD-24843 TC의 Case 1~6이고, 각 Case가 수정 후에도 같은 판정(부모 테이블 유지/제거)을 답지에 남기는지 본다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Case 1, 2, 3, 5, 6: 부분/혼합 조인 조건이면 t_parent 유지 | 답지의 rewritten query가 `[dba.t_parent] p`를 유지, 플랜에 `NESTED LOOPS` + p 스캔 (develop 답지와 같음) | 충족 |
| Case 4: 두 키 컬럼이 다 맞으면 t_parent 제거 | rewritten query `from [dba.t_child] c where c.p_a is not null and c.p_b is not null order by ?`, 플랜 `TABLE SCAN (c)` 하나 | 충족 |
| 행 순서가 플랜에 매이지 않음 | `c.b` 9개 값이 모두 다름 (-1, -2, -3, -10, -20, -30, -100, -200, -300). 답지 12블록 모두 b 오름차순 확인 | 충족 |

- 헤더(1~18행)에 줄 끝 `;`, `'`, `?`, `--` 없음. `holdcas`/`autocommit`/`server-message` 없음. `;` 뒤 주석 없음. 파일 둘 다 ASCII, CR 0, BOM 없음.
- `evaluate 'Case 1..6'` 연속, 라벨 문구가 `Coverage:` 줄과 같다. trace 질의 12개 모두 `/*+ recompile */`, 끝에 `set trace off`와 테이블 정리.
- 34~35행 주석("the scan and join plan of the query stays as without the sort")은 위 기계 비교와 맞는다.
- 두 커밋 메시지가 답지가 왜 어떻게 바뀌는지 영어로 적었고, 둘째 커밋은 답지에서 지운 줄이 없다고 밝힌다 (numstat `3f5ba790ce..7b283601c9` +26/-0과 같음).
- `.answer_cci` 불필요: `sql_by_cci`가 `.answer`로 OK. 라벨 블록이 CCI에서 빈 줄로 나오는 것은 CBRD-25636(Won't Fix)이며 비교에 걸리지 않았다.

판정: Approve.

## TLA+ Verification

해당 없음: TC 저장소의 `.sql`/`.answer` 두 파일만 바꾸며 엔진 코드 변경이 없다.

## Runtime Verification

| 실행 | 빌드 | 테스트케이스 ref | 결과 |
|---|---|---|---|
| `just ctp sql _13_issues/_23_1h` | develop `c05ce4ca03` optdebug CI 타르볼 (11.5.0.3528, gha-ci run 49970672257, `libcubrid.so.11.5` `c0711f08cf05...`) | `pull/5165/head` = `7b283601c9` | 29/29 OK, `cbrd_24843_1` ok 157ms, core 0 (`sql-20261217T045906Z-2428504`) |
| 같음 | develop `c05ce4ca03` release CI 타르볼 (`acd934f36b86...`) | `7b283601c9` | 29/29 OK, `cbrd_24843_1` ok 158ms, core 0 (`sql-20261217T045913Z-2429113`) |
| `just ctp sql_by_cci _13_issues/_23_1h` | develop `c05ce4ca03` optdebug | `7b283601c9` | Fail 0 / Success 29, `cbrd_24843_1` Test Result: OK, core 0 (`sql_by_cci-20261217T045917Z-2429640`) |

- `c05ce4ca03`은 optdebug와 release 타르볼이 둘 다 있는 최신 develop이고, FK 조인 제거 쪽을 바꾼 `f3ee73ef57` (CBRD-28661)을 포함한다. 작성자 검증 빌드는 11.5.0.3478-b6b1a0b이다.
- 작성자 검증(`sql` 2회, `sql_by_cci` 1회)은 첫 커밋 기준이고, 위 세 실행이 둘째 커밋까지 포함한 head를 덮는다.
