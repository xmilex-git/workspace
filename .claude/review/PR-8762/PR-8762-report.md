# PR Review: CUBRID/cubrid#8762 (`[CBRD-28221] Keep the type of CAST(NULL AS type)`)

## Summary

- **PR:** [CUBRID/cubrid#8762](https://github.com/CUBRID/cubrid/pull/8762) (`2f83ed7e49c2`, `src/parser/type_checking.c` `+47 / -7`, 작성자 `shparkcubrid`)
- **연관 이슈 / TC PR:** [CBRD-28221](http://jira.cubrid.org/browse/CBRD-28221) (`CBRD-27668` 확장, `CBRD-28220` 검증 중 발견), [cubrid-testcases#4484](https://github.com/CUBRID/cubrid-testcases/pull/4484), [cubrid-testcases-private-ex#5176](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5176) (빈 draft)
- **리뷰 결정:** 엔진 PR #8762 Approve / TC PR #4484 Request changes (엔진 핵심 수정·메모리 안전성·TLA+ 26/26 모두 양호하나, `#4484` 답지 누락 2건으로 CI가 실패하고 `<=>` Remarks 정정이 필요함)

`CAST(NULL AS <type>)`가 상수 접기(constant folding: 실행 전 상수 식을 값으로 치환하는 단계)에서 타입 없는 `NULL` 값(`PT_VALUE`)으로 바뀌어 뷰 컬럼 타입·CTAS·`ORDER BY`가 깨지던 문제를 수정했다. 값 피연산자와 동일하게 `PT_EXPR_INFO_CAST_SHOULD_FOLD` 플래그가 없는 사용자 `CAST(NULL AS T)`를 식(`PT_EXPR`) 그대로 남기고, 논리 조건식(`pt_is_null_fold_operand`)과 `UUID` NULL 인자 검사(`pt_is_null_or_cast_of_null`)는 중첩 `CAST`까지 동일하게 판정한다.

## Findings

### [Major] TC PR #4484 답지 누락 2건으로 `test_sql` 및 `test_sql_by_cci` 실패

- **위치:** `sql/_36_guava/cbrd_27510/answers/05_common_value_constants.answer_cci` (L242), `sql/_13_issues/_26_2h/answers/cbrd_27732_merge.answer` (L291)
- **증상 및 원인:** `#4484`에서 `05_common_value_constants.answer`는 갱신했지만 `.answer_cci`를 누락해 `test_sql_by_cci`가 실패한다(`integer` 기대 vs `character varying (1073741823)`). 또한 `cbrd_27732_merge.sql` 83행은 대문자 `cast(NULL as varchar(20))`를 사용해 PR 본문의 소문자 `cast(null` 검색에서 빠졌으며, `show trace`의 `rewritten query`가 `then null`에서 `then cast(null as varchar(?))`로 바뀌어 `test_sql`과 `test_sql_by_cci` 모두 실패한다(결과 행과 실행 계획은 동일).
- **권장 조치:** `#4484`에서 `05_common_value_constants.answer_cci`를 갱신하고, `cbrd_27732_merge.answer`(및 `.answer_cci`) 갱신 여부를 결정해 함께 반영한다. CI shard 09 `cbrd_28232.sql` 크래시와 후속 연쇄 실패(`cbrd_28246`, `partition_table/cbrd_25519` 등 및 `cbrd_28221.sql` CCI 실패)는 PR 분기점 `2de1681185df`가 `#8743`(`48bf2ea18462`) 직전이어서 발생한 기준선 차이(base-TC skew: 엔진 PR과 TC 브랜치가 다른 기준 커밋에서 분기해 생기는 불일치)다.

### [Minor] `CAST(NULL AS T) <=> 상수` 및 `z + 1 = 2` 미접기와 PR Remarks 불일치

- **위치:** `src/parser/type_checking.c:17984-17988` (`2f83ed7e49c2` 기준 `pt_evaluate_db_value_expr`의 `PT_NULLSAFE_EQ`), `src/parser/type_checking.c:6174-6182` (`pt_is_null_fold_operand`)
- **원인:** PR 본문 Remarks 표는 `<=>`와 뷰 placeholder 컬럼의 `결과·플랜`이 `develop`과 동일하다고 적었으나, `CAST(NULL AS INT)`가 `PT_EXPR`로 유지되면서 `PT_NULLSAFE_EQ`의 `o1->node_type != PT_VALUE || o2->node_type != PT_VALUE` 검사에 걸려 즉시 `return 0`으로 반환된다. 그 결과 `WHERE CAST(NULL AS INT) <=> 1`, `<=> NULL`, `<=> CAST(NULL AS INT)` 및 뷰 `WHERE z <=> 1`이 0-스캔 상수 접기에서 `TABLE SCAN`/`INDEX SCAN`(`readrows: 3` / `readkeys: 30`)으로 바뀐다(결과 행은 동일). 뷰 placeholder 산술식 `WHERE z + 1 = 2`도 `z + 1`의 타입이 `PT_TYPE_INTEGER`여서 `expr->type_enum == PT_TYPE_LOGICAL` 조건에 걸려 미접기된다.
- **권장 조치:** `PT_NULLSAFE_EQ` 상수 평가에서 `pt_is_null_or_cast_of_null` 피연산자를 `NULL`로 취급할지 결정하거나, 의도된 동작이면 PR 본문 Remarks 표의 `<=>` 항목(`cast(null as int) <=> 상수` 플랜 변화)을 정정한다.

### [NIT] `src/parser/type_checking.c:199-200` 정적 함수 전방 선언 순서

- `pt_is_null_or_cast_of_null`과 `pt_is_null_fold_operand`의 전방 선언이 `does_op_specially_treat_null_arg`(L198) 뒤에 있으나, 실제 정의는 L6154·L6174로 `does_op_specially_treat_null_arg`(L6185) 앞에 있다.

## JIRA -> Engine PR

- `CBRD-28221`(`CBRD-28220` 검증 중 발견, `CBRD-27668` `ADR-0030` 후속)의 모든 요구 시나리오(뷰 컬럼 타입 및 저장 정의 보존, CTAS, `ORDER BY CAST(NULL AS INT)`, 논리 조건식 접기, 빈/비빈 부질의 `IN`/`NOT IN`, `UUID(CAST(NULL AS INT))` 오류 `-494`)가 diff와 런타임으로 검증되었다.
- `WHERE a IN (1, CAST(NULL AS INT))`도 `multiset{1, cast(null as integer)}` 재작성 후 기본 키 `INDEX SCAN`(`readkeys: 1, rows: 1`)이 유지됨을 확인했다.

## TC PRs

- [cubrid-testcases#4484](https://github.com/CUBRID/cubrid-testcases/pull/4484): **Changes Requested** (`cbrd_28221.sql` 신규 및 `cbrd_27759`, `05_common_value_constants.answer`는 적절하나, `.answer_cci` 및 `cbrd_27732_merge.answer` 누락).
- [cubrid-testcases-private-ex#5176](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5176): 빈 draft PR (변경 파일 없음).

## TLA+ Verification

- **스펙 및 맵:** [CastNullFold.tla](file:///home/cubrid/dev/workspace/.claude/review/PR-8762/tla/cast-null-fold/CastNullFold.tla), [CastNullFoldTrace.tla](file:///home/cubrid/dev/workspace/.claude/review/PR-8762/tla/cast-null-fold/CastNullFoldTrace.tla), [MAP.md](file:///home/cubrid/dev/workspace/.claude/review/PR-8762/tla/cast-null-fold/MAP.md) (`tools/tla/tla-check`, toolchain `/nix/store/mcnrlar201f0kiwhaz2d8pfxhbl6h3zb-tla-tools`)
- **검증 결과 (`RESULT: OK`, 26/26 configs):** TLC pass(`1097/878` states, depth `13`), scale(`1767/1443` states, depth `15`), 8개 mutants(`base`, `never-fold-cast`, `no-logical-null-fold`, `no-nested-cast`, `fold-subq`, `uuid-old-check`, `drop-logical-guard`, `nullsafe-fold`) 모두 기대 불변식 위반 검출, 6개 모델 witnesses 도달, Apalache `IndInv` symbolic PASS(`MaxCastDepth \in 1..5`, `MaxPasses \in 1..3`, 4s).
- **실행 트레이스 검증:** additive-only 계측 빌드(`libcubridcs.so.11.5` sha256 `cef48554...`, `libcubrid.so.11.5` `8331bd59...`)에서 수집한 7개 `libcubridcs` 트레이스(`pred_eq`, `pred_is_null`, `subq_defer`, `uuid_err`, `nullsafe_kept`, `arith_kept`, `raw_null_eq`)가 수용되고 2개 변조 트레이스(`reject-fold-user-cast`, `reject-fold-subq`)가 거부되었다. (`shouldFold = TRUE` 경로는 TLC/Apalache 모델로 커버.)

## Runtime Verification

- **CI (`45760413794`):** `test_medium` PASS, `test_sql`/`test_sql_by_cci` FAIL(`05_common_value_constants.answer_cci`, `cbrd_27732_merge`, base skew `cbrd_28232`), `test_shell` FAIL(`cbrd_27744_sa.sh` `sa_crash` 시리얼 복구 실패 — `CAST(NULL)` 무관).
- **로컬 CS 차등 및 메모리 안전성 프로브(optdebug):** `head` vs `mem` (`use_system_malloc=yes`, `MALLOC_CHECK_=3`, `MALLOC_PERTURB_=165`) 비시간 차이 0건·크래시 0건·`.err` 클린. `true-base`는 `CREATE OR REPLACE VIEW`에서 세그폴트(CBRD-28220), `head`는 32개 타입·`ORDER BY`·`VALUES`·`DISTINCT`·`UNION ALL`·`UUID` 모두 정상 동작. 플랜 프로브(`plan_edges_diff.txt`)로 `IN` 인덱스 스캔 유지 및 `z <=> 1`/`z + 1 = 2` 플랜 변화 확인.
- **로컬 CTP A/B/C:** `sql`(`true-base` 실패 3건 `head` 통과, `head` 유일 실패 `cbrd_27732_merge`), `sql_by_cci`(`head` `cbrd_28221` PASS, `05_common_value_constants` fail 1건), `cbrd_28232` skew 검증(`true-base` `2de168118` core crash / `48bf2ea18` PASS / `head` `2f83ed7e4` core crash).
