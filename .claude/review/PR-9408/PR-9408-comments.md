# PR #9408 게시용 코멘트

## CUBRID/cubrid #9408 — event: REQUEST_CHANGES (head `b959a7bb90`)

### top-level

develop `2de4ff1` 을 합친 CI 빌드로 develop 과 대조했습니다. 식 16종과 비교 연산자 4개를 값과 타입을 바꿔 가며 돌렸고(debug, 출력 2,938줄), 결과와 오류가 모두 같습니다. `b > CAST (? AS BIGINT) + 1` 은 행당 명령어 수가 1600에서 253으로 줄어 `b > ?`(260)와 같아졌습니다(release, 160만 행, 직렬).

한 가지는 머지 전에 고쳐야 할 것으로 보입니다. NUMERIC 상수가 40자리까지 가는 식에서 develop 보다 느려집니다. 인라인에 적었습니다. `INDEX_CARDINALITY` 코멘트는 막는 의견이 아닙니다.

CUBRID/cubrid-testcases-private-ex#6055 의 답안 두 줄은 같은 debug 빌드에서 통과하는 것을 확인했습니다.

### inline 1 — src/query/expr_compile.c:4510 (RIGHT)

40자리 값은 나눗셈 스텝이 없어도 나옵니다. `n > ? * (10.0 / 110)` 은 괄호 안이 행을 읽기 전에 40자리 값으로 계산돼 이 쪽에는 곱셈만 남고, 이 항은 상수 leaf 가 됩니다. 그런데 `eb_num_leaf_constant ()` 가 그 값을 받지 못해 모든 페이지가 행 경로로 갑니다. develop 은 앞 조건이 행을 다 거른 페이지를 배치로 끝내므로 develop 보다 느려집니다. `6697d393c` 에서 고치신 BIGINT 와 같은 모양입니다.

```sql
create table t1 (id int, k int, n numeric(12,2), pad char(100));
insert into t1 select rownum, rownum / 1000, mod (rownum, 1000) / 8.0, 'x' from db_class a, db_class b, db_class c limit 50000;
update statistics on t1;
set trace on;
prepare q from 'select count(*) from t1 where k = 7 and n > ? * (10.0 / 110)';
execute q using 550;
show trace;
```

release 빌드의 trace 에서 워커마다 센 페이지 수입니다. 결과는 둘 다 599 입니다.
- develop: `batch pages: 139..192 (row path: 0..7)`
- 이 PR: `batch pages: 0..0 (row path: 139..192, last: gave up: most early pages fell back)`

160만 행 표에서 잰 행당 명령어 수(`perf stat -e instructions:u`, release, 직렬)입니다. 시간은 장비 부하가 높아 재지 않았습니다.

| 조건 | develop | 이 PR |
|---|---|---|
| `id > 1500000 AND n > ? * (10.0 / 110)`, 값 550 | 776 | 1226 |
| `k < 9 AND n > ? * (1.0 / 3)`, 값 150 | 670 | 1283 |

`eb_num_leaf_constant ()` 가 39~40자리를 받게 하는 것은 어떨까요? 계수를 100으로 나누고 나머지가 있는지만 기억해, 이미 있는 "열의 scale 보다 아래 자리" 분기로 넘겨 봤습니다. 위 두 조건이 234, 229 가 되고, 경계 값 720회 실행의 결과가 develop 과 같았습니다.

### inline 2 — src/query/expr_compile.c:4512 (RIGHT)

본문에는 `n > ? / 3.0` 이 배치 안에서 그 조건만 행마다 평가된다고 되어 있는데, trace 로는 이 경우도 페이지가 행 경로로 갑니다(`last: shared NUMERIC too wide`). `eb_share_snapshot ()` 이 40자리 몫을 벡터에 담지 못합니다. develop 도 같아서 회귀는 아닙니다. 위에 적은 방법으로 상수를 받으면 이 예외가 필요 없어지고, `k < 9 AND n > ? / 3.0` 이 행당 명령어가 578에서 233으로 줄었습니다. 함께 정리하는 것은 어떨까요?

### inline 3 — src/query/expr_compile.c:4680 (RIGHT)

`eb_build_filter ()` 는 `INDEX_CARDINALITY` 가 든 조건이 있으면 배치를 쓰지 않습니다. 행 경로가 닿지 않을 행 때문에 class lock 을 잡지 않으려는 것인데, 이 검사는 leaf 가 아닌 조건만 봅니다. 이제 `i > INDEX_CARDINALITY ('u', 'u_i', ?)` 가 leaf 가 되어 검사를 지나칩니다.
`k = 1000 AND i > INDEX_CARDINALITY ('u', 'u_i', ?)` 를 `k = 1000` 인 행이 없는 표에 돌리면 develop 은 `u` 를 잠그지 않고, 이 PR 은 SCH_S 를 잡습니다. 다른 세션의 `ALTER TABLE u` 가 커밋되지 않았으면 그 세션이 끝날 때까지 기다립니다.
`expr_scan_side_once_info ()` 에서 `expr_regu_runs ()` 로 이런 연산자를 빼는 것은 어떨까요?

## CUBRID/cubrid-testcases #5293 — event: APPROVE (head `717f73720c`)

### top-level

13개 case 를 엔진 PR 의 확인 항목과 맞춰 봤습니다. 리터럴로 적은 짝 질의가 옆에 있어 답안을 파일 안에서 검증할 수 있고, 오류가 나지 않아야 하는 조건(빈 표, 전부 NULL, 앞 조건이 거짓)도 모두 들어 있습니다. 엔진 PR 에 develop `2de4ff1` 을 합친 debug 빌드에서 돌려 통과하는 것을 확인했습니다.

CUBRID/cubrid#9408 에 40자리 NUMERIC 상수 의견을 남겼습니다. 그 부분을 고치시면 Case 13 에 `n > ? * (1.0 / 3)` 을 양수와 음수 값으로 더하는 것은 어떨까요?
