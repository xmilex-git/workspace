# CUBRID/cubrid#9543 incremental, head 98d3ca5607 (event: REQUEST_CHANGES)

지난 리뷰의 세 가지는 새 빌드에서 확인했습니다. 힌트가 있는 질의와 없는 질의 883쌍이 이제 모두 같고, `MIN (1)`, `MAX (1)` 은 루스 인덱스 스캔을 그대로 씁니다.

그런데 제가 제안한 대로 세션 변수 검사를 앞으로 옮기면서, 대입이 `ORDER BY` 에만 있는 질의가 develop 과 달리 틀리게 됐습니다. 제안할 때 이 경우를 보지 못했습니다. 아래에 재현과 수정 한 줄을 적었습니다.

## src/parser/semantic_check.c:13056

`pt_check_order_by ()` 는 선택 목록에 없는 `ORDER BY` 식을 숨은 열로 붙입니다. 전에는 검사가 그 뒤에 있어 숨은 열의 대입도 찾았는데, 이제는 찾지 못해 루스 인덱스 스캔을 씁니다.
```sql
set @x = 0;
select /*+ INDEX_LS */ a from t_loose where a in (1, 2) group by a order by max ((@x := @x + 1 + 0 * a) + case a when 1 then 100 else 0 end) limit 1;
```
TC 의 `t_loose` 에서 develop 과 `9fb40ad10` 은 1, `98d3ca560` 은 2 입니다(힌트를 빼면 모두 1, release 와 debug 같음). `order_by` 도 함께 찾게 하면 1 이 나오고 883쌍도 그대로 같습니다. 이 줄과 TC 한 건을 넣어야 하는 것으로 보입니다.
```suggestion
	(void) parser_walk_tree (parser, node->info.query.q.select.list, pt_find_op_type_pre, arg, NULL, NULL);
	(void) parser_walk_tree (parser, node->info.query.order_by, pt_find_op_type_pre, arg, NULL, NULL);
```

## reply on 5069582656
확인했습니다. `max (@x := @x + 1 + 0 * a)` 에 `LIMIT` 이 붙은 질의와 `SUM (1)` 모두 새 빌드에서 힌트가 없을 때와 같습니다. 다만 검사를 옮긴 자리에서 `ORDER BY` 에만 있는 대입을 놓치게 되어 `semantic_check.c` 에 따로 적었습니다.

# CUBRID/cubrid-testcases#5455, reply on 5069582717
확인했습니다. 엔진 PR 의 새 빌드(release, debug)에서 Case 6~8 의 값이 답안과 같습니다.
