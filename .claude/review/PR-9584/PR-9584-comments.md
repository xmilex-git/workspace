# PR 9584 comments

## CUBRID/cubrid#9584 — event: REQUEST_CHANGES, commit befc8402a9

### top-level

이슈의 질의는 debug, release 모두 `1 1 2 2` 로 나오고 서버도 죽지 않는 것을 확인했습니다 (head 를 develop be1d60119c 에 합친 빌드, 각 3회). 그런데 job 이 도는 동안 질의가 에러나 취소로 끝나면 develop 에서는 살아 있던 서버가 죽습니다. 해당 라인에 적었습니다.

### src/query/query_executor.c:3505 (RIGHT)

`run_jobs ()` 는 넘긴 job 을 모두 기다리는데, 그 전에 실패하면 `exit_on_error` 는 기다리지 않고 나갑니다. develop 은 `px_executor` 가 있는 aptr 에 들어가지 않아서 괜찮았습니다. 이제는 inline 으로 돈 aptr 안으로 들어가, worker 가 아직 실행 중인 서브쿼리까지 정리합니다.
아래 질의에서 develop 은 형변환 에러만 내고 (debug 5회), 이 PR 은 서버가 죽습니다 (debug 3회 중 3회, 같은 모양의 질의로 release 도 3회 중 3회). 형변환 대신 오래 도는 서브쿼리를 두고 취소해도 develop 은 12회 모두 괜찮고, 이 PR 은 12회 중 5회 죽습니다.
`exit_on_error` 에서 `px_executor` 의 남은 job 에 interrupt 를 세우고 끝날 때까지 기다리게 해 보니 (debug), 에러 5회와 취소 6회 모두 서버가 살아 있었습니다. 이렇게 기다린 뒤에 나가야 하는 것으로 보입니다.
바깥 `select * from (...) a` 를 빼면 develop 도 죽는데, 원인이 같아서 이 경우도 함께 없어집니다.

```sql
create table big (id int primary key, a int, s varchar(40));
insert into big select rownum, mod(rownum, 97), cast(rownum as varchar) from db_attribute a, db_attribute b, db_attribute c limit 60000;
create table mid (id int primary key, s varchar(40));
insert into mid select id, s from big where id <= 30000;
insert into mid values (30001, 'x');

select * from (select /*+ no_merge ordered */ p.c c1, q.c c2, r.c c3
               from (select count(*) c from mid) p,
                    (select count(b2.s || b1.s) c from big b1, big b2 where b1.a = b2.a and b1.s < b2.s) q,
                    (select /*+ no_parallel_subquery */ max(cast(s as int)) c from mid) r) a
union all
select count(*), 1, 1 from mid;
```

## CUBRID/cubrid-testcases#5501 — event: COMMENT, commit 732015241e

### top-level

debug, release 모두 이 PR 빌드에서 통과하고, develop be1d60119c 에서는 서버가 죽어 실패하는 것을 확인했습니다.
엔진 PR 에 적은 에러 경로도 케이스로 하나 넣는 것은 어떨까요? job 이 도는 동안 형제 서브쿼리가 형변환 에러를 내는 질의이고, 엔진 PR 코멘트의 SQL 을 그대로 쓸 수 있습니다. 에러가 나온 뒤 Case 10 처럼 서버가 살아 있는지 보면 됩니다.
