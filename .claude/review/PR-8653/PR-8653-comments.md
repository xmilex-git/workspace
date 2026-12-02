# PR-8653 post-ready comments

## CUBRID/cubrid#8653 (engine)

- Review event: Approve
- commit_id: 802149e07cf2f7f1b849d2051b089b7b323ed26a
- TC PR: 없음 (`tc/pr-8653` 브랜치가 없어 TC 리뷰는 올리지 않는다)
- 기존 스레드: hornetmj 4674379614, greptile 4677592666 에는 답글을 달지 않는다 (grill Q8)

### Top-level body

`802149e07` optdebug 빌드에서 CTP sql 17858/17858, medium 975/975 가 통과했습니다. 첨부 패키지의 test2 guest·victim·timeout 과 test4 read·rollback·commit·victim 은 gdb 없이 돌렸고, 서버 assert 없이 기대한 결과로 끝났습니다.

실행권과 트랜잭션 끝 규약은 TLA+ 모델로 확인했습니다. 콜백 응답 대기, 구간 안 커밋·롤백, 콜백 희생자, 중첩 SP 를 전수 탐색했고 오류가 없었습니다. merge-base 동작(실행권 없음, 구간 안 커밋·abort, 첫 희생자의 대기 루프)을 넣은 변형 6개는 모두 위반이나 멈춤으로 걸렸습니다. test4 의 read·rollback·commit·victim 을 계측 빌드에서 기록한 실행 4건은 모델이 그대로 받아들였습니다.

확인 부탁드립니다
- develop 에 #8629 (CBRD-27710) 가 들어오면서 `LK_TRAN_LOCK` 에 트랜잭션마다 한 칸인 `wait_target` 이 생겼습니다. 구간 안에서 owner 와 guest 가 함께 기다리면 이 칸도 design.md 7.3 의 `waiting_for_res`·`waiting` 처럼 나중에 쓴 쪽이 남습니다. `hold_mutex` 아래에서 쓰고 진단 출력에만 쓰이므로 경합은 없다고 보는데, 재기반 때 같은 정책으로 두실 생각인지 궁금합니다.

### Inline comments

**`src/transaction/lock_group.cpp:764`** (side RIGHT)

이 조건 때문에 owner 가 루트 클래스를 기다리며 잠든 동안에는 페이지를 고정한 IS 이하 클래스 획득이 guest 로 들어오지 못하고 `wait_for_owner ()` 로 갑니다. debug 빌드는 바로 아래 assert 가 잡고, release 빌드는 페이지를 쥔 채 owner 를 기다립니다. 루트가 구간을 열기 전에 질의의 클래스를 모두 잠그므로 실제로 닿기는 어려워 보이는데, Remarks 의 "owner 가 같은 클래스를 기다리는 동안의 클래스 요청" 옆에 루트를 기다리는 경우도 함께 적어 두는 것은 어떨까요?
