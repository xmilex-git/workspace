# PR-9517 comments

## CUBRID/cubrid#9517 (event: REQUEST_CHANGES)

### Top-level

자동 커밋에서만 중간에 커밋하고, 끝난 테이블의 `ALTER`, `DROP` 이 바로 되는 것을 debug 빌드에서 확인했습니다. autocommit off, savepoint, 커밋 트리거, JDBC 의 holdable 커서는 develop 과 결과가 같습니다. HA 두 노드에서도 목록 문장이 도중에 실패하거나 끝난 테이블이 DROP 되는 경우에 원본과 복제본의 히스토그램이 같습니다.

막는 것은 취소입니다. 중간 커밋이 취소 표시를 지워서 `KILL QUERY` 를 받고도 끝까지 도는 경우가 있습니다.

문장 시간은 설명과 다르게 나왔습니다. 빈 테이블 1,000개에서 develop 과 번갈아 7번 잰 중앙값이 1.5초와 10.8초, `WITH NO HISTOGRAM` 은 0.5초와 6.2초입니다(release, 다른 작업이 함께 도는 장비). 커밋마다 로그를 디스크에 내리는 시간으로 보입니다. 설명의 9.7초와 9.9초는 지금 head 에서 잰 값인가요? 테이블마다가 아니라 앞 커밋에서 일정 시간이 지났을 때만 커밋하는 방법은 어떨까요?

### src/query/execute_statement.c:5417

develop 에서는 `KILL QUERY` 가 `tdes->interrupt` 를 켜면, 다음 테이블의 페이지 fix 가 그 표시를 보고 문장을 끝냅니다. 그런데 이 `tran_commit ()` 이 서버의 `logtb_clear_tdes ()` 에서 그 표시를 지웁니다. 테이블의 마지막 확인과 커밋 사이에 온 취소는 사라지고, 문장은 남은 테이블을 모두 돈 뒤 성공으로 끝납니다.

작은 테이블 700개에서 `KILL QUERY` 가 접수된 뒤 0.2초 넘게 더 돌다 성공한 경우가 develop 은 45번 중 0번, 이 PR 은 31번 중 6번입니다(debug 빌드). JDBC `Statement.cancel ()` 은 develop 도 40번 중 6번 놓치는데, 이 PR 은 18번 중 12번입니다. 이벤트를 찍은 빌드에서는 25번 중 11번이 "취소 → 커밋이 지움 → 다음 테이블" 순서였습니다.

커밋 뒤에 취소를 확인해 `ER_INTERRUPTED` 로 끝내야 하는 것으로 보입니다. 표시를 남기기만 하면 `stats_log_update_progress ()` 의 `heap_get_class_name ()` 이 먼저 읽고 오류를 버려서 그대로 돕니다.

### src/query/execute_statement.c:5410

전에는 `ON ALL CLASSES` 의 로그가 문장 끝에 있어서, 복제본은 그때까지 들어온 데이터로 통계를 만들었습니다. 이제는 첫 커밋과 함께 나가서, 문장이 도는 동안 들어온 행이 복제본 통계에 빠집니다.

두 노드에서 문장이 도는 중에 테이블 8개를 500행에서 1,000행으로 늘렸습니다. 복제본의 `#objects` 가 develop 은 모두 1000, 이 PR 은 모두 500 입니다. 목록 문장은 원본과 같습니다. 1시간 걸리는 DB 면 복제본 통계가 그만큼 오래된 값이 됩니다.

이 문장은 테이블 이름을 적지 않아 DROP 과의 순서 문제는 없습니다. 끝까지 간 경우에는 마지막 커밋과 함께, 도중에 실패하면 그때 쓰는 방법은 어떨까요?

## CUBRID/cubrid-testcases-private-ex#6198 (event: COMMENT)

### Top-level

debug 빌드에서 `cbrd_29401` 이 develop 은 10건 중 5건 실패하고 엔진 PR 은 모두 통과합니다. `cbrd_28653` 은 두 세션을 `--no-auto-commit` 으로 바꿔도 판정 5개가 그대로입니다.

취소하는 경우도 넣는 것은 어떨까요? 3번은 클라이언트를 `kill -9` 로 죽이는 경우라, 문장을 살려 둔 채 `KILL QUERY` 로 멈추는 경우는 보지 않습니다. 엔진 PR 에서 이 취소가 사라지는 경우가 있어 CUBRID/cubrid#9517 에 적었습니다.

`cbrd_29401` 은 `t_first` 가 `t_last` 보다 먼저 처리된다고 보고 있습니다. 그런데 CUBRID/cubrid#9557 과 함께 넣은 빌드에서는 `t_last` 가 먼저라, `ON ALL CLASSES` 를 쓰는 1 a 와 3 이 실패합니다(히스토그램 0행, 기대 2행). 그 PR 이 테이블 목록을 `_db_class` 질의로 만들기 때문입니다. 서버 이벤트 로그의 `UPDATE_STATISTICS` 로 순서를 읽어 뒤에 도는 테이블을 잡는 방법은 어떨까요?
