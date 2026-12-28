# PR #9157 post-ready comments

## CUBRID/cubrid#9157 (engine) - event: APPROVE, commit_id e32df6520376438bfce69a725d351f9b90c3d970

### top-level body

상관 파생 테이블이나 상관 부질의 안의 해시 조인을 워커가 자기 클론에서 돌리도록, 해시 조인 게이트 세 곳을 블록 자신의 구동 스캔에만 걸리게 옮긴 변경으로 이해했습니다. debug 빌드(CS, `test_mode=yes`)에서 JIRA Q1~Q3 모두 바깥 `ix_o27205` 스캔이 `parallel workers: 4` 로 돌고 결과는 develop 직렬과 같습니다. dptr 안에 `parallel(4)` 나 `no_parallel_hash_join` 을 직접 준 경우도 바깥 스캔은 병렬이고 결과가 같았고, `_13_issues/_26_2h` 와 `_36_guava/cbrd_27205`, `cbrd_28345` 를 돌렸을 때 `cbrd_28837` 은 수정 전 NOK, 수정 후 OK 였습니다.

### inline: src/query/parallel/px_scan/px_scan_checker.cpp:888 (RIGHT)

이제 워커가 dptr 의 해시 조인을 돌리는데, 그 통계가 SHOW TRACE 에 나오지 않습니다. 워커는 끝날 때 `merge_xasl_tree ()` -> `xasl_merge_stats ()` 로 클론의 `xasl_stats` 와 `spec_list->s_id.scan_stats` 만 리더 XASL 에 합치고 `proc.hashbuild.stats` 와 `s.hash_probe_node.stats` 는 옮기지 않아서, JIRA Q1 에서 develop(직렬)은 `HASH BUILD #1 (... rows: 4, ...)`, `RUNTIME FILTER (keys: 4, rows: 500, dropped: 499)`, `hash_probe (readrows: 1, rows: 4)` 를 찍는데 이 PR 빌드는 `rows: 0`, `RUNTIME FILTER` 줄 없음, `hash_probe` 모두 0 입니다. 질의 결과는 같고 filter 도 워커 안에서 동작합니다(`perf record` 에서 `eb_rtf_kid` 가 워커 스레드 4개에 모두 찍힘). 이 PR 이 연 경로에서만 생기는 출력이니, `xasl_merge_stats ()` 에서 두 통계도 같은 mutex 아래 리더 노드로 합치도록 이 PR 에서 같이 고치면 어떨까요? 리뷰하면서 만든 모델에서도 그렇게 합치는 쪽은 검사를 통과했습니다. 직렬 trace 는 마지막 실행의 build 를 보여 주니, 워커 값을 더할지 한 워커 값을 보일지도 정해 주시면 좋겠습니다.

## CUBRID/cubrid-testcases#4977 - event: COMMENT, commit_id 64b29fe97e5bc057d74596056fd941b68986974a

### inline: sql/_13_issues/_26_2h/cases/cbrd_28837.sql:45 (RIGHT)

워커가 돌린 해시 build/probe 통계가 trace 에 합쳐지지 않는 것은 엔진 PR 에서 고쳐 달라고 요청했습니다. 지금 answer 는 그 상태(병렬 질의의 trace 에 `RUNTIME FILTER` 줄이 없는 것)를 그대로 담고 있고 이 주석도 `rows 0` 을 전제로 하니, 엔진 수정이 들어간 뒤 주석과 answer 를 다시 맞추면 좋겠습니다.

## CUBRID/cubrid-testcases-private-ex#5726 - no review (변경 파일 없음)
