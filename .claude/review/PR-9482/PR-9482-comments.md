# PR #9482 게시용 코멘트 (게시함: review 6493172574, 2026-12-24)

## CUBRID/cubrid#9482
리뷰 이벤트(메타데이터): COMMENT, commit `819db0fec9`

### 본문

develop `6249fbd` 와 이 PR 의 CI debug 빌드로 비교했습니다. develop 은 기본 키 `SELECT` 20번에 분할 식을 20번, `UPDATE` 20번에 40번 풉니다. 이 PR 은 캐시가 찬 뒤에는 둘 다 0번입니다. 겹친 조인, 트리거, PL 함수, 파티션 DDL, 시간대 변경을 섞은 SQL 의 출력은 두 빌드가 같았습니다.

`max_plan_cache_entries=-1` 로 돌려도 잠금 assert 는 걸리지 않았습니다. 온라인 인덱스 생성(유니크 위반으로 실패하는 경우 포함)과 세션 강제 종료를 DML 에 섞어 45초 돌렸을 때도 서버는 죽지 않았고, 다른 파티션에 들어간 행도 없었습니다.

### src/query/partition.c:125

캐시 항목은 푼 식을 32개까지 쥐고, DDL 이나 서버 종료 때만 놓습니다. 식 하나는 `XASL_UNPACK_INFO` 만 4,152바이트입니다.
파티션 2개인 테이블 320개를 세션 1개로 한 번, 16개로 네 번 `UPDATE` 했습니다(debug 빌드, `use_system_malloc=yes`). 서버 메모리(RssAnon)가 develop 은 28MB, 이 PR 은 131MB 늘었습니다. 테이블 하나에 약 330KB 를 더 쥡니다.
필터 조건 캐시는 `max_filter_pred_cache_entries`(기본 1000)로 개수를 제한합니다. 분할 테이블이 많은 DB 를 생각하면 여기도 자리 수를 줄이거나 상한을 두는 것은 어떨까요?
