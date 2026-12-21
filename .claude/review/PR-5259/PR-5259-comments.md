# PR #5259 리뷰 코멘트

## CUBRID/cubrid-testcases#5259

- **Event:** `APPROVE`
- **Commit:** `fdb09080f3928902e3e7edba45b10a01954b815b`

### Top-level body

develop `a06e9f5af5`(11.5.0.3621) optdebug 빌드에서 이 TC 파일을 `sql`과 `sql_by_cci`로 돌려 둘 다 통과하는 것을 확인했습니다. Case 8은 Case 1과 `recompile`만 다른 같은 문장이지만, 그 사이 `drop serial s_seq`가 serial을 쓰는 계획을 캐시에서 지우므로(`cubrid plandump`에서 Deletes 2), Case 8 첫 실행이 새로 컴파일하고 두 번째 실행이 그 항목을 재사용합니다(reference count 6 -> 12). 주석에 적힌 전제대로 돕니다. 주석 두 곳만 실제와 달라서 인라인으로 제안을 남깁니다.

### Inline comments

1. `sql/_13_issues/_26_2h/cases/cbrd_27588.sql:164` (`side: RIGHT`)

row by row gather에서 워커는 `t_big` 행만 메인 스레드로 넘기고, `t_small`과의 NL 조인은 메인 스레드가 돕니다. `px_scan_task.cpp`의 `task::row_body`는 `XASL_SNAPSHOT`일 때 `val_list`만 `write`하고, 안쪽 스캔을 도는 `join_rows`는 `MERGEABLE_LIST`/`BUILDVALUE_OPT`에서만 부릅니다. develop optdebug에서 이 질의(워커 4개)의 trace는 `t_small` 스캔 `readrows: 9, rows: 3`, MEMOIZE `miss: 3`으로 직렬 쌍둥이와 같고, ROWNUM 조건만 뺀 같은 조인(`gather: mergeable list`)은 `readrows: 36, rows: 12`, `miss: 12`로 워커마다 한 번씩 돕니다. 주석을 이렇게 바꾸는 것은 어떨까요?

```suggestion
-- ordered use_nl keeps t_big as the outer scan, gathered row by row: the workers filter t_big, and the main thread joins each gathered row with t_small
```

2. `sql/_13_issues/_26_2h/cases/cbrd_27588.sql:31` (`side: RIGHT`)

이 파일의 `create table`, `insert`, `update statistics` 뒤에 `show heap capacity of t_big;`, `show heap capacity of t_part__p__p_lo;`, `show heap capacity of t_part__p__p_hi;`를 붙인 케이스를 CTP 컨테이너로 돌리면, 3586 debug(`c24c5337bc`)와 3621 debug, release(`a06e9f5af5`) 세 빌드 모두 `t_big`이 249페이지, 두 파티션이 각각 577페이지로 나옵니다. 249 / 32 = 7.8, 577 / 32 = 18.0이라 고치기 전의 "about 8 times", "about 18 times"가 이 값과 맞습니다. 숫자를 이렇게 바꾸고, PR 본문 표의 193, 553도 같이 맞추는 것은 어떨까요?

```suggestion
-- 100000 rows in 249 heap pages, about 8 times the 32 pages test_mode needs for a parallel heap scan,
```

3. `sql/_13_issues/_26_2h/cases/cbrd_27588.sql:36` (`side: RIGHT`)

위와 같은 실행에서 두 파티션은 각각 577페이지였습니다.

```suggestion
-- the same c in two range partitions of 50000 rows, each partition 577 heap pages, about 18 times the 32 pages
```

### Existing unresolved comments

- 없음 (greptile 요약 코멘트만 있고 인라인 지적은 없음)
