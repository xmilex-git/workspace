# PR-8862 post-ready comments

## CUBRID/cubrid#8862 (event: APPROVE, commit_id c9e13fadbeb840c4eb005a17815ad4c645e37f2c)

### Top-level

merge-base 빌드(f729ca4, optdebug)에서 0행과 domain_unresolved_error assert 가 나던 cbrd_28451 TC 를 이 PR 빌드(c9e13fa, optdebug)로 돌리면 answer 와 같습니다. TC 에 없는 OWNER TO, PROMOTE PARTITION, ALTER MODIFY, REVERSE 인덱스와 함수 키가 중간인 인덱스의 ADD PARTITION, 20만 행 두 파티션의 병렬 인덱스 스캔도 따로 돌려 보았습니다. 모두 비분할 사본과 count, sum, min, max 가 같았고, 카탈로그의 함수 키 방향도 부모와 파티션이 같았습니다. merge-base 빌드에서는 같은 질의가 0행, 방향 밀림, 병렬 스캔 assert 로 끝났습니다.

### Inline: src/query/execute_schema.c:16230 (RIGHT)

`constr` 경로는 위에서 `free_and_init (fi_info)` 로 기존 함수 인덱스 정보를 먼저 해제하는데, `constr->func_index_info` 는 그 포인터를 그대로 들고 있습니다. 여기서 `tp_domain_copy` 가 실패해 `goto error` 하면 호출자(`do_recreate_renamed_class_indexes`, `au_change_class_owner_including_partitions`)가 `sm_free_constraint_info` 로 같은 포인터를 한 번 더 해제합니다. 메모리가 바닥났을 때만 열리는 경로이고, 기존 `fi_info_ws == NULL` 경로와 `malloc` 실패 경로도 모양이 같습니다. `free_and_init (fi_info);` 바로 뒤에 `constr->func_index_info = NULL;` 을 넣으면 세 경로가 함께 닫히는데 어떨까요?

## CUBRID/cubrid-testcases#4603 (event: APPROVE, commit_id 8989fca78d02fd3d1f53cb5911cc6ec18d001482)

### Top-level

merge-base 빌드(f729ca4, optdebug)에서는 answer 와 137줄이 다르고 서버 assert core 가 2개 나서 이 TC 가 bug path 를 지나는 것을 확인했습니다. 이 PR 빌드(c9e13fa)에서는 통과합니다. 앞선 리뷰에서 요청한 병렬 인덱스 스캔과 OWNER TO, PROMOTE PARTITION, MODIFY 케이스는 엔진 PR 빌드로 따로 돌려 보니 정답이었으니, 넣을지 이유를 적을지 정해 주시면 좋겠습니다.

## CUBRID/cubrid-testcases-private-ex#5312

리뷰 없음 (변경 없는 draft, 사용자 결정).

## Existing threads

- greptile `execute_schema.c:16234` (expr_str/expr_stream 누수): 새 코멘트 없음, 작성자 답변 대상.
