# PR-4951 post-ready comments

## CUBRID/cubrid-testcases#4951

- review event: Approve
- commit_id: bdfbfd829742840818c5aa1ad691ebec61b655b8
- inline: 없음

### top-level body

Case 2 ~ 4 의 결과값을 데이터에서 계산해 보았습니다. CTE 가 1, 2, 4 를 5, 10, 5행으로 내므로 Case 2 는 25 / 100 / 25, Case 3 은 125 / 1000 / 125, Case 4 의 bind 1 은 25 한 줄이 되고, 답안과 같습니다. 이전 실행의 CTE 결과가 남거나 두 번 채워지면 이 숫자들이 바뀌니 재실행 결함을 잡을 수 있다고 봤습니다.

작성자분이 쓴 빌드(2997, 3266, 3331)에는 CUBRID/cubrid#9133 이 없어서, 9133 이 들어간 최신 develop 67d510a07b optdebug 에서 이 PR 을 develop 에 머지한 상태(edf93e749)로 _13_issues/_26_2h 전체를 돌렸습니다. 269건 모두 통과했고 core 는 없었습니다. cubrid-testtools#820 이 들어간 CTP 로 sql_by_cci 도 이 파일에 돌렸는데, .answer_cci 없이 .answer 와 같았습니다.

Case 3 은 이 TC 에 그대로 두는 것이 맞다고 봅니다. 두 CTE 를 첫 job 전에 차례로 돌리는 qexec_execute_ctes_first () 는 #8556 이 이 이슈를 고치려고 넣은 경로입니다. 또 #9133 이후에는 문장 끝에 executor 를 지울 때 child executor 가 있으면 한 번 더 트리를 도는데, Case 3 은 CTE 본문 두 블록에 child executor 를 두고 캐시 플랜을 세 번 돌리므로 그 경로도 매번 지납니다.

이 PR 이 머지되면 cbrd_28247_derived_table.sql 을 Case 5 로 옮기는 후속 PR 을 열겠습니다. 승인합니다.
