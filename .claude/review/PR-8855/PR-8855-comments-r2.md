# PR 8855 post-ready comments (round 2)

## CUBRID/cubrid#8855 (engine)

- review event: REQUEST_CHANGES
- commit_id: ae6d98d4d9db4016ce78776fb717162cda4f5d5e

### top-level

이전 리뷰의 FLOAT/DOUBLE 열 경우를 다시 확인했습니다. JIRA Repro Q1~Q8을 develop merge-base(9f39f237d)와 이 PR 빌드(ae6d98d4d, optdebug, CS 모드)에서 돌리면 develop은 8개 모두 틀리고, 이 PR은 8개 모두 Expected Result대로 나옵니다. FLOAT, DOUBLE, MONETARY 열의 IN, 파생 테이블, 뷰, 조인 전파, UPDATE와 DELETE도 같고, release 빌드에서도 같습니다.

다만 CAST 치환이 develop이 하던 최적화 둘을 끕니다. 다른 타입 상수와 비교한 부모 PK의 FK 조인 제거(아래 인라인)와, 다른 타입 바인드나 CAST 상수와 비교한 열의 ORDER BY 생략(jongmin-won 님 코멘트에 답글로 남겼습니다)입니다. CI의 sql, sql_by_cci에서 cbrd_24843_2, cbrd_26353이 이 두 가지 때문에 NOK이고, 최근 다른 PR과 develop run 40개에는 없는 실패입니다. jongmin-won 님이 남긴 `x = 5e0 and x = 6e0` 전체 스캔도 같은 빌드에서 재현됩니다.

### src/optimizer/rewriter/query_rewrite_term.c:2598 (RIGHT)

`qo_check_fk_ref_pk_in_child_spec ()` 는 부모 조건 `p.a = 7.0` 의 상수와, 치환으로 생긴 자식 조건 `c.p_a = <상수>` 의 상수를 출력 문자열로 맞춰서 부모 테이블을 지웁니다. 여기서 자식 쪽에 `cast(?:0 as integer)` 가 들어가면 문자열이 달라 조인이 남고, `p.a = cast(7 as numeric(1,0))` 은 치환이 막혀 자식 조건이 생기지 않습니다.
```sql
select c.* from t_child c, t_parent p where c.p_a = p.a and c.p_b = p.b and p.a = 7.0;
-- develop: INDEX SCAN (c.fk_t_child_p_a_p_b) 하나 / 이 PR: NESTED LOOPS (t_parent, t_child), 결과 행은 같음
```
부모 1천 행, 자식 10만 행(일치 1만)에서 release 빌드 instructions:u가 질의당 develop 2.7M, 이 PR 28.6M이고, CI cbrd_24843_2 case 7도 이 차이로 NOK입니다. 값이 그대로인 경우(7.0, cast(7 as numeric(1,0)))는 develop처럼 조인을 지우도록 유지해야 하는 것으로 보입니다. CAST를 벗겨서 맞추면 `p.a = 7.5` 에서 자식 쪽이 8이 되어 틀리니, 값이 그대로인지 보는 조건이 함께 필요합니다.

### reply to jongmin-won thread (comment 4781796617, query_rewrite_term.c:1959)

같은 빌드(ae6d98d4d, optdebug, CS 모드)에서 재현됩니다. CI의 cbrd_26353 NOK도 같은 원인으로, NUMERIC(15,0) 열의 `n = cast(999999999999998 as double) order by n` 에 SORT가 붙었습니다. NUMERIC(10,2) 열에 INT를 바인드한 `n = ? order by n` 도 develop은 정렬을 생략하고 이 PR은 정렬합니다. 10만 행에서 release 빌드 instructions:u는 develop 12.29G, 이 PR 13.77G(10회 합)입니다. `qo_is_exact_compare_const ()` 가 참이면 치환과 따로 정렬 생략을 유지하자는 제안에 동의합니다.

## CUBRID/cubrid-testcases#4594 (TC)

- review event: COMMENT
- commit_id: 78fd24a190c386161ec952082ffac075ef65473d
- 인라인 없음. 지난 NIT(머리 주석 `;`)는 반영됨.

### top-level

FLOAT, DOUBLE 열 케이스(Case 11~16)가 들어간 것을 확인했습니다. develop merge-base 빌드(9f39f237d, optdebug)에서 cbrd_28449는 답안과 204줄이 다르고, 엔진 PR CI에서는 통과합니다. 엔진 PR에 남긴 두 건(FK 조인 제거, 열 ORDER BY 생략)이 고쳐지면 Case 7과 1002 답안 6곳 중 4곳(`cast(2 as double)` 3곳, DOUBLE 테이블의 `cast(2 as float)`)이 다시 바뀌고, 지금 CI에서 NOK인 cbrd_26353, cbrd_24843_2는 답안을 고치지 않고 통과해야 합니다. 그때 `p.a = 7.0` 처럼 부모 PK를 다른 타입 상수와 비교하는 FK 조인 제거 케이스도 이 TC에 넣어 두면 어떨까요?

## cubrid-testcases-private-ex#5302

리뷰 없음 (develop 대비 변경 파일 0).
