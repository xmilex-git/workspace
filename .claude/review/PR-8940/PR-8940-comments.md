# PR #8940 게시용 코멘트

## 엔진 PR CUBRID/cubrid#8940 (head `9f22d395f8`)

리뷰 이벤트: Request changes

### 상위 코멘트

헤더 길이가 바뀌는 update의 redo를 본문끼리 맞춰 XOR하고, 읽는 쪽 5곳이 플래그로 되돌리는 흐름을 따라가 봤습니다. optdebug와 release 빌드에서 kill -9 뒤 복구된 행과 flashback 결과가 기대한 값과 같았고, optdebug에서는 develop이 쓴 로그도 이 PR이 복구했습니다. 이전 바이너리는 새 로그에서 `log_rv_get_unzip_log_data` FATAL로 기동을 거부했습니다. 다만 길이가 바뀌는 update 가운데 한 모양에서 로그가 develop보다 늘어나 인라인으로 남겼습니다.

### 인라인 `src/transaction/log_append.cpp` line 807 (RIGHT)

헤더 길이가 다르면 이 분기는 늘 본문 시작점끼리 XOR하는데, 바뀐 가변 컬럼이 헤더가 늘어난 만큼 줄어드는 update에서는 redo가 develop보다 커집니다. 100자 `VARCHAR` 10개, 2,000행 테이블을 vacuum한 뒤 `update t set f9 = substr(f9, 1, 84)`를 하면 행당 로그가 develop 9506a1b8e2 에서 1,313바이트, 이 PR 에서 2,130바이트입니다. 15자 `f9`를 `''`로 바꾸면 1,161 -> 2,074바이트입니다(release, optdebug 같음).
헤더가 16바이트 늘고 `f9`가 16바이트 줄면 그 뒤의 본문이 이전 레코드와 같은 자리에 와서 `log_diff`로는 0이 되는데, 본문 시작점끼리 맞추면 그 부분이 16바이트 어긋납니다. JIRA AC2와 PR 본문의 "늘어난 경우는 없습니다"와 맞지 않습니다.
두 방식으로 XOR한 결과 중 0이 아닌 바이트가 적은 쪽을 남기고 지금 플래그로 어느 쪽인지 표시해야 하는 것으로 보입니다. 이 방식은 읽는 쪽 복원, 이전 형식 로그 읽기, 로그 크기 조건을 모델로 확인했을 때 모두 통과했습니다.

## TC PR CUBRID/cubrid-testcases-private-ex#5446 (head `1d7374974b`)

게시 안 함 (P19, orchestrator 결정 4). soheejung-cs의 12-04 리뷰가 아직 반영되지 않았고, AC2 케이스는 엔진 수정 뒤에 정해집니다.

## TC PR CUBRID/cubrid-testcases#4716

리뷰 없음: 변경 없는 draft, 머지 때 닫음.

## 기존 스레드

- greptile `log_compress.c:225` 정렬 지적은 `9f22d395f8`에서 고쳐졌습니다. 새 코멘트를 달지 않습니다.
