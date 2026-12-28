# PR #9482 게시용 코멘트 (2차)

## CUBRID/cubrid#9482
리뷰 이벤트(메타데이터): APPROVE, commit `412505acbe`

### 본문

`412505acb` 의 CI 빌드(debug, release)에서 41개 문장을 JDBC 로 준비해 autocommit 으로 네 번씩 실행했습니다. 서버는 멈추지 않았고 결과는 develop 과 같습니다. 실행 사이에 다른 세션이 파티션을 더하고 합쳐도 같았습니다. 잠금 확인이 없던 `b51967bba` debug 에서는 38개 가운데 15개가 서버를 멈췄습니다.

플랜의 잠금 목록은 따로 다루신다고 하셔서, develop `6249fbd` release 에서 본 것을 남깁니다. 다른 세션이 그 테이블의 파티션을 바꾸면 결과도 틀립니다.

```sql
create table t (id int primary key, v int);
insert into t values (1, 1);
create table pi (k int, x int) partition by hash (k) partitions 4;
create index ix_pi on pi (k);
insert into pi values (3, 30), (4, 40);

-- JDBC PreparedStatement 하나로 되풀이
insert into t (id, v) values (1, 1) on duplicate key update v = (select max(k) from pi);
-- 다른 세션: alter table pi add partition partitions 1;       다시 실행하면 v = 4
-- 다른 세션: alter table pi coalesce partition 1;             다시 실행하면 v = NULL
```

`select max(k) from pi` 를 준비해 같은 순서로 되풀이하면 계속 4 가 나옵니다.

### src/query/partition.c:4377

객체 경로 식이 읽는 테이블도 플랜의 잠금 목록에 없습니다. `b51967bba` debug 서버는 아래 문장을 JDBC 로 되풀이하면 같은 assert 로 멈추고, 이 커밋에서는 정상입니다. 주석에 이 경우도 적어 두는 것은 어떨까요?

```sql
create table po (k int, x int) dont_reuse_oid partition by hash (k) partitions 4;
insert into po values (3, 30);
create table h (id int, r po);
insert into h select 1, po from po where k = 3;
select h.r.x from h where h.id = ?;   -- ? = 1
```

### 답글 (discussion_r5043813705)

확인했습니다. 같은 방법(파티션 2개인 테이블 320개, 세션 1개로 한 번, 16개로 네 번 `UPDATE`)으로 `412505acb` release 서버의 `partition_Num_kept_preds` 를 읽었습니다. 2,000 에서 멈추고, 테이블을 모두 지우면 0 이 됩니다.

## CUBRID/cubrid-testcases-private-ex#6147
리뷰 이벤트(메타데이터): APPROVE, commit `ca02103d44`

### 본문

이 케이스를 두 CI debug 빌드에서 돌렸습니다. 잠금 확인이 없던 `b51967bba` 에서는 `cub_server` 가 SIGABRT 로 끝나고, `412505acb` 에서는 OK 입니다.

### RunPrepared.java:59

`ON DUPLICATE KEY UPDATE`, `MERGE` 말고 객체 경로 식도 잠금 없이 분할을 고릅니다. `select h.r.x from h where h.id = ?` 를 되풀이하면 `b51967bba` debug 서버가 멈추고 `412505acb` 에서는 매번 30 이 나옵니다. 테이블 정의는 CUBRID/cubrid#9482 의 `partition.c` 코멘트에 적었습니다. 세 번째 문장으로 넣는 것은 어떨까요?
