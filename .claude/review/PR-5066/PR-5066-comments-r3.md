# PR #5066 post-ready comments (3차, 2026-12-17 게시 완료: 리뷰 6383521433 APPROVED)

1차 `PR-5066-comments.md`, 2차 `PR-5066-comments-r2.md`.

## CUBRID/cubrid-testcases#5066

- event: APPROVE
- commit_id: 9b53c52e5b7481e7368e1cf813b79420568e7b4d

### top-level body

`9b53c52e5b` 를 develop ac6dd56b 의 optdebug, release 빌드에서 `sql` 로, optdebug 빌드에서 `sql_by_cci` 로 돌려 보았고 모두 통과했습니다.
수정 전 d4385858be 를 optdebug 로 빌드해 Case 11 만 따로 돌리면, trace 없는 병렬 질의가 33333, 66669 를 내고 (`parallel(0)` 은 100000, 2) 이어진 trace 실행은 `parallel_scan::task::initialize` 에서 `partition_prune_spec` 을 거쳐 `pruningset_to_spec_list` assert 로 세 번 모두 종료합니다.
같은 빌드에서 예전 순서(Case 3, 4 다음 Case 6 recompile)는 Case 6 에서 `scan_reset_scan_block` SIGSEGV 로 종료하고 이 assert 에는 닿지 않습니다.
Case 13 도 같은 빌드에서 병렬 질의가 k=0 한 행만 내고 `parallel(0)` 은 0, 2, 3, 5 를 냅니다.
