# PR-9517 comments, round 2

## CUBRID/cubrid#9517 (event: REQUEST_CHANGES, head d5a0c88978)

### Top-level

지난번에 적은 것은 고쳐진 것을 확인했습니다. 문장이 도는 중에 `KILL QUERY` 와 JDBC `Statement.cancel ()` 을 40번씩 보냈는데 사라진 취소가 없습니다(debug 빌드). 빈 테이블 1,000개의 시간은 develop 과 번갈아 11번 잰 중앙값이 1.22초와 0.94초입니다(release). 도중에 실패한 `ON ALL CLASSES` 도 HA 노드 하나에서 문장 로그가 하나 남습니다.

막는 것은 하나입니다. `ON ALL CLASSES` 의 마지막 순서 테이블이 도중에 지워지면, 문장을 끝내는 커밋이 로그를 쓰지 않고 앞 커밋도 기다리지 않습니다. 아래에 적었습니다.

### src/communication/network_interface_cl.c:6983

마지막 테이블은 문장을 끝내는 커밋에 맡깁니다. 그런데 그 테이블이 도중에 지워지면 `continue` 로 건너뛰어서, 끝 커밋의 트랜잭션에는 로그가 하나도 없습니다(`tail_lsa` 가 NULL). 그러면 `log_commit_local ()` 은 문장 복제 로그를 쓰지 않고, 앞 커밋들의 로그가 디스크에 닿기를 기다리지도 않습니다. `WITH NO HISTOGRAM` 쪽 반복문(6831)도 같은 구조입니다.

HA 노드 하나에서 문장이 도는 중에 마지막 테이블을 `DROP` 하면, 문장은 성공하는데 `update statistics on all classes` 로그가 없어 복제본에는 이 문장이 가지 않습니다. develop 에는 있습니다. HA 없이 문장이 성공한 직후 서버를 `kill -9` 하면 6번 중 3번, 방금 커밋한 테이블의 히스토그램이 복구 뒤에 없습니다(둘 다 debug 빌드).

`xtran_server_commit_within_statement ()` 가 `log_append_empty_record ()` 를 부르는 것처럼, 중간에 커밋한 문장이면 끝 커밋에서도 빈 로그를 먼저 쓰는 것은 어떨까요? 그렇게 고친 시험 빌드에서는 문장 로그가 남고 히스토그램도 모두 남습니다.

## CUBRID/cubrid-testcases-private-ex#6198 (event: APPROVE, head 203c1759f0)

### Top-level

debug 빌드에서 `cbrd_29401` 과 `cbrd_28653` 이 엔진 PR 에서 모두 통과합니다. `cbrd_29401` 은 develop 에서 1 a, 1 b, 2 a, 2 b, 3, 5 b 가 실패하고, 엔진 PR 의 앞 head(533f8f4515)에서는 새로 넣으신 5 a 와 6 이 실패합니다. 이벤트 로그에서 순서를 읽는 부분도 CUBRID/cubrid#9557 이 들어간 빌드에서 맞게 돕니다.
