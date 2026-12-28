# CUBRID/cubrid#9543, head aa37e2ca73 (event: APPROVE)

세션 변수 대입 건은 새 빌드에서 확인했습니다. 대입이 `ORDER BY`, `WHERE`, `GROUP BY`, `HAVING` 에만 있는 질의가 힌트가 있어도 없을 때와 같은 행을 냅니다. 앞의 883쌍도 release 와 debug 모두 같고, `MIN (1)`, `MAX (1)`, `COUNT(DISTINCT)` 는 루스 인덱스 스캔을 그대로 씁니다.

## reply on 5069865750
확인했습니다. 적은 질의가 힌트가 있어도 1 입니다. `limit` 없이 `order by max (@y := @y + 1 + 0 * a)` 로 돌려도 끝난 뒤 `@y` 가 2000 으로, 힌트가 없을 때와 같습니다.

`ON` 절에만 대입이 있으면 아직 루스 인덱스 스캔을 씁니다. TC 의 테이블에서 아래 질의는 `2` 의 값이 힌트가 있으면 `NULL`, 없으면 20 입니다. develop 도 똑같이 틀리고 드문 꼴이라 이 PR 에서 꼭 고칠 일은 아닙니다. 같이 넣을지는 편하신 대로 정하시면 됩니다.
```sql
set @x = 0;
select /*+ INDEX_LS */ t_loose.a, max (w) from t_loose left outer join t_name on v = t_loose.a and (@x := @x + 1 + 0 * t_loose.a) > 1500 where t_loose.a in (1, 2) group by t_loose.a order by t_loose.a;
```

# CUBRID/cubrid-testcases#5455, head 3b7520f180 (event: APPROVE)

더해진 Case 6~9 와 `_05_groupby_expression` 의 새 답안을 확인했습니다. 엔진 PR 의 새 빌드(release, debug)에서 두 파일 모두 통과합니다. `98d3ca560` 빌드에서는 Case 9 의 네 질의와 `group by (@v1:=@v1+1)%20` 질의만 답안과 다릅니다. 새 답안의 20행은 힌트를 뺀 질의의 결과와 같습니다.
