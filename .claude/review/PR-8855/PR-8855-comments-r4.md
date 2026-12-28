# PR 8855 post-ready comments (round 4)

사용자 결정 12-08 (orchestrator 경유): Q1 Blocking 아님, 엔진 Approve 6215270422 유지(새 review event 없음), 바인드 overflow 변경은 요구가 아니라 재고 요청. Q3 새 CBRD 이슈 없음, develop 에도 있는 `i = '1.5'` 동작의 스펙 결정을 저자에게 부탁(이 PR 결함 아님을 밝힘). Q2 아래 두 답글을 스레드 4820576645 에 게시.

## CUBRID/cubrid#8855 — replies on thread 4820576645 (작성자 답 4837166188 아래)

- 게시 방법: `gh api -X POST repos/CUBRID/cubrid/pulls/8855/comments/4820576645/replies --input <payload>` 두 번
- head `1508a43ba2` (게시 직전 재확인)

### reply 1 — 확인 결과와 바인드 재고 요청

설명해 주신 내용을 develop merge-base(03d0e4e6f)와 이 PR(1508a43ba) optdebug 빌드에서 확인했습니다. `i = 2000000000.0 and i / 3 = 666666666` 은 develop 0행, 이 PR 1행이고, 빈 테이블의 `b = 4000000000000000000 and b * 3 > 0` 은 두 빌드 모두 `Data overflow on data type bigint` 로 끝나니 정수 리터럴 제안은 거두겠습니다. 1.5 처럼 정수가 아닌 값은 다른 항에 2 로 들어가도 `i = 1.5` 등호가 그대로 남아 행을 거르므로, INT 열(값 1, 2)에 `i = 1.5 and i < 2`, `t.i = 1.5 and u.i > t.i` 같은 문장을 csql 36개, JDBC 바인드 45건으로 돌려 보면 두 빌드 결과가 같습니다.

한 가지는 다시 봐 주셨으면 합니다. 바인드 타입은 애플리케이션이 고르는데, 같은 2000000000 을 `setBigDecimal`, `setDouble`, `setString` 으로 넣으면 develop 에서 1행이던 `select id from ta where i = ? and i * i > 0` 이 이 PR 에서는 overflow 에러가 됩니다(`setInt` 는 develop 에서도 에러). 같은 세 타입으로 `i = ? and i / 10 = 3` 에 35 를 넣으면 develop 0행, 이 PR 1행으로 맞게 나오긴 합니다. 바인드 쪽까지 열 타입 산술로 바뀌어 에러가 새로 나는 것이 맞는 스펙인지 한 번 더 판단해 주실 수 있을까요? 유지하신다면 표의 정수 컬럼 행에 다른 타입 바인드도 적어 두는 것은 어떨까요?

### reply 2 — develop 에도 있는 문자열 비교 동작의 스펙 결정 요청

이 PR 의 결함은 아니고 1.5 를 재다가 develop 에서도 나는 동작을 하나 봤습니다. INT 열(값 1, 2)에서 `select id from t where i = '1.5'` 와 JDBC `i = ?` 에 `setString("1.5")` 를 넣은 경우가 두 빌드 모두 id 2 를 돌려주고, JDBC plan 의 term 은 `[dba.t].i=2` 입니다. `i > '1.5'` 는 2 로 맞게 나오고, 매뉴얼 `datatype.rst` 의 Comparison Operation 표는 수치와 문자열을 비교할 때 문자열을 DOUBLE 로 바꾼다고 되어 있습니다. 이 동작을 매뉴얼대로 0행으로 맞출지, 열 타입으로 바꾸는 지금 동작을 스펙으로 둘지 정해 주실 수 있을까요?
