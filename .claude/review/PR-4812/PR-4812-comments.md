# PR #4812 post-ready comments

## CUBRID/cubrid-testcases#4812 (head `015c3e8269`)

- review event: COMMENT (오케스트레이터 결정 2026-12-08: 같은 꼴 5개는 이 PR 에서 고침)
- inline: 없음

### top-level body

87306c1 부터 가장 안쪽 인덱스 조회는 OID 묶음을 읽는 동안 heap 페이지를 쥔 채 sleep 하고, 상관 부질의가 있는 블록은 그 전처럼 행마다 페이지를 놓습니다. 그래서 sleep 을 상관 부질의로 옮기면 다른 세션의 DML 이 87306c1 이전처럼 SELECT 도중에 끝납니다. optdebug 빌드 두 개(87306c1 직전 11.5.0.3256-087079f, 87306c1 11.5.0.3257-87306c1)에서 각 TC 의 준비 문장을 한 세션으로 돌린 뒤, sleep 문장과 다른 클라이언트의 DML 을 TC 의 MC sleep 간격(없으면 0.3초)을 두고 두 세션으로 보내 DML 이 기다린 시간을 쟀습니다. isolation 도구로는 돌리지 않았습니다.

| TC | 3256 원래 문장 | 3257 원래 문장 | 3257 이 PR 문장 |
|---|---|---|---|
| select_delete_01 | 0.0초 | 2.0초 | 0.0초 |
| select_delete_02 | 0.0초 | 1.7초 | 0.0초 |
| select_delete_03 | 0.0초 | 1.7초 | 0.0초 |
| select_delete_09 | 0.0초 | 1.7초 | 0.0초 |
| update_select_22 | 0.0초 | 29.0초 | 0.0초 |
| select_select_incrdecr_09_3 | 0.0초 | 1.7초 | 0.0초 |
| select_update_incrdecr_05_1 | 0.0초 | 3.7초 | 0.0초 |

7개 모두 결과 값은 원래 문장과 같고, trace 의 인덱스 접근도 같습니다. SLEEP 은 부질의 결과 캐시를 쓰지 않아 행마다 sleep 합니다.

같은 꼴로 3257 에서 DML 이 SELECT 의 스캔이 끝날 때까지 기다리는 TC 가 5개 더 있습니다. sleep 이 든 SELECT 뒤에 다른 클라이언트가 DML 을 보내는 isolation TC 171쌍을 같은 방식으로 재서 찾았고, 아래 숫자는 TC 의 실제 sleep 값과 간격으로 다시 잰 것입니다. 이 TC 들은 DML 이 SELECT 가 끝나는 시점과 거의 같이 끝나서 answer 순서가 그때그때 정해지고, "C2 쿼리 도중 C1 커밋" 시나리오가 돌지 않습니다. 이 PR 에 같은 변경으로 같이 넣어 주세요. 넣으면 다시 보고 승인하겠습니다.

| TC (`_01_ReadCommitted/`) | sleep 문장 -> 다른 클라이언트 DML | 3256 원래 | 3257 원래 | 3257 상관 부질의 |
|---|---|---|---|---|
| function/information_function/insert_insert_lastinsertid_03 | `INSERT INTO t1 (col,tag) SELECT col, tag FROM t1 WHERE t1.id = 1 and sleep(2)=0` -> `INSERT INTO t1 (col,tag) VALUES('abcd','I')` | 0.0초 | 1.7초 | 0.0초 |
| index_column/common_index/basic_sql/update_select_11 | `select *, sleep(5) from t1 where id>0 order by id` -> `update t1 set col='aaa' where id=6` | 0.0초 | 28.0초 | 0.0초 |
| index_column/common_index/basic_sql/update_select_13 | `select *, sleep(5) from t1 where id>0 order by id` -> `update t1 set id=6 where id=5` | 0.0초 | 28.0초 | 0.0초 |
| primary_key_column/basic_sql/update_select_11 | `select *, sleep(5) from t1 where id>0 order by id` -> `update t1 set col='aaa' where id=6` | 0.0초 | 28.0초 | 0.0초 |
| primary_key_column/basic_sql/update_select_13 | `select *, sleep(2) from t1 where id>0 order by id` -> `update t1 set id=7 where id=6` | 0.0초 | 10.0초 | 0.0초 |

상관 부질의 형태는 이 PR 과 같게 `sleep(N)` 을 `(select sleep(N) from db_root where coalesce(t1.id, 0) is not null)` 로 바꾼 것입니다.
