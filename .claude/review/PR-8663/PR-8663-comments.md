# PR-8663 post-ready comments

## CUBRID/cubrid#8663

Review event: COMMENT (commit_id 1d41976a2f0db968c130fed335c4d1d21374efbf). TLA+ 미완이라 Approve하지 않음. inline 코멘트 없음.

### top-level

넘침 처리를 다른 방식과 비교해 봤습니다. 리뷰용 release 빌드(head 1d41976a2f, merge-base 030b650ff7)를 SA 직렬로 돌렸고, max_agg_hash_size는 2M입니다. 300만 행 (k int, v int) 테이블에 select count(*), sum(c), sum(s) from (select k, count(*) c, sum(v) s from t group by k) x 를 실행해 서버 instructions:u를 쟀습니다. 결과 행은 모든 실행에서 develop과 같았습니다.

develop 대비 이 PR은 무작위 키 1만 그룹에서 -28.6%였습니다. 1.7만, 4만, 20만, 130만 그룹과 키 순서대로 들어오는 75만 그룹에서는 ±0.2% 안이었습니다. 1.7만 그룹 이상은 develop의 고유 비율 검사가 4,000행 시점에 해싱을 포기해서 파티션 경로까지 오지 않습니다.

포기 검사를 끄고 이 PR의 퇴출 경로를 태워 보면 1.7만 그룹 +40%, 4만 +70%, 20만 +63%로 develop보다 느렸습니다. 1.7만 키에 그룹을 168만 번 만들었다가 내보냈습니다. 포기 검사를 develop 그대로 둔 판단이 맞다고 봅니다.

PostgreSQL HashAgg처럼 넘친 뒤에는 새 그룹을 만들지 않고 새 키의 행을 그대로 파티션에 쓰는 방식도 리뷰용으로 만들어 재 봤습니다. 키가 섞인 입력에서는 develop보다 6~48% 적었지만, 키 순서 입력에서 +93%, 거의 고유한 키에서 +11%였습니다. 이 방식은 파티션 수를 그룹 추정치로 정하는데, 서버에는 그 값이 없습니다. 조인이 낀 블록이면 옵티마이저 추정이 크게 어긋나기도 합니다. 그래서 실행 중에 퇴출분이 다시 돌아오는지를 보고 파티션을 켜는 지금 방식이 맞다고 봅니다.

확인 부탁드립니다
- JIRA 첨부 design.md(S1 파티션 단위 넘침, S3 COUNT(DISTINCT) 재작성)와 test.md(재작성 시나리오)가 구현 전 설계를 담고 있습니다. JIRA 코멘트에 적어 주신 범위 변경에 맞게 첨부도 갱신해 주시면 좋겠습니다.
