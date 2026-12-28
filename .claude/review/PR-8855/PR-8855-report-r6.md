# PR #8855 코드 리뷰 보고서 (라운드 6, 증분 119ee54aa8)

**PR:** [CUBRID/cubrid#8855](https://github.com/CUBRID/cubrid/pull/8855)
**제목:** [CBRD-28449] Keep the comparison type and collation when an equality with a constant fixes a column or expression
**작성자:** HyunukLee
**HEAD SHA:** `119ee54aa8` (라운드 5 `c151de6791` + develop merge 2개 `e82fd8a454`/`5a66b3b7a1` + 1커밋), develop merge-base `2a67606f21`
**TC PR:** CUBRID/cubrid-testcases#4594 (`fbde5e5ec8`, 라운드 5 `a7c331eb45` + develop merge + 2커밋: `.answer_cci` 삭제, Case 28) / cubrid-testcases-private-ex#5302 (draft, 변경 파일 0)
**리뷰 일시:** 2026-12-14
**계기:** 작성자 답글 4907461314 (라운드 5 인라인 4882012925 를 119ee54aa 에서 고쳤다고 알림)
**리뷰 결정:** 게시 완료 — reply 4907568851 (스레드 4882012925), engine APPROVE 6323786901 @ 119ee54aa8, TC #4594 APPROVE 6323786994 @ fbde5e5ec8

> **TL;DR** (Non-blocking 없음): 라운드 5 인라인이 고쳐졌습니다. ci 콜레이션 CHAR 컬럼 = 바인드의 ORDER BY 생략과 같은 타입 컬럼 전파가 develop과 같고, 결과가 틀린 경우는 찾지 못했습니다.

## Summary

- **변경 요약**: `eq_only` 진입 조건에서 `|| pad_domain != NULL` 제거. `eq_only` 이고 CHAR 컬럼 = 사용자 바인드이면 바인드를 복사해 `host_var.index = pad_user`, `pads_to = pad_domain`(컬럼 CHAR(n)으로 패딩해 읽는 파생 위치)을 달고, 그 복사본을 `qo_reduce_same_type_equalities ()` 와 select list 상수 표시(`pt_lambda_with_arg (..., dont_replace=true)`)에 넘김. 원래 등식은 accumulator 로 그대로 남음
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

- 코드 확인: `pad_domain`/`pad_user` 는 항마다 2848-2849 에서 초기화되어 이전 항 값이 남지 않음. 새 복사본의 OOM 경로는 등식이 이미 accumulator 에 들어간 뒤라 `continue` 해도 항을 잃지 않음. `pt_lambda_node ()` 는 치환·`constant_value` 마다 `parser_copy_tree` 로 복사하므로 복사본 하나를 여러 항이 공유하지 않음.
- 파생 테이블: select list `constant_value` 가 이제 패딩된 바인드를 가지므로 바깥 질의의 파생 컬럼 경로(2992-3046)가 새로 탐. 그 경로도 `qo_can_substitute_compare_const ()` 거짓이면 같은 타입 등호에만 들어가며, B1/B6/B10 (바깥 `hex()` 항)은 develop 0행(오답) -> 이 PR 정답.
- 지적하지 않는 관찰: bin CHAR 컬럼과 ci 컬럼의 조인(`j.cb = m.c4`, A8/B3)은 develop이 `cast(j.cb ...) = ?` 로 치환하고 이 PR은 조인 항으로 남김. 결과 12행 같음. 라운드 5 head(`c151de6791`)부터 같은 플랜이고 본문 Remarks 의 "같은 타입 컬럼 조인 전파는 유지" 범위 밖. 이번 증분과 무관.

## JIRA -> Engine PR

라운드 3/5 표의 Q1~Q9 행은 그대로. 이번 증분은 JIRA 항목을 바꾸지 않음.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| ci CHAR + 바인드 ORDER BY 생략 (단일, 파생, 부질의 LIMIT), `c8 = c4` -> `c8 = ?` | #4594 Case 28 (st9~st12). 라운드 5 head 빌드에서 Case 28 만 답안과 60줄 다름(4문장 모두 `temp(order by)`), 이 PR head 는 gha-ci 49188603959 sql ok, sql_by_cci failed.list 에 없음 | 통과 |
| `.answer_cci` 삭제 (CUBRIDQA-1704) | gha-ci 49188603959 sql_by_cci 에서 cbrd_28449 실패 없음 | 통과 |

- 헤더 주석·evaluate 문자열에 `;` 없음. private-ex #5302 는 변경 파일 0, 리뷰 없음.

## TLA+ Verification

해당 없음 (파서 재작성 단계, 스레드 공유 상태 없음).

## Runtime Verification

빌드: gha-ci optdebug tarball — head `119ee54aa8` (run 49188603959, libcubrid sha256 `e24a130cd20f…`), develop merge-base `2a67606f21` (run 49185599326, `8e7356a69cee…`), 라운드 5 head `c151de6791` (run 48559788013, `27a2318cb971…`). 스크립트·출력 `.git_ignored_dir/scratch/pr8855/r6/`, 증거 사본 `r6-evidence/`.

| 묶음 | 내용 | 결과 |
|---|---|---|
| A1~A20, U1/U2 (SA) | ci CHAR(4) `c4 = ?` + ORDER BY, `c4b = c4`, `c8 = c4`, bin CHAR `cb = c4`, VARCHAR `vc = c4`, `hex(c4)`, 조인, LEFT JOIN ON/WHERE, 값 7개(`'ABC'`, `'abc  '`, `'abcd'`, `'abcde'`, NULL, 12, `'xyz'`)를 한 prepare 로, NCHAR, iso88591_en_ci, GROUP BY, select list 식, 바인드 2개, 파생, IN 부질의, CONNECT BY PRIOR, UPDATE/DELETE | head vs develop 9줄 차이: A6 `c4 = ? and hex(c4) = hex('ABC ')` develop 0행 -> head 1행(정답), A8 플랜(위 관찰). 나머지 결과·플랜 같음. 모든 결과를 데이터로 손 계산해 정답 확인 |
| 같은 묶음, head vs 라운드 5 head | | ORDER BY 생략 5곳(A1, A11, A12 NCHAR, A13, A17) 복귀, 조인 전파 3곳(A7, A10, A18) 복귀, GROUP BY 는 라운드 5 head 만 skip(head 와 develop 은 sort) |
| B1~B10 (SA) | 파생 테이블·CTE·UNION·뷰 + 바깥 `hex()`·조인 | B1/B6/B10 develop 0행(오답) -> head 정답, B3 플랜(위 관찰), 나머지 같음 |
| A 묶음 CS (`r6cs@localhost`, 포트 1706 claim 후 release) | head optdebug 서버 | SA 출력과 차이 0줄, 서버 err 로그 ERROR/assert 0 |
| 메모리 체크 | head install `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`, SA | 일반 실행과 차이 0줄, abort 없음 |
| CTP fail-before | `just ctp sql _13_issues/_26_2h/cases/cbrd_28449.sql` 라운드 5 head 빌드, tc/pr-8855 `fbde5e5ec8`, run `sql-20261214T015917Z-466203` | NOK, 답안과 60줄 다름, 모두 Case 28(답안 1185행 이후) |

- 비교 짝(`c4 || '' = ?`)은 CHAR 패딩 공백 때문에 같은 질의가 아니어서(0행) 판정에 쓰지 않음. 정답은 5행 데이터로 손 계산.
- 확인하지 않음: JDBC/CCI 드라이버 경유 실행(작성자 16건 보고), 릴리스 빌드.

## Existing Comments

- 작성자 답글 4907461314: 라운드 5 인라인 반영. 위 런타임으로 확인, 답글로 알림.
- 라운드 4 답글 4837447808 (`i = '1.5'`): 작성자 답 없음, 다시 올리지 않음.
