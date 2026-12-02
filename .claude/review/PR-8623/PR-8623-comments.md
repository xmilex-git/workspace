# PR #8623 게시용 리뷰 코멘트

## 1. CUBRID/cubrid#8623 (엔진)

- 이벤트: COMMENT
- commit_id: `ab85c1240e2944b01effd92a119f368617d1578b`
- greptile 스레드(4624179062, `src/query/expr_compile.c:1612`)에 답글로 단다. 새 인라인 코멘트는 없다.

### 답글 (in_reply_to 4624179062)

이 지적이 맞는 것으로 보입니다. `pr_clone_value ()` 는 `setval` 의 반환을 버리고 늘 `NO_ERROR` 를 돌려주니, 문자열 복제가 메모리 부족으로 실패하면 슬롯은 NULL 인 채 `once_exec` 가 기록되고, 그 실행의 나머지 행은 NULL 경계와 비교되어 모두 걸러집니다. 인터프리터는 같은 노드에서 오류로 멈추던 자리입니다. `query_executor.c` 의 `type->setval (&buildvalue->last_row[i], v->val, true)` 처럼 `setval` 의 반환을 받아 실패면 `ER_FAILED` 로 돌아가고 `once_exec` 는 성공했을 때만 남기는 것은 어떨까요?

## 2. CUBRID/cubrid-testcases-private-ex#5003

- 이벤트: APPROVE
- commit_id: `9b19341d6aa689aebd343c8dd88af5531e6f9a2d`

### Top-level

(본문 없음)
