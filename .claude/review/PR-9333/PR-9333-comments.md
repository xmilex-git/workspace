# PR #9333 post-ready comments

## CUBRID/cubrid#9333 (engine)

- review event: COMMENT
- commit_id: 557e26c03b37993f1af34044034e7d180b2ee19c
- inline comments: 없음

### top-level body

557e26c03 의 optdebug 빌드에서 JIRA 재현과 JIRA 댓글 표의 일곱 행을 SA 와 CS(서버 + csql) 로 다시 돌렸고, 모두 기대값이 나왔습니다. merge-base b474721aa0 CI 빌드에서 재현은 debug 가 `btree.c:6091` assert, release 가 Query execution failure 였습니다. `from_members` 를 IN 경로에서만 `true` 로 넘기는 것도 코드에서 확인했습니다.

IN 목록에 호스트 변수·NULL·ENUM 을 쓰는 cubrid-testcases sql 케이스 565개를 `tc/pr-9333` 으로 merge-base 와 이 PR 의 optdebug 빌드에서 돌렸습니다. merge-base 는 565개 모두 통과했고, 이 PR 에서는 `_13_issues/_26_2h/cases/cbrd_28283.sql` 하나가 NOK 입니다. Case 17 `cb in (1, null, 9)` 의 플랜을 develop 은 NULL 항을 끝에 두어 `([dba.ta].cb= ?:? ) or ([dba.ta].cb= ?:? ) or ([dba.ta].cb=null)` 로 찍고, 이 PR 은 쓴 순서대로 `([dba.ta].cb= ?:? ) or ([dba.ta].cb=null) or ([dba.ta].cb= ?:? )` 로 찍습니다(answer 607, 609행). MIN/MAX 결과 1, 9 는 같습니다. 이 케이스는 trace 로 플랜을 찍는데 `csql -S` 에서는 SHOW TRACE 가 NULL 이라, 본문의 435개 비교에는 나오지 않습니다. `tc/pr-9333` 에 이 답안 갱신도 같이 넣어야 할 것으로 보입니다.

본문의 "밖에서 보이는 동작 변화" 에 위 플랜 출력 말고도 두 가지를 더 적는 것은 어떨까요?

- ENUM 원소와 INT 열: JIRA 댓글의 `t0` 에서 아래 질의는 develop 이 바인드를 INT 로 캐스트해 1, 2, 3 을 돌려주고, 이 PR 은 1, 2 를 돌려줍니다. `i = ?`(0행), `i IN (1, ?)`(1) 와 같은 쪽으로 바뀐 것인데, 정밀도가 아니라 INT 캐스트의 반올림이라 본문의 정밀도·스케일 설명에는 들어 있지 않습니다. TC 에도 한 줄 넣어 두면 좋겠습니다.
  ```sql
  PREPARE s FROM 'SELECT i FROM t0 WHERE i IN (e, ?) ORDER BY 1';
  EXECUTE s USING 3.4;
  ```
- 같은 `t0` 에서 `c0 IN (e, ?)` 에 `'abc'` 를 바인드하면 오류 문구가 `Cannot coerce host var to type numeric` 에서 `... to type double` 로 바뀝니다. `c0 IN (1, ?)` 와 같은 문구입니다.

본문 Implementation 둘째 항목과 JIRA 댓글은 `from_members` 를 `true` 로 넘기는 곳을 `pt_coerce_expression_argument ()` 의 IN 경로라고 적었는데, 코드에서 `true` 를 넘기는 곳은 `pt_coerce_range_expr_arguments ()` 이고 `pt_coerce_expression_argument ()` 는 `false` 를 넘깁니다. 본문도 맞춰 주시면 좋겠습니다.

TC 가 브랜치에 올라오면 다시 보겠습니다.

## CUBRID/cubrid-testcases#5200, CUBRID/cubrid-testcases-private-ex#5945

- 변경 없음(빈 draft). 리뷰 게시 안 함.

## Existing threads

- beyondykk9 리뷰 6434984023 (TC 가 비어 있음): 같은 내용을 되풀이하지 않음.
