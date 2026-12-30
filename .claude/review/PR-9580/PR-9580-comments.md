# PR 9580 comments (게시함, 2026-12-30)

## CUBRID/cubrid#9580, review 6556081288, head 589d777490
event: REQUEST_CHANGES

develop(23f22ad23)에 이 PR 을 합쳐 빌드하고 JDBC 로 확인했습니다. 새 연결의 PREPARE 와 첫 실행은 요청이 9.0 에서 7.0 으로 줄어 본문의 표와 같습니다(release). 연결을 8개씩 새로 맺으며 플랜 캐시 비우기와 ALTER TABLE 을 되풀이해도 틀린 결과와 오류가 없습니다(release 2,121회, debug 594회). `cbrd_29453` 은 develop 에서 6개가 실패하고 이 PR 에서 12개 모두 통과합니다. 기존 TC 5개와 `cbrd_29342` 도 통과합니다(debug).

확인 부탁드립니다:
- XASL_ID 로 바로 가는 길에 base 계획의 LIMIT 표시가 남아, develop 에서는 없던 재컴파일이 새 연결마다 생기는 경우가 있습니다. `execute_statement.c` 인라인에 재현 순서와 고친 코드를 적었습니다.
- `xasl_cache.c` 인라인은 아주 짧은 창에서만 생기는 일이라 막을 문제는 아닙니다.

### src/query/execute_statement.c:10398
develop 의 첫 실행은 고른 계획을 `do_prepare_select ()` 로 찾으면서 `limit_opt_unchecked` 와 `limit_opt_flags` 를 그 계획의 것으로 바꿉니다. 목록의 XASL_ID 로 바로 가면 두 값이 PREPARE 때 찾은 base 계획의 것으로 남습니다.
base 가 작은 LIMIT 으로 만든 MRO 계획이고 고른 계획에는 LIMIT 표시가 없으면, `db_execute_and_keep_statement_local ()` 이 base 의 표시로 LIMIT 을 검사합니다. 그래서 맞는 계획도 다시 컴파일하고, 다른 세션이 함께 쓰는 항목을 바꿉니다.

```sql
CREATE TABLE ord (id INT PRIMARY KEY, cust INT, stat INT, odate INT, pad VARCHAR (100));
INSERT INTO ord SELECT LEVEL, CASE WHEN MOD (LEVEL, 2) = 0 THEN 0 ELSE MOD (LEVEL, 2000) + 1 END,
  CASE WHEN MOD (LEVEL, 100) = 0 THEN MOD (LEVEL / 100, 20) + 1 ELSE 0 END, MOD (LEVEL * 7919, 100003), 'x'
  FROM db_root CONNECT BY LEVEL <= 40000;
CREATE INDEX i1 ON ord (cust);
CREATE INDEX i2 ON ord (stat, odate);
CREATE INDEX i3 ON ord (cust, odate, stat);
UPDATE STATISTICS ON ord WITH FULLSCAN;
-- SELECT id, pad FROM ord WHERE cust IN (?, ?) AND stat = ? ORDER BY odate LIMIT ?
```

JDBC 로 이렇게 실행했습니다. 한 연결이 (4, 6, 0, 10) 을 실행하고, `cubrid plandump -d` 뒤에 같은 PreparedStatement 로 한 번 더 실행합니다. 그다음 매번 새 연결로 (0, 4, 5, 10) 과 (0, 4, 5, 500) 을 번갈아 실행합니다. `plandump` 의 Recompiles 증가량입니다(release, develop 23f22ad23 과 이 PR 을 거기에 합친 빌드).

| 새 연결 | 1 (LIMIT 10) | 2 (500) | 3 (10) | 4 (500) | 5 (10) | 6 (500) | 7 (10) |
|---|---|---|---|---|---|---|---|
| develop | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 이 PR | 0 | 1 | 1 | 1 | 1 | 1 | 1 |

결과 행은 같습니다. csql 한 세션에서 같은 이름을 LIMIT 10, 500, 500, 10 으로 EXECUTE 해도 develop 은 0번이고, 이 PR 은 두 번째 세션부터 매번 2번 다시 컴파일합니다.
XASL_ID 와 함께 그 계획의 LIMIT 표시를 기억했다가 `db_bind_variant_switch ()` 에서 되돌려야 하는 것으로 보입니다. 아래처럼 고친 빌드에서는 두 경우 모두 0번이고, 새 연결의 요청 수도 7.0 그대로입니다. 목록으로 받은 XASL_ID 는 표시가 없는 계획의 것이라 0 으로 두면 됩니다.

```diff
 /* histogram_cl.hpp, struct bind_watch_state */
+  int variant_limit_flags[BIND_VARIANT_MAX_COMPILES];
 /* db_bind_variant_remember () */
   ws->id_known[ws->cur_variant] = true;
+  ws->variant_limit_flags[ws->cur_variant] = PT_IS_QUERY (statement) ? statement->info.query.limit_opt_flags : 0;
 /* db_bind_variant_switch (), 아는 XASL_ID 로 바꾸는 분기 */
   ws->cur_variant = variant;
+  if (PT_IS_QUERY (statement))
+    {
+      statement->info.query.limit_opt_flags = ws->variant_limit_flags[variant];
+    }
+  statement->flag.limit_opt_unchecked = 0;
```

### src/query/xasl_cache.c:3499
base 항목을 다시 컴파일하면 `xcache_insert ()` 가 `bind_dir` 를 옛 항목에서 떼어 새 항목에 붙입니다. 그 사이에 여기로 온 계획은 `base->bind_dir` 가 NULL 이라 XASL_ID 를 적지 못합니다. 밀려났다가 다시 만들어진 계획이면 목록에는 밀려난 XASL_ID 가 남습니다.
그 자리에 지연을 넣은 debug 빌드에서 만들어 보았습니다. 그 뒤의 새 연결 10개가 모두 옛 XASL_ID 를 받아 실행에 한 번 실패하고 다시 골랐습니다. 요청은 연결마다 7회로, 정상일 때는 3회입니다. 결과는 맞고, 그 계획이 다시 캐시에 들어올 때까지 이어집니다.
실제 창은 아주 짧아서 막을 문제는 아닙니다. `bind_dir` 가 NULL 이고 base 가 다시 컴파일되는 중이면 `xcache_bind_variant ()` 처럼 잠깐 쉬고 다시 찾는 것은 어떨까요?

## CUBRID/cubrid-testcases-private-ex#6281, review 6556081439, head a2d0656c38
event: APPROVE

debug 빌드로 돌렸습니다. `cbrd_29453` 은 develop(23f22ad23)에서 새 세션을 보는 6개가 실패하고, CUBRID/cubrid#9580 을 합친 빌드에서는 12개 모두 통과합니다. 실패한 6개는 모두 목록 요청 1번, PREPARE 2번이고 결과와 스캔은 맞습니다.

엔진 PR 에 남긴 LIMIT 재컴파일을 고치실 때, 그 순서(LIMIT 10 과 500 을 새 연결마다 번갈아 실행하고 Recompiles 가 늘지 않는지)를 이 케이스나 `cbrd_29342` 에 더하는 것은 어떨까요?
