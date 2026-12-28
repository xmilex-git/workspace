# PR-4803 post-ready comments (round 2)

## CUBRID/cubrid-testcases#4803

- review event: Approve
- commit_id: b0fc5120e10da7766e783c751f58fa90b9f4c44c
- inline: 없음 (1라운드 두 스레드는 작성자가 반영 답을 달았고, 새 지적 없음)

### top-level body

b0fc5120e 에서 hash join 머리말과 Case 9 주석, plcsql Case 13 의 `r_sql` 거절 본문이 바뀐 것을 확인했습니다.

새 머리말 문장대로 답지의 병렬 질의에는 `HASH BUILD` 아래 줄과 `SCAN (hash_probe: #?)` 바로 위 `t_big` 스캔에 `(parallel workers: ?)` 가 있고, 직렬로 남는 Case 5 에는 둘 다 없습니다. Case 13 은 이제 검사가 빠지면 `r_sql(1)` 이 4 대신 14 로 나와 답지와 갈립니다.

최신 develop c2e6cf9f2a optdebug 에서 `sql/_36_guava/cbrd_27299` 를 `sql` 과 `sql_by_cci` 로 한 번씩 돌렸고, 둘 다 6/6 이 답지와 같았고 core 는 없었습니다. 승인합니다.
