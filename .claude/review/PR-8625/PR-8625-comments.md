# PR #8625 게시용 리뷰 코멘트 (2차)

## 1. CUBRID/cubrid#8625 (엔진)

- 이벤트: APPROVE
- commit_id: `da38099a76ec8ccd4d6a17198a98e0c9bcd0ca14`

### Top-level

`da38099a7` 기준 승인합니다. 앞 리뷰의 꼴이 PR debug 빌드에서 모두 제 타입으로 나옵니다: `(id, nvl (?, 'x'))` -> `{1, 'zz', 2, 'zz'}`, `(id, v, nvl (?, 'x'))` -> `{1, 'a', 'zz', 2, 'b', 'zz'}`, `(nvl (?, 'x'), id)` -> `{'zz', 1, 'zz', 2}`. 594d76feb 로 develop 에서 틀리던 `SET{?, 1}`(2.5) 도 `{1, 2.5}` 가 되고, Case 12 의 SUBSETEQ 도 debug 빌드에서 assert 없이 지나갑니다.

### Inline

없음

## 2. CUBRID/cubrid-testcases#4316

- 이벤트: COMMENT
- commit_id: `681b263fcbd0da92915fa778b5dfe1d312b41068`

### Inline

- `sql/_13_issues/_26_2h/cases/cbrd_28066.sql:109` (Case 10)

  드라이버가 원소 타입이 섞인 집합을 `null` 로 찍어서, Case 10·11·13 의 답안은 값이 다른 타입으로 읽히지 않았다는 것까지만 보여 줍니다. WHERE 절에서 기대 집합과 비교하면 값까지 확인되는데, 이 꼴로 바꾸는 것은 어떨까요? PR debug 빌드에서 같으면 1행, `{1, 'yy', 2, 'zz'}` 처럼 다르면 0행입니다(선택 목록에서 비교하면 develop 에서도 `db_cp_query_type_helper` assert 가 나서 WHERE 절이어야 합니다).
  ```sql
  prepare st from 'select ''eq'' from db_root where list (select id, nvl (?, ''x'') from t2 order by 1) = {1, ''zz'', 2, ''zz''}';
  execute st using 'zz';
  ```

- `sql/_13_issues/_26_2h/cases/cbrd_28066.sql:31`

  NIT: 머리 주석의 `;` 는 CTP 가 문장을 나누는 기준이라 쉼표로 바꾸는 것이 안전합니다.
  ```suggestion
   *  and 13 print null where the values keep their types, and a value read in another element's type prints as a number
  ```
