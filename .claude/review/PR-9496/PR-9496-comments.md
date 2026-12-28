# PR #9496 코멘트

## CUBRID/cubrid#9496 (event: APPROVE)

키를 넣지 않는 커버링 스캔은 이제 키 버퍼를 꺼내지 않습니다. release 빌드에서 커버링 점 조회 100번에 꺼낸 키 버퍼가 develop 은 100개, 이 PR 은 0개입니다. 서버 명령어는 문장당 약 830개(1.1%) 줄었고, 버퍼를 쓰는 조인은 0.1% 안에서 같습니다.

파일이 없는 목록이 지나는 자리(되감기, 다음 구간, 파티션 이동, CONNECT BY, 병렬 스캔)를 따라가 보고, 질의 약 100개를 debug 와 release 에서 develop 과 비교했습니다. 결과 행은 모두 같습니다. 버퍼 할당을 일부러 실패시키면 키를 넣는 문장만 `-3` 으로 끝나고, 그 뒤의 질의는 정상으로 답합니다.

PR 본문의 TC 경로가 `sql/_13_issues/_26_2h` 로 적혀 있는데, 파일은 `sql/_36_guava/cbrd_29363` 에 있습니다. 머지 전에 본문만 맞춰 주시면 좋겠습니다.

`src/query/list_file.c:2441`

NIT: 이 함수를 부르는 곳은 `btree_dump_curr_key ()` 하나이고 늘 `QFILE_FLAG_USE_KEY_BUFFER` 를 넘깁니다. `flag` 를 빼고 `TEMP_FILE_MEMBUF_KEY_BUFFER` 로 바로 만드는 것은 어떨까요?

## CUBRID/cubrid-testcases#5403 (event: APPROVE)

Case 2, 3, 4 가 키가 하나도 없던 목록의 되감기와 다음 구간 이동을 지나고, Case 9 의 트레이스에서 커버링 스캔인 것도 확인했습니다. 같은 SQL 을 develop 과 엔진 PR 의 debug, release 빌드에서 돌렸고 출력이 같습니다.
