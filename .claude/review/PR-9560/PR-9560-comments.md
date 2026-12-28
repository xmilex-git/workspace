## CUBRID/cubrid#9560 (event: APPROVE)

### body
따로 만든 XASL 과 경로 식의 테이블이 플랜의 목록에 들어가는 것을 코드와 실행으로 확인했습니다. 문장 53가지를 준비해 두고 다른 세션에서 테이블을 바꾼 뒤 `RECOMPILE` 결과와 비교했습니다. 테이블을 바꾼 182건은 이 PR 의 debug, release 빌드에서 모두 같고, develop(6a31cab20) release 에서는 78건만 같습니다.

PR 설명에 없는 것도 하나 고쳐집니다. `select /*+ QUERY_CACHE */ max (r.x) from o` 를 실행하고 `p` 를 UPDATE 하면 develop 은 옛 값 30 을, 이 PR 은 31 을 돌려줍니다.

시리얼에 대한 제안 하나를 코드에 남깁니다. develop 에서도 나는 오류라 머지를 막지는 않습니다.

### src/parser/xasl_generation.c:28223
값이 질의일 때는 여기서 목록에 들어갑니다. 그런데 `on duplicate key update v = sr.next_value` 처럼 시리얼을 직접 쓰면 `sr` 이 목록에 들어가지 않습니다.
이 문장을 준비해 두고 다른 세션이 `sr` 을 지웠다가 다시 만들면, 이 PR 에서도 실행할 때마다 오류 -776 이 납니다. 새 세션에서 같은 문장을 준비해도 -776 입니다. `(select sr.next_value from db_root)` 로 쓰거나 `REPLACE`, `UPDATE` 에 쓰면 새 시리얼의 값을 받습니다.
직접 쓴 시리얼도 이 목록에 넣는 것은 어떨까요? 별도 이슈로 다루셔도 괜찮습니다.

## CUBRID/cubrid-testcases#5472 (event: APPROVE)

### body
바뀐 것이 약속된 순서인지, 새 플랜이 더 느린지 확인했습니다. 원래 질의에는 `ORDER BY` 가 없고, 새 `ORDER BY` 는 출력 열을 모두 써서 순서가 하나로 정해집니다.
플랜은 객체를 하나씩 읽던 것에서 해시 조인으로 바뀝니다. develop(6a31cab20) release 에서 `RECOMPILE` 을 줘도 같은 플랜과 같은 순서가 나옵니다. 읽는 페이지는 23 에서 35 로 늘지만, 300번씩 실행한 중앙값은 2.58ms 와 2.68ms 로 차이가 흩어짐 안에 있습니다.

## CUBRID/cubrid-testcases-private-ex#6242 (event: APPROVE)

### body
`RunCases` 를 네 빌드에서 돌렸습니다. develop(6a31cab20) release 에서는 `update_type` 만 맞고 7건이 틀리며, debug 는 첫 케이스에서 서버와 연결이 끊깁니다. 엔진 PR 의 빌드는 debug, release 모두 8건이 답안과 같습니다.
`cbrd_20149_xasl`, `cbrd_20149_ddl` 의 답안 18개는 `OID_LIST` 의 수만 하나씩 늘어난 것을 확인했습니다.
