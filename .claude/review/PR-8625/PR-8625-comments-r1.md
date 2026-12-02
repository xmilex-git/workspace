# PR #8625 게시용 리뷰 코멘트

## 1. CUBRID/cubrid#8625 (엔진)

- 이벤트: REQUEST_CHANGES
- commit_id: `cc1a693804457f8ab69218b5a393b1e502002442`
- 기존 스레드(greptile 4623925642, Codex 4623913219)는 다시 달지 않고 top-level 에서 가리킨다.

### Top-level

JIRA 재현과 본문의 IN 목록, `= ANY {}`, 행 값 IN, `SET{}`·`LIST{}`·`MULTISET{}`, 파생 표 꼴은 이 PR 의 debug 빌드(`cc1a69380`)에서 모두 결과가 나오고, develop release 빌드에서는 모두 -1383 입니다.

그런데 greptile·Codex 가 `xasl_generation.c:9213` 에 단 지적(`F_TABLE_*` 는 첫 열 도메인만 남김)이 그대로 재현됩니다. `pt_make_regu_subquery ()` 가 부질의 regu 의 도메인을 첫 열로 두고, `pt_decide_collection_domain ()` 이 그 도메인 하나로 집합 도메인을 다시 만들어서, `qdata_convert_table_to_set ()` 이 나머지 열 값도 그 타입으로 저장합니다.

```sql
create table t2 (id int, v varchar(10));
insert into t2 values (1, 'a'), (2, 'b');
prepare s from 'select list (select id, nvl (?, ''x'') from t2) from db_root';
execute s using 'zz';
```

debug 빌드: `{1, 41581056, 2, 41581056}` / develop release 빌드: -1383. `(id, v, nvl (?, 'x'))` 는 `{1, 23134208, 41581056, ...}`, `(nvl (?, 'x'), id)` 는 `{'zz', '', 'zz', ''}` 입니다. develop 에서 오류이던 문장이 틀린 값을 돌려주게 되니, 표 집합은 모든 열의 확정 도메인으로 만들고 미결정 열이 하나라도 있으면 원소 도메인을 두지 않는 쪽은 어떨까요? 위 꼴과 JIRA 재현을 회귀 TC 로 넣어 주시면 좋겠습니다.

### Inline

없음
