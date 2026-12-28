# 올린 코멘트

## CUBRID/cubrid-testcases-private-ex#6178 (event: APPROVE)

### top-level
develop `531e34d0c7` release, debug 빌드에서 9개 검사가 모두 OK 입니다. 본문 한계에 적어 주신 "복사를 끈 빌드"도 같은 커밋의 debug 로 만들어 돌려 봤습니다. 검사 2~4, 6~9 가 모두 NOK 입니다(검사 6: 6186 / 186, 검사 9: 6372 / 334). 스냅숏이 볼 수 없는 버전을 복사본에서 그대로 돌려주게 만든 빌드에서는 검사 7, 8 만 NOK 이고, K2 에서 QN, QP 가 6300행을 돌려줍니다(QS 는 6000행).

세션 종료 쪽에 한 줄 제안 남깁니다.

### shell/_40_guava/cbrd_27041/cases/cbrd_27041.sh:292
`end_session 3` 은 fd 3 을 닫아 쓰는 세션에 EOF 를 보냅니다. 그런데 이 줄의 csql 은 `exec 3> writer.fifo` 뒤에 떠서 fd 3 을 물려받습니다. 그래서 셸이 fd 3 을 닫아도 쓰는 세션은 EOF 를 받지 못하고, `wait_until 60` 을 다 채운 뒤 `kill -9` 로 끝납니다.
develop `531e34d0c7` 에서 이 줄에 `3>&-` 를 넣으면 release 93초 -> 23초, debug 98초 -> 22초이고, 9개 검사는 그대로 OK 입니다. 이렇게 바꾸는 것은 어떨까요?
(suggestion: 292행 끝에 `3>&-`)

## CUBRID/cubrid-testcases#5412 (event: APPROVE)

### top-level
Case 13 의 두 질의 모두 `_db_serial` 스캔이 CBRD-28684 의 조건 때문에 복사본을 쓰지 않는 것을, 스캔을 열 때 값을 찍는 빌드로 확인했습니다. develop `531e34d0c7` 에서 `sql` release, debug 와 `sql_by_cci` release 모두 통과합니다.

### sql/_36_guava/cbrd_27041/cases/cbrd_27041.sql:29
지금 develop 의 실행 계획을 보면 `db_serial` 뷰가 파생 테이블로 남아서, Case 13 의 조인은 힙이 아니라 뷰의 결과를 바깥 입력으로 읽습니다. "db_serial 이 outer" 인 모양을 보려면 174, 175행이 `_db_serial` 을 직접 읽는 것은 어떨까요?
그렇게 바꾼 사본은 release, debug 모두 지금 답지 그대로 통과합니다.
