# CUBRID/cubrid#9543 (event: APPROVE)

코드를 읽고 CI 빌드(이 PR 과 develop `73d88e9c2` 를 합친 빌드)를 develop `73d88e9c2` 와 비교했습니다. 막을 문제는 없습니다.

- 힌트가 있는 질의와 없는 질의 883쌍을 돌렸습니다. develop 은 383쌍이 달랐고, 이 PR 은 `SUM (1)` 이 있는 72쌍만 다릅니다. 힌트가 없는 질의의 결과는 두 빌드가 같습니다.
- `MIN`, `MAX`, `COUNT(DISTINCT)` 만 있는 질의는 안쪽 부질의에 `COUNT(*)` 가 있어도 트레이스에 `loose: true` 가 그대로 나옵니다.

`SUM (1)` 은 부질의가 없어도 틀리고 develop 도 같습니다(`select /*+ INDEX_LS */ a, sum (1) from t where a in (1, 2) group by a` 가 1001 대신 1). `pt_find_aggregate_functions_pre ()` 의 `name_info.name_count == 0` 갈래가 `base_count` 만 올리고 `disable_loose_scan` 을 세우지 않습니다. 바로 위 `max_level == 0` 갈래의 조건을 여기에도 넣어 돌려 보니 72쌍이 모두 맞았습니다. 이 PR 에 함께 넣거나 별도 이슈로 하는 것은 어떨까요?

## src/parser/view_transform.c:8863

세션 변수 대입이 있는 집계에 `LIMIT` 이 붙으면 이 시점에 옮길 표시가 아직 없습니다. `pt_semantic_check_local ()` 이 `pt_check_order_by ()` 에서 먼저 파생 테이블을 만들고, 세션 변수를 보고 표시를 세우는 블록은 그 뒤에 있습니다.
`set @x = 0; select /*+ INDEX_LS */ max (@x := @x + 1 + 0 * a) from t where a in (1, 2) limit 1;` 은 develop 과 이 PR 모두 2 이고, 힌트나 `LIMIT` 을 빼면 2002 입니다.
그 블록을 `pt_check_order_by ()` 호출 앞으로 옮겨 돌려 보니 2002 가 나왔습니다. 같이 옮기는 것은 어떨까요?

# CUBRID/cubrid-testcases#5455 (event: APPROVE)

케이스의 질의를 csql 로 돌렸습니다. develop `73d88e9c2` release 빌드에서는 Case 1~4, 6 의 힌트 쪽만 틀리고, 엔진 PR 을 합친 debug 빌드에서는 결과 값이 모두 답안과 같습니다.

## cbrd_29405.sql:50

`COUNT(*)` 만 있는 질의도 하나 넣는 것은 어떨까요? `select /*+ INDEX_LS */ count (*) from t_loose where a in (1, 2) limit 1;`
이 꼴은 develop debug 빌드에서 `btree_select_visible_object_for_range_scan ()` 의 `assert (!BTS_IS_INDEX_ILS (bts))` 로 서버가 죽습니다. `SUM` 이 함께 있으면 죽지 않아서 지금 Case 6 은 그 자리를 지나지 않습니다. 엔진 PR 빌드에서는 맞는 값이 나옵니다.
