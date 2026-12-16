# PR-9293 post-ready comments

## CUBRID/cubrid#9293 (engine)

- event: APPROVE
- commit_id: b4f69892c0211834b93584daea4a394de91ea114
- inline: 없음

### top-level body

서버가 outptr 에 share spec 을 붙이는 노드 종류를 생성 쪽(`xts_process_xasl_node ()`)과 같은 `BUILDLIST_PROC` 으로 맞춘 것 확인했습니다. release 는 image 의 `n_shared` 가 0 이면 `expr_prog_share_current ()` 가 true 라 다시 컴파일하지 않으니, HASHBUILD 쪽 공유는 develop 에도 없었고 이 수정으로 바뀌는 것이 없습니다.

본문의 방향 질문은 이 PR 방향이 맞다고 봅니다. 19d436cc4 는 `BUILDLIST_PROC` 이던 해시 조인 입력을 `HASHBUILD_PROC` 으로 바꾸면서 서버 쪽 조건만 따라 바꿨습니다. 생성 쪽까지 켜면 키와 같은 필터 식 하나를 아끼는 대신 page batch build 와 병렬 교환 경로를 따로 검증해야 합니다.

남겨 두신 병렬 설정은 아래 두 질의로 돌려 봤습니다. trace 에 `HASH BUILD #1 (parallel workers: 4)` 가 찍히고, develop optdebug 서버는 첫 질의에서 죽고 이 PR optdebug 에서는 둘 다 149999행으로 끝납니다. JIRA 의 꼴 8개(SA)와 USE_HASH 를 쓰는 기존 sql 디렉터리 7개(113개)도 이 PR optdebug 에서 통과했습니다.

```sql
create table p (a int, b int, pad varchar(200));
insert into p select rownum, rownum * 2, md5(rownum) || md5(rownum + 1) || md5(rownum + 2) from db_class x, db_class y, db_class z limit 300000;
update statistics on p with fullscan;
select /*+ parallel(4) */ count(*), sum(cast(a as numeric(38,0))) from p where a in (select /*+ parallel(4) */ b + 1 from p where b + 1 < 400000);
select /*+ use_hash parallel(4) */ count(*), sum(cast(x.a as numeric(38,0))), sum(cast(y.b as numeric(38,0))) from p x, p y where x.a = y.b + 1 and y.b + 1 < 400000;
```

## CUBRID/cubrid-testcases#5157, CUBRID/cubrid-testcases-private-ex#5903

변경 없음. 리뷰 없음.
