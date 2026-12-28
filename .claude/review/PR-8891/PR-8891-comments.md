# PR #8891 post-ready comments

## CUBRID/cubrid#8891 (commit_id 317b40eea913f2566f2ec085855e68fc28df09c1)

event: APPROVE
inline: 없음

body:

등호 축소가 만든 바인드 복사본이 사용자 자리의 형을 정하지 않고, `SUBSTR` 위치 인자처럼 문맥 형이 있는 복사본은 그 형의 파생 자리를 읽는 흐름을 확인했습니다. merge-base 9506a1b8e2 debug 빌드에서는 `cbrd_28563` 의 Case 1~6 이 틀리고(0.9 가 n = 1 행, NUMERIC(10,2) 가 1.00), 317b40eea9 debug 빌드에서는 답안과 같습니다. JIRA 재현 SQL 을 `EXECUTE … USING 0.9` 로 그대로 돌리면 merge-base 는 1행, 이 PR 은 0행입니다. 파생 테이블 상수 열, 상관 부질의, 외부 조인 ON, INSERT SELECT, ON DUPLICATE KEY UPDATE, CTAS, PL/CSQL 정적·동적 SQL 을 포함한 질의 묶음 34개를 JDBC 와 CCI 로 두 빌드에서 돌렸을 때, 결과가 다른 줄은 모두 merge-base 가 리터럴과 다르게 내던 행이었고 이 PR 에서 새로 달라진 결과는 없었습니다. `use_system_malloc=yes` 와 `MALLOC_CHECK_=3` 으로 다시 돌렸을 때도 결과가 같았고 assert 나 코어는 없었습니다.

연관 이슈 쪽은 확인 부탁드립니다.

1. CBRD-28603 은 SQL `EXECUTE … USING 1.0` 이나 `'1'` 에서도 같은 -621 이 납니다(INT 1 만 정상, merge-base 와 이 PR 모두). 이슈 본문에 같이 적어 두면 어떨까요?

## CUBRID/cubrid-testcases#4645 (commit_id e01d964fcc20914b325b2fee70f11e504d0664a6)

event: APPROVE
inline: 없음

body:

엔진 head 317b40eea9 와 이 브랜치 e01d964fcc 를 짝지은 CI(run 47297418261)에서 `cbrd_28563` 이 sql, sql_by_cci 모두 통과했고, merge-base 9506a1b8e2 debug 빌드에서는 Case 1~6 이 답안과 19줄 다르게 나오는 것을 확인했습니다. 드라이버 바인드 질의마다 리터럴 짝이 붙어 있어 답안을 리터럴 결과와 바로 맞춰 볼 수 있습니다.

## CUBRID/cubrid-testcases-private-ex#5358

리뷰 없음: 변경 없는 draft.
