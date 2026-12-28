# PR #9157 post-ready comments (r2)

## CUBRID/cubrid#9157 (engine) - no new review; r1 APPROVE 6294604431 stands

### reply to thread 4884447332 (author reply 4907787563), px_scan_checker.cpp:888

확인했습니다. b965baeaee debug 빌드(CS)에서 JIRA Q1~Q3 병렬 trace 의 `HASH BUILD`, `RUNTIME FILTER`, `hash_probe` 줄이 `parallel(0)` 과 값까지 같았습니다. 같은 문장을 `recompile` 없이 이어 돌리면 바깥 행이 없는 실행(`o.k <= 0`)은 `rows: 0` 에 filter 줄이 없고, `i27205` 에서 k2 마다 한 행을 지운 뒤에는 `rows: 3` 으로 직렬과 같았습니다. 두 리셋을 뺀 빌드에서는 같은 순서가 `rows: 4` 를 그대로 찍어서, 최종 정리의 리셋이 이 차이를 만든다는 것도 확인했습니다. 해시 trace answer 가 있는 sql 디렉터리 31개(419건)도 이 빌드에서 모두 OK 였습니다.

## CUBRID/cubrid-testcases#4977 - event: APPROVE, commit_id 0180977fb02a5c2299f762871ceb0bce9355966c

### top-level body

갱신된 answer 로 b965baeaee debug 빌드에서 `_13_issues/_26_2h` 를 돌려 `cbrd_28837` 이 OK 인 것을 확인했습니다.

### reply to thread 4884447525 (author reply 4907787681), cases/cbrd_28837.sql:45

주석과 answer 모두 확인했습니다. 병렬 질의 trace 에 `RUNTIME FILTER` 줄과 Case 5 의 `method: hybrid`, spill 줄이 들어갔고, b965baeaee debug 빌드에서 `cbrd_28837` 이 OK 였습니다.

## CUBRID/cubrid-testcases-private-ex#5726 - no review (변경 파일 없음)
