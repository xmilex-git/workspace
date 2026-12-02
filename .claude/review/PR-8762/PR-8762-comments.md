# Post-Ready Review Comments for PR #8762

## CUBRID/cubrid#8762
- Event: `APPROVE`
- Commit: `2f83ed7e49c22275c842263e1312d25857554ae0`

### Top-level body

`PT_EXPR_INFO_CAST_SHOULD_FOLD` 플래그가 없는 사용자 `CAST(NULL AS type)`을 값 피연산자의 `CAST`와 동일하게 식(`PT_EXPR`)으로 남기고, 논리 조건식(`pt_is_null_fold_operand`)과 `UUID` 버전 인자 검사(`pt_is_null_or_cast_of_null`)는 중첩 `CAST`까지 동일하게 판정하도록 잘 정리되었습니다. 로컬 optdebug CS 차등·메모리 안전성 검증(`use_system_malloc=yes`)에서 비시간 차이·크래시가 없었고 `WHERE a IN (1, CAST(NULL AS INT))`도 기본 키 `INDEX SCAN`을 유지합니다.

참고로 CI `45760413794`의 `test_sql` shard 09(`cbrd_28232.sql` 크래시 및 연쇄 실패)와 `test_sql_by_cci`의 `cbrd_28221.sql` 실패는 이 PR 분기점(`2de1681185df`)이 `CBRD-28232` 머지(`48bf2ea18462`) 직전이어서 생긴 기준선 차이로, 로컬 A/B/C에서 `48bf2ea18462` 통과와 `cbrd_28221.sql` 단독 통과를 확인했습니다. `test_shell`의 `cbrd_27744_sa.sh` 실패도 serial 복구 경로여서 이 변경과 무관합니다. `develop` 기준으로 rebase 하시고 `cubrid-testcases#4484`의 누락 답지 2건만 반영하면 CI는 정리될 것으로 보입니다.

### Inline comment 1 (`src/parser/type_checking.c:6181`, `side: RIGHT`)

`CAST(NULL AS INT)`가 `PT_EXPR`로 남으면서 `pt_evaluate_db_value_expr`의 `PT_NULLSAFE_EQ` 분기(`o1->node_type != PT_VALUE || o2->node_type != PT_VALUE` 시 `return 0`)에서 바로 빠져나갑니다. 그래서 `WHERE CAST(NULL AS INT) <=> 1`이나 뷰 컬럼 `WHERE z <=> 1`(뷰 정의가 `cast(null as integer)`)은 결과 행은 같지만 optdebug 기준 컴파일 시점 상수 접기에서 `TABLE SCAN`/`INDEX SCAN`(30행 테이블에서 `readkeys: 30`)으로 바뀝니다. `WHERE z + 1 = 2`도 `z + 1`이 `PT_TYPE_INTEGER`여서 `PT_TYPE_LOGICAL` 제한에 걸려 접히지 않습니다.

값 `CAST`와 같은 비접기 동작을 유지하는 의도라면 본문 Remarks 표의 `<=>` 항목만 `cast(null as int) <=> 상수` 플랜 변화를 반영해 정정하는 것은 어떨까요? 컴파일 시점 상수 접기도 유지하려 한다면 `PT_NULLSAFE_EQ` 분기에서 `pt_is_null_or_cast_of_null` 처리를 추가하는 방법도 있습니다.

### Inline comment 2 (`src/parser/type_checking.c:199`, `side: RIGHT`)

NIT: `pt_is_null_or_cast_of_null`과 `pt_is_null_fold_operand`의 정의(L6154, L6174)가 `does_op_specially_treat_null_arg`(L6185)보다 앞에 있으므로, 전방 선언 두 줄도 `does_op_specially_treat_null_arg` 앞(L198 위)으로 올려 두면 정의 순서와 맞습니다.

---

## CUBRID/cubrid-testcases#4484
- Event: `REQUEST_CHANGES`
- Commit: `bf2b75aea7b1c257fa13cdaf43be0a23b5425906`

### Top-level body

`cbrd_28221.sql` 신규 케이스와 `cbrd_27759.answer`, `05_common_value_constants.answer` 갱신은 적절합니다. 다만 아래 두 건의 답지 누락 때문에 CI `test_sql`과 `test_sql_by_cci`가 실패하고 있어 갱신이 필요합니다.

1. `sql/_36_guava/cbrd_27510/answers/05_common_value_constants.answer_cci` L245가 `.answer`와 함께 갱신되지 않아 `test_sql_by_cci`에서 `integer` 기대 vs `character varying (1073741823)` 불일치가 납니다.
2. `sql/_13_issues/_26_2h/cases/cbrd_27732_merge.sql` 83행이 대문자 `cast(NULL as varchar(20))`를 사용하고 있어 `show trace`의 `rewritten query` L291이 `then null`에서 `then cast(null as varchar(?))`로 바뀌며 `test_sql`과 `test_sql_by_cci` 모두 실패합니다(결과 행과 실행 계획 동일). `sql/_13_issues/_26_2h/answers/cbrd_27732_merge.answer` 갱신이 필요합니다.

참고로 CI `test_sql_by_cci` shard 09의 `cbrd_28221.sql` 실패는 엔진 PR 분기점 차이로 `cbrd_28232.sql`가 먼저 크래시하면서 난 후속 영향이며, 로컬 `sql_by_cci` 단독 실행에서는 `cbrd_28221.sql`이 통과합니다.

### Inline comment 1 (`sql/_36_guava/cbrd_27510/answers/05_common_value_constants.answer:245`, `side: RIGHT`)

같은 폴더의 `05_common_value_constants.answer_cci` L245가 아직 `integer`로 남아 있어 `test_sql_by_cci`가 실패합니다. `.answer_cci`도 함께 `character varying (1073741823)`으로 갱신해 주시기 바랍니다.
