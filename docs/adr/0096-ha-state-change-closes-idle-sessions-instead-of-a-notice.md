---
status: accepted
date: 2026-12-15
---

# HA 상태가 바뀌면 서버가 그 타입의 유휴 세션 연결을 닫는다 (서버 발신 알림과 주소 안내 대신)

CAS 폴드(CBRD-27430, PR 7837)의 2티어 설계안(`docs/research/cbrd-27430-2tier-thin-client-design-2026-11-23.md`) 원칙 12는 브로커가 하던 HA 노드 선택을 셋으로 나눈다. 서버가 장애나 역할 변경을 접속 중인 클라이언트에 알리고(FAN 방식), 맞지 않는 서버에 붙은 접속에 새 브로커가 다른 노드의 주소를 알려 주며(RAC 방식), 드라이버가 rcTime으로 돌아간다. 7장은 앞의 둘을 "응답과 구분되는 서버 발신 알림 메시지"와 드라이버 갱신으로 적었다. ADR 0084는 설계안의 방침을 머지 전에 모두 구현하기로 했다. 이 ADR은 [I12 티켓](https://github.com/xmilex-git/workspace/issues/680)의 grill(2026-12-15)에서 그 두 방침을 다른 형태로 구현하기로 한 결정이다(사용자 승인: 설계안에서 벗어남).

코드에서 읽은 사실(`cas-fold-v2` `3c1cdf1ace`, 드라이버 `cubrid-jdbc` `1175ff5`, `cubrid-cci` `50764d7`):

- 옛 JDBC는 트랜잭션 밖(마지막 응답의 상태가 INACTIVE)이면 요청마다 먼저 `check_cas` 왕복을 하고, 실패하면 altHosts를 처음부터 돌아 다시 접속한다(`UClientSideConnection.checkReconnect`). 옛 CCI는 트랜잭션 밖 요청이 통신 오류를 받으면 `reset_connect` 뒤 같은 요청을 다시 보낸다(`cas_cci.c`).
- 그래서 서버가 유휴 연결을 닫으면 옛 드라이버도 다음 사용 때 앱 오류 없이 다른 노드로 간다. 서버 발신 알림 프레임은 갱신한 드라이버에만 이 효과를 준다.
- develop CAS는 유휴 연결을 건드리지 않고, 트랜잭션이 끝날 때만 DB 접속을 다시 맺는다(`cas_execute.c` `ux_end_tran`의 `reset_flag`).

## 결정

1. **알림은 연결 종료다.** 통합 서버의 HA 상태(복제 지연 표시와 로그 적용기 상태 포함)가 바뀌어 접속 판정(`admission_check`)이 어떤 브로커 타입을 거절하게 되면, 서버는 그 타입의 유휴 세션의 드라이버 연결을 닫는다(GLOSSARY "HA 유휴 종료"). 와이어에 새 메시지가 없고 드라이버를 바꾸지 않는다. `cubrid broker reset`의 장치(바인딩 상태 idle → yielded, `wake_fd`)를 다시 쓴다.
2. **다른 노드 주소 안내는 만들지 않는다.** ADR 0078의 ack 자리 거절과 드라이버의 altHosts가 맡는다. 리다이렉트는 드라이버 변경이 필요하고, 서버는 다른 노드의 상태와 브로커 포트를 모르며(heartbeat는 `cub_master`에 있다), `ha_node_list`의 이름이 클라이언트에서 풀린다는 보장이 없고, altHosts에 견주어 줄어드는 왕복이 없다.
3. **트랜잭션 중인 세션은 건드리지 않는다.** 트랜잭션이 끝날 때 경계 reset이 닫는다(develop과 같다). 설계안 4장 HA 모델의 "진행 중이던 트랜잭션은 취소된다"(제안)는 따르지 않는다.
4. **대상**: 브로커를 거쳐 온 세션 가운데 지금의 판정이 거절하는 타입, `admission_changed`가 불릴 때마다. 얇은 명령어 도구, HA 스레드 묶음, 연결에 묶인 것이 남은 세션(holdable 결과, KEEP 모드, XA prepare, 스트림)은 닫지 않는다. 브로커 없이 붙은 세션은 결정 8이 정한다.
5. **브로커가 새 판정을 받은 뒤에 닫는다.** 브로커는 `ADMISSION`을 `refused_types`에 넣은 뒤 받은 판정을 그대로 `ADMISSION_ACK`로 돌려주고, 서버는 그 브로커의 ack을 받은 뒤에야 그 판정으로 그 브로커의 세션을 닫는다. ack은 채널마다 보낸 순서로 오므로 판정 번호는 싣지 않는다(grill 때는 번호를 싣기로 적었으나 서버가 읽는 곳이 없어 뺐다). 새 메시지 때문에 control channel 프로토콜이 `PROTO_VERSION` 5 → 6이 된다(브로커와 서버는 같은 패키지다). 채널이 없는(내려간) 브로커의 세션은 기다리지 않고 바로 닫는다: 그 브로커로는 다음 HELLO 전까지 다시 붙을 수 없고, 다음 HELLO의 ADMISSION은 브로커가 채널을 올리기 전에 받는다(`docs/tla/CBRD-27430-admission` C1).
6. **닫힐 때 그 세션의 SQL 로그에 경고 한 줄**을 남긴다. develop의 `report_abnormal_host_status`(`WARNING: connected to HA standby DB host.`) 자리다. 새 에러 코드는 없다.
7. **`KEEP_CONNECTION=ON` 브로커의 세션도 대상이다.** 지금 폴드는 AUTO 세션에만 `wake_fd`와 registry의 idle 상태를 준다(`driver_session.cpp:1063`). ON 세션에도 "HA 유휴 종료 전용"으로 표시한 `wake_fd`와 바인딩을 주고, 자리 양보(`yield_idle_session`)와 `cubrid broker reset`은 지금처럼 ON을 건너뛴다. 드라이버는 AUTO와 ON을 가리지 않으므로(JDBC `check_cas`, CCI 재전송) 앱 오류 없는 이동이 conf 값 하나로 갈리지 않는다(사용자 2026-12-15). [#689](https://github.com/xmilex-git/workspace/issues/689)(ON 세션 보관)가 ON 세션에 바인딩을 줄 때 이 표시를 이어받는다: 그때 ON 세션이 자리 양보와 broker reset의 대상이 되는지는 #689가 정하고, HA 유휴 종료의 대상인 것은 그대로다. broker reset 부분은 [ADR 0097](0097-fold-keep-connection-on-sessions-are-kept-where-develop-keeps-them.md) 결정 2가 대신한다(2026-12-16). 자리 양보에서 ON을 건너뛰는 것은 그대로다.
8. **서버가 to-be-standby인 동안, 브로커 없이 붙은 일반 클라이언트(csql)의 유휴 세션도 닫는다**(2026-12-30, 결정 4에서 thin csql을 뺀 것을 고친다). 그때는 CBRD-28864가 develop에 없었다. 그 뒤로 서버는 일반 클라이언트(`logtb_count_clients ()`가 세는 타입)가 하나도 남지 않아야 standby가 된다. csql 하나를 남겨 두면 전환이 끝나지 않는다.
   - **유휴의 기준**: 트랜잭션이 쥔 것이 없다(로그, 잠금, 스냅샷). 커밋한 직후가 그렇다. 쥔 것이 있으면 닫지 않는다.
   - **장치**: 결정 1과 같다. 판정은 브로커의 것이 아니라 서버의 상태 하나이고, ack을 기다릴 브로커가 없다. 세션은 보관하지 않는다.
   - **문구**: 닫힌 csql의 다음 문장은 `A database has not been restarted.`(-224)를 받는다. develop에서 커밋 뒤에 받는 것과 같다.
   - **세지 않는 도구**: 관리 명령어(`ADMIN_UTILITY`)와 로그 복제 타입은 전환을 막지 않으므로 닫지 않는다. loaddb는 세는 타입이지만 maintenance에서 접속이 거절된다.

   develop `bcb3b0425e`와 폴드(optdebug)에서 잰 값. 상태는 maintenance에서 `changemode -m standby`로 to-be-standby가 됐다.

   | csql | develop | 폴드, 이 결정 전 | 폴드 |
   |---|---|---|---|
   | (a) 자동 커밋으로 SELECT를 하고 쉰다 | 12초 뒤에도 남고 to-be-standby | 같음 | 1초 안에 닫히고 standby |
   | (a) 아무것도 실행하지 않고 쉰다 | 닫힌다 (`cbrd_28864` 판정 5) | 60초 뒤에도 남는다 | 닫힌다 |
   | (b) INSERT 뒤 to-be-standby에서 COMMIT | 4초 뒤 standby, 다음 문장 -224 | 12초 뒤에도 남고 다음 INSERT가 된다 | 1초 안에 standby, 다음 문장 -224 |
   | (b) 읽기만 한 트랜잭션을 COMMIT | 3초 뒤 standby | 12초 뒤에도 남는다 | 1초 안에 standby |
   | (c) 열린 트랜잭션 | 15초 뒤에도 남고 다음 INSERT가 된다 | 같음 | 같음 |

예: HA 노드 A(active)·B(standby), 양쪽에 RW 브로커 33000, `jdbc:cubrid:A:33000:db:::?altHosts=B:33000`, 커넥션 풀의 유휴 연결 10개가 A에 있다. switchover 뒤 앱이 그 가운데 하나로 `INSERT INTO t VALUES (1)`(auto commit)을 보낸다.

| | 결과 |
|---|---|
| 이 변경 전 폴드 | INSERT가 A에서 -581(폴드 경계의 쓰기 검사)로 실패하고, 롤백 뒤 경계 reset이 연결을 닫는다. 앱은 오류 1건을 본다 |
| 이 변경 | A의 서버가 switchover 때 RW 타입의 유휴 연결 10개를 닫는다. 다음 INSERT 전 JDBC의 `check_cas`가 실패하고, A의 브로커는 ack 자리에서 -10017로 거절하고, B에서 INSERT가 성공한다. 앱은 오류를 보지 않는다 |

결정 5가 막는 틈(Q5의 버린 안 (b), 모델의 mutant `no_ack`): 서버가 ADMISSION을 보낸 직후 바로 닫으면, 브로커의 채널 리더가 그 ADMISSION을 읽기 전에 닫힌 드라이버가 다시 붙을 수 있다. 그러면 브로커는 옛 사본으로 ack하고 세션의 접속 판정이 ack 뒤에 -10017로 거절한다. JDBC는 ack 뒤의 오류에 다음 altHost로 가지 않으므로 앱이 오류를 본다. 결정 1의 목적("switchover 뒤 앱 오류 없이 altHosts로 이동")을 깨므로 받지 않았다.

받아들인 한계:

- 채널은 살아 있는데 ack을 보내지 않는 멈춘 브로커의 세션은 닫히지 않고, 트랜잭션 경계까지 남는다(이 변경 전과 같다).
- ADR 0078의 한계는 그대로다. 브로커 하나가 여러 DB를 받을 때 다른 DB의 서버가 타입을 받으면 브로커가 ack하고, 거절은 ack 뒤에 온다. 닫힌 연결이 아닌 새 접속은 브로커 사본의 지연을 여전히 만날 수 있다(모델 witness `post-refused`).

검증: `docs/tla/CBRD-27430-I12`(HaNotice, 주장 C1–C4: 유휴 세션만 닫음, 거절 판정으로만 닫음, 거절로 굳으면 유휴 세션은 끝내 닫힘, 닫힌 드라이버를 그 판정보다 낡은 사본으로 ack하지 않음). mutant 8개(`no_notice`는 이 변경 전 코드)가 모두 위반되고, IndInv의 귀납성은 Apalache로 확인했다. record run `CBRD-27430-I12-20261216-010932-342678`이 `RESULT: OK`다(MAP.md `## Result`). 구현(fork 커밋 `869cf88731`)에는 witness·mutant 경로 테스트(`unit_tests/tla_paths/CBRD-27430-I12`, mutant 8개 모두 패치 빌드에서 실패)와 trace validation(계측 빌드의 기록 run 4건 수용, 변조 run 3건 거부)이 붙어 있다.

## Considered Options

- **서버 발신 알림 프레임과 드라이버 갱신**(설계안 7·13장): 선택 안 함. 갱신한 드라이버에만 효과가 있고, 이미 배포된 jar와 CCI는 지금처럼 오류를 본다. 연결 종료가 같은 효과를 모든 드라이버에 준다. ADR 0078이 JDBC 수정을 기각한 이유와 같다.
- **브로커의 다른 노드 주소 안내(리다이렉트)**: 선택 안 함. 이유는 결정 2.
- **ack 없이 보낸 직후 닫기**: 기각. 위 틈 때문이다.
- **HA 스레드가 직접 연결을 닫기**: 기각. 요청을 읽고 있거나 트랜잭션 중인 세션을 닫게 되어 요청과 트랜잭션을 잃는다(모델 mutant `close_busy`). 닫는 것은 세션 자신의 스레드가 유휴일 때 한다.
- **진행 중 트랜잭션 취소**(설계안 4장, 제안): 선택 안 함. develop의 경계 reset과 같게 둔다.

## Consequences

- [최종 게이트](https://github.com/xmilex-git/workspace/issues/662)의 스펙 변화 목록에 HA 유휴 종료가 더해진다. ha_shell에서 switchover 뒤 유휴 연결의 이동, 브로커 정지 중 상태 변경, SQL 로그 경고 줄을 본다.
- 설계안 원칙 12의 첫째·둘째 문장은 이 ADR이 대신한다. 셋째(rcTime)는 드라이버에 이미 있다.
