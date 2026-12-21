# PR-5261 post-ready comments

## CUBRID/cubrid-testcases#5261

- review event: APPROVE
- commit_id: 902e0a928a36c4dc6ab85ec4aba40c8197bbec35
- inline comments: 없음

### body

새 Case 12, 13을 수정 전 optdebug 빌드(`f6cac31231`)와 최신 develop optdebug 빌드(`a06e9f5af5`)에서 돌려 봤습니다. 수정 전 빌드에서는 두 케이스 모두 병렬 질의가 `(1, -1)`을 빠뜨리고 `1002 1002`를 돌려주며 `no_parallel_scan` 짝은 맞습니다. develop 빌드에서는 두 파일이 `sql`, `sql_by_cci` 모두 답지와 같습니다. Case 12는 scan을 가진 XASL이 최상위가 아닐 때를, Case 13은 heap을 내보내며 `orderby_num()` 조건을 leader `VAL_DESCR`의 호스트 변수로 평가할 때를 봐서, CUBRID/cubrid#8262가 고친 경로를 기존 케이스와 다른 입력으로 지킵니다.

큰 파티션 축소는 16384행으로 줄이셔도 됩니다. 두 파일의 doubling insert 네 줄을 빼고 기본 Case 9를 `limit 16382, 5`로 바꾼 사본을 같은 두 빌드에서 돌렸는데, 큰 파티션은 117~121쪽이고 병렬로 도는 케이스는 지금과 같습니다(기본 Case 1, 3과 merge Case 5, 7만 직렬). 수정 전 빌드에서는 지금 틀리는 케이스가 모두 그대로 틀리고 기본 Case 9도 틀리며, develop 빌드에서는 모든 짝이 같습니다. develop optdebug에서 두 파일 시간은 19.0초, 11.6초에서 1.7초, 1.2초로 줄었습니다(CI에서는 지금 크기로 8.6초, 5.5초).
