# CUBRID/cubrid#9471 (event: REQUEST_CHANGES, head 6efac17a61)

플랜의 선택과 이번 실행에서 한 일을 나눠 적는 방향은 좋아 보입니다. develop 에서 재현한 debug 서버 종료, 계속 행을 읽는 문제, 파티션 테이블의 `COUNT(b)` 0 은 이 PR 빌드에서 모두 나오지 않았습니다.

그런데 `MAX` 가 포기한 뒤 병렬 스캔을 타면 함께 쓴 `COUNT(*)` 가 두 배로 나옵니다. 자세한 내용은 코드에 남겼습니다. `MIN`, 포기하지 않은 `MAX`, NULL 을 허용하는 열의 `COUNT`, 직렬 스캔은 같은 상황에서 맞았습니다.

JIRA 본문에는 release 에서 파티션이 없는 테이블의 결과는 맞다고 되어 있는데, 병렬 스캔에서는 틀리므로 함께 고쳐 주시면 좋겠습니다.

## src/query/query_executor.c:19677

여기까지 오면 행을 읽는데, 먼저 통계로 답한 `COUNT(*)` 의 값은 남아 있습니다. 직렬 스캔은 `is_answered` 를 보고 건너뛰어 맞지만, 병렬 워커는 자기 클론에서 행을 세고 `finalize_node` 가 그 수를 리더의 값에 더합니다(`curr_cnt +=`). 그래서 `COUNT(*)` 가 두 배로 나옵니다. NOT NULL 열의 `count (b)` 도 같습니다.

```sql
create table q (a int, b int not null, c varchar (200), primary key (b)) partition by hash (b) partitions 3;
create index i_q on q (a, b);
insert into q select null, rownum, repeat ('x', 150) from db_class x, db_class y, db_class z limit 60000;
select /*+ PARALLEL (4) */ max (a), count (*) from q;   -- NULL, 120000 (맞는 값은 60000)
```

develop 에도 있는 결함인데, develop 은 플랜마다 첫 포기에서만 틀리고 이 PR 은 포기할 때마다 틀립니다. 파티션도 힌트도 없는 100,000행 테이블(`a`, `b` 는 `rownum`, 기본 키 `(b)`, 인덱스 `(a, b)`)에서 두 세션이 `insert ... limit 600; rollback;` 을 되풀이하는 동안 `select max (a), count (*)` 를 돌린 결과입니다.

| 빌드 | 병렬 스캔으로 넘어간 포기 | 그중 200000 |
|---|---|---|
| develop 531e34d0c7 release | 227번 | 2번 |
| 이 PR release | 13번 | 13번 |
| 이 PR debug | 12번 | 12번 |

`if (!is_scan_needed) return S_SUCCESS;` 바로 뒤에서 `COUNT(*)` 를 다시 세게 하면 어떨까요?

```c
for (agg_ptr = buildvalue->agg_list; agg_ptr; agg_ptr = agg_ptr->next)
  {
    if (agg_ptr->is_answered && agg_ptr->function == PT_COUNT_STAR)
      {
	agg_ptr->is_answered = false;
	agg_ptr->accumulator.curr_cnt = 0;
      }
  }
```

이 PR 에 이것만 더한 release 빌드에서는 병렬로 넘어간 포기 250번이 모두 맞았습니다. debug 로는 돌려 보지 않았습니다.

# CUBRID/cubrid-testcases#5375 (event: COMMENT, head f2f4627d06)

Case 1~8 의 값은 이 PR 의 release·debug 빌드에서 모두 맞았고, develop release 에서는 Case 6 과 Case 8 이 틀려 수정 전을 잡아냅니다. 병렬 스캔에서 `COUNT(*)` 를 보는 케이스 하나만 부탁드립니다.

## sql/_13_issues/_26_2h/cases/cbrd_29073.sql:81

이 테이블은 20,000행이라 `MAX` 가 포기해도 직렬로 읽어서 맞는 값이 나옵니다. 병렬 스캔을 타면 CUBRID/cubrid#9471 의 지금 head 에서 `COUNT(*)` 가 두 배로 나오는데, 이 파일은 그것을 잡지 못합니다. 아래 케이스를 더하면 어떨까요?

```sql
create table q_29073 (a int, b int not null, c varchar (200), primary key (b)) partition by hash (b) partitions 3;
create index i_q_29073 on q_29073 (a, b);
insert into q_29073 select null, rownum, repeat ('x', 150) from db_class x, db_class y, db_class z limit 60000;
select /*+ PARALLEL (4) */ max (a), count (*) from q_29073;
select /*+ PARALLEL (4) */ max (a), count (*) from q_29073;
select /*+ PARALLEL (4) */ max (a), count (*) from q_29073;   -- 세 번 모두 NULL, 60000
```

csql 로 테이블을 새로 만들어 가며 돌렸습니다. 지금 head 에서는 release 가 새 테이블 5개 중 5개, debug 가 4개 중 3개에서 첫 질의부터 120000 이었습니다. 엔진 PR 에 남긴 수정안을 넣은 release 빌드에서는 18개 질의가 모두 60000 이었습니다. CTP 로는 돌려 보지 않았습니다.
