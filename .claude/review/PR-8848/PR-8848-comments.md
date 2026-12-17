# PR-8848 post-ready comments

## CUBRID/cubrid#8848 (engine) -- event: REQUEST_CHANGES, commit_id 0fa652db67d505f8702a65baa6a342cdc8c8376f

### top-level

OOS head VPID를 heap 페이지에서 바로 모아 `pgbuf_read_ahead` 로 넘기는 흐름 확인했습니다. optdebug 빌드에서 삭제 행, ALTER 뒤 두 repr, 파티션, 상관 서브쿼리, NL 조인, EXISTS, ROWNUM 쿼리 14개를 develop(7f707af0ce)과 비교했고 결과는 같았습니다. 그런데 read-ahead로 얻는 것이 없는 쿼리 쪽 비용이 늘어서 인라인으로 남겼습니다.

### src/query/scan_manager.c:6345

`armed` 동안 scan이 fix한 페이지마다 `heap_oos_page_has_oos_record` 가 모든 slot을 한 번 더 훑습니다. arming 조건은 `is_fixed == 0` 인 컬럼 하나뿐이라, OOS 레코드가 끝내 나오지 않는 일반 테이블은 스캔 끝까지 이 검사를 합니다.
release SA, `t_plain(id INT, name VARCHAR(64))` 2M행에서 `SELECT COUNT(*) FROM t_plain WHERE name LIKE '%zz%'` 직렬 스캔 한 번의 instructions:u 가 develop 0.757G, 이 PR 1.008G, 이 PR + `oos_read_ahead_pages=0` 0.759G 입니다. 5회 실행 합 wall time(3회씩)은 develop 0.321s(0.298-0.346), 이 PR 0.356s(0.355-0.407), off 0.289s(0.275-0.290) 였습니다.
PR 본문에는 non-OOS 테이블은 건너뛴다고 되어 있는데 이 경로는 건너뛰지 않습니다. scan이 이미 읽는 레코드의 `OR_RECORD_HAS_OOS` 로 enable 하거나, 선언 크기로 OOS가 될 수 없는 컬럼(`VARCHAR(64)`)은 후보에서 빼는 것은 어떨까요?

### src/query/scan_manager.c:6320

OOS 테이블에서 조건이 OOS가 될 수 없는 컬럼만 읽으면 enable 뒤 window마다 heap 페이지를 한 번 더 fix하고 레코드 VOT를 읽지만 `n_vpids` 는 계속 0입니다.
`t_oos(id INT, name VARCHAR(64), pad BIT VARYING, doc BIT VARYING)` 50k행(doc 5000바이트, OOS)에서 `SELECT COUNT(*) FROM t_oos WHERE name LIKE '%zz%'` 한 번의 instructions:u 가 develop 0.089G, 이 PR 0.115G, off 0.090G 입니다.
힌트를 한 페이지도 내지 못한 window가 이어지면 read-ahead를 끄는 것은 어떨까요?

## TC PRs #4587 / #5287 -- no review (no changed files)

## Existing comments
- greptile 4915023258 (unconditional latch on future pages): not re-posted.
