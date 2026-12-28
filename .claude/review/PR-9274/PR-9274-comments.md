# PR #9274 post-ready comments

Event and target are metadata; only the body below the line is posted.

## CUBRID/cubrid#9274 (engine)

- event: APPROVE
- commit_id: 80371d1220c51562fc1c8bd3d2be3e754aedeee8
- inline comments: none

---

`file_collect_data_sectors ()` 가 full table 을 먼저 모으고 스캔 쪽 정렬을 뺀 것 확인했습니다. 페이지 비트맵을 읽는 곳은 `scan_heap_next_listed_page ()` 와 병렬 쪽 `input_handler_heap::init_on_main ()`(`ftab_set::split ()` 의 연속 구간, granule) 둘이고, 둘 다 앞에서부터 차례로 읽습니다. 이 배열에 `bsearch` 를 거는 곳도 없습니다. 두 표를 도는 동안 ftab 페이지는 한 번에 하나만 쥐므로, 순서를 바꿔도 latch 순서는 그대로입니다.

release 빌드(develop `075eb7beb7` / 이 PR 을 병합한 `25f142c71f`)에서 따로 재 봤습니다. 16 KB 페이지, 행 928 B 이고, 수치는 `select id from <표> limit 1` 1,000회의 `instructions:u` 3회 중앙값입니다.

- 단조로 자란 `m`(1,850,000행, 1,928섹터): 1.905G -> 1.861G 이고, 전체 행을 읽는 순서까지 develop 과 같았습니다.
- `f` 960,000행 -> `t` 1,920,000행 -> `drop table f` -> `t` 960,000행 추가로 만든 `t`(3,000섹터): 3.099G -> 1.989G 입니다. 첫 행은 develop 2007576, 이 PR 1 이고, 2,880,000행을 정렬해 맞춰 보면 다른 줄이 없습니다.
- 같은 `t` 를 `cubrid diagdb -d 1` 로 보면 이 PR 의 읽는 순서는 full table 구성요소마다 VSID 오름차순인 2구간(1,008 + 1,992섹터)이라, 디스크를 흩어 읽는 쪽으로 돌아가지는 않습니다.
- `t` 를 optdebug CS 서버에서 `/*+ PARALLEL(4) */`(`parallel workers: 4`)와 `/*+ NO_PARALLEL_SCAN */` 로 읽은 count, sum, min, max 도 develop 과 같았고, 서버 로그에 assert 는 없었습니다.

하나만 부탁드립니다. CBRD-28753 의 Specification Changes 가 "None. 질의 결과·오류는 바뀌지 않고 실행 시간만 바뀐다" 로 되어 있는데, 일부 힙에서 `ORDER BY` 없는 순차 스캔의 행 순서가 바뀐다는 점(PR Remarks 의 부수 변화)을 그 칸에도 한 줄 적어 두시면 좋겠습니다.

## CUBRID/cubrid-testcases#5131, CUBRID/cubrid-testcases-private-ex#5882

No review: both carry only the bot's initialization commit (0 changed files); the bot closes them when the engine PR merges.
