# PR-8862 post-ready comments (r2, 증분)

게시 직전에 두 PR head 를 다시 확인한다(P25). 근거는 정적 확인과 로컬 실행뿐이다.

## CUBRID/cubrid#8862 (event: APPROVE, commit_id 6dabed9613251efe1b63b57fc95a56f8e6b03766)

### Top-level

87638c493 에서 `free_and_init (fi_info)` 뒤에 `constr->func_index_info` 를 비우고, `tp_domain_copy` 와 `malloc` 실패 분기에서 `sm_free_function_index_info (fi_info_ws)` 를 부르도록 바뀐 것을 확인했습니다. 이 함수를 부르는 7곳의 에러 경로는 모두 `sm_free_constraint_info` 나 필드가 비워진 `new_func_index_info` 해제로 끝나서 같은 포인터를 두 번 해제하지 않고, 이 시점의 `fi_domain` 은 캐시된 도메인이라 `tp_domain_free` 가 건드리지 않습니다. develop 병합 뒤 빌드(6dabed9, optdebug)로 TC 전체를 돌려 answer 와 같았습니다.

### Inline

없음

## CUBRID/cubrid-testcases#4603 (event: APPROVE, commit_id b560148034733b612e3c97be19c4014e0a64fb64)

### Top-level

추가된 Case 9 와 Case 10 을 따로 떼어 merge-base 빌드(03d0e4e, optdebug)로 돌리면, Case 9 는 병렬 워커 세 곳에서 `domain_unresolved_error` assert 가 나며 서버가 내려가고, Case 10 은 함수 키 9행이 ASC 로 바뀌고 남은 분할 테이블 `ppr` 조회가 0행(twin 655행)입니다. 이 PR 빌드(6dabed9)에서는 TC 전체가 answer 와 같고 trace 에 `parallel workers` 줄이 남습니다. 앞선 리뷰에서 요청한 병렬, OWNER TO, PROMOTE PARTITION, MODIFY 케이스와 `--@queryplan` 이 모두 들어왔습니다.

## CUBRID/cubrid-testcases-private-ex#5312

리뷰 없음 (변경 없는 draft).

## Existing threads

- 지난 라운드 인라인(`execute_schema.c:16230`, OOM double free)과 greptile(`execute_schema.c:16234`, 누수): 작성자가 87638c493 으로 답했고 엔진 top-level 에서 확인을 적으므로 스레드에 따로 답하지 않는다.
