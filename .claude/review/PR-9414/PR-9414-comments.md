# CUBRID/cubrid#9414, head d0c0b7f76b (posted 2026-12-29, review 6540616701, inline 5082368038)

event: COMMENT

## top-level

파생 테이블을 읽는 부질의 안에 두는 방향은 좋습니다. 그런데 일부만 안에 남으면 부질의 캐시가 불완전한 키로 켜져서, 캐시 키를 모으는 쪽도 이 PR 에서 함께 고쳐야 하는 것으로 보입니다. 자세한 내용은 인라인에 적었습니다.

## src/parser/xasl_generation.c:19121 (RIGHT)

`pt_make_sq_cache_key_struct` 는 부질의의 XASL 안쪽만 따라가서, 바깥 aptr 로 끌어올려진 파생 테이블이 읽는 바깥 컬럼은 키에 넣지 않습니다. 여기서 파생 테이블 일부만 안에 남기면, develop 에서는 키가 비어 꺼져 있던 캐시가 나머지 컬럼이 빠진 키로 켜집니다. 부질의가 바깥 컬럼을 직접 읽으면 develop 도 틀립니다. 아래 질의는 develop(45db690)과 11.4.7 에서 `1, 1, 1` 이고, `NO_SUBQUERY_CACHE` 를 주면 `1, 2, 3` 입니다.

```sql
create table b5_o (k int, g int);
create table b5_t1 (g int);
insert into b5_o values (1,1),(2,2),(3,3);
insert into b5_t1 values (1),(2),(2),(3),(3),(3);
select o.k, (select count(*) from b5_o p
             where p.k <= (select count(*) + p.k * 0 from (select t.g from b5_t1 t where t.g = o.g) d)) c
from b5_o o order by 1;
```

새로 켜진 캐시만 끄기보다, memoize 처럼 키를 파스 트리에서 모으도록 바꿔야 하는 것으로 보입니다. `qo_set_nl_inner_memoize_key` 는 `parser_walk_tree` 로 inner 의 조건과 파생 테이블을 훑어 바깥 컬럼을 모읍니다(CBRD-27993). 부질의 캐시도 이렇게 모으면 파생 테이블이 어느 aptr 에 놓이든 키가 같습니다. 다만 `pt_make_memoize_key` 는 현재 scope 의 `table_info` 만 찾으므로, 부질의 캐시에서는 `pt_attribute_to_regu` 처럼 `symbols->stack` 을 끝까지 따라가며 바깥 질의의 스펙을 모두 찾아야 합니다. 타입이 아직 정해지지 않은 CTE 컬럼처럼 memoize 도 키로 쓰지 않는 컬럼이 있을 때만 캐시하지 않으면 됩니다.

이렇게 바꾸면 키가 비어 있던 질의도 캐시를 쓰게 됩니다. 그 질의들의 결과와 실행 시간도 확인 부탁드립니다.

## src/parser/xasl_generation.c:19096 (posted 2026-12-29, review 6540629734, inline 5082379868)

이 함수는 `correlation_level` 로 파생 테이블을 둘 자리를 정하는데, 조건이 파생 테이블 안으로 밀려 들어간 뒤에는 그 값이 맞지 않을 때가 있습니다. 아래 질의는 develop(45db690)과 11.4.7 에서 `0, 0, 3` 이고, 기대값은 `1, 2, 3` 입니다. `NO_SUBQUERY_CACHE` 를 줘도 `0, 0, 3` 이라 캐시 키와는 다른 결함입니다. `NO_PUSH_PRED` 와 `NO_SUBQUERY_CACHE` 를 함께 주면 두 버전 모두 `1, 2, 3` 입니다.

```sql
-- b5_o, b5_t1 은 아래 코멘트의 테이블과 같습니다
select o.k, (select count(*) from b5_o p
             where exists (select 1 from (select t.g from b5_t1 t where t.g = o.g) d where d.g >= p.k)) c
from b5_o o order by 1;
```

`d.g >= p.k` 가 `d` 안으로 들어가면 `d` 는 `p` 의 행마다 다시 실행해야 합니다. 그런데 `mq_copypush_sargable_terms_helper` 는 조건을 밀어 넣은 뒤 `correlation_level` 이 0 일 때만 `pt_set_correlation_level` 을 부릅니다. `d` 는 `o.g` 때문에 이미 3 이라 그대로 남고, `p` 를 읽는 블록의 aptr 로 끌어올려져 `p` 의 행마다 다시 실행되지 않습니다.

레벨이 `statement->info.query.correlation_level + 1` 보다 클 때도 그 값으로 낮추는 것은 어떨까요? 파생 테이블이 놓이는 자리의 문제라, 이 PR 에서 함께 고쳐 주시면 좋겠습니다.
