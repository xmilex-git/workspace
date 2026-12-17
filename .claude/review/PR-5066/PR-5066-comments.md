# PR #5066 post-ready comments

## CUBRID/cubrid-testcases#5066

- event: APPROVE
- commit_id: d55ca40218e4d748ecd81b1dac6f925f13151c98

### top-level body

develop 3ba0ee2234 의 optdebug, release 빌드에서 `sql` 로, optdebug 빌드에서 `sql_by_cci` 로 이 디렉토리를 돌려 보았고 모두 통과했습니다. 코어도 없었습니다.
Case 9, 10 의 plan 을 답지에 남기는 부분은 greptile 코멘트에 답글로 달았습니다.

### reply on existing thread 4922457930 (greptile, cbrd_27485.sql:139)

Case 7~10 의 7개 질의를 develop 3ba0ee2234 optdebug 빌드에서 recompile 과 `show trace` 로 돌려 보면, 모두 outer_big 을 `parallel workers` 줄과 함께 병렬로 읽고 inner 는 NL semi / anti join 으로 파티션마다 열립니다. 지금 답지는 결함 경로를 지나고 있습니다.
다만 헤더가 적은 Case 9 의 언네스트와 Case 10 의 상수 pruning 은 답지에 남지 않습니다. GROUP BY 를 뺀 `count(*)` 형태로 한 질의씩 trace 를 더하는 것은 어떨까요? 같은 빌드에서 Case 9 는 `NESTED LOOPS (semi join)` 과 `semi join [dba.part_gap] s on o.k=s.k` 가, Case 10 은 `PARTITION` 줄이 `part_inner_r__p__pm`, `__ph` 두 개만 나왔고, GROUPBY 줄이 없어 답지도 짧습니다.

```sql
select /*+ recompile USE_NL */ count(*) from outer_big o where o.k in (select s.k from part_gap s);
show trace;
select /*+ recompile USE_NL */ count(*) from outer_big o where not exists (select 1 from part_inner_r s where s.k = o.k and s.k >= 2);
show trace;
```
