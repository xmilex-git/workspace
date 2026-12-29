---
status: accepted (일부는 PR 7837 머지 뒤 ADR 0109가 대체)
date: 2026-12-04
---

# 브로커는 서버가 알려 준 접속 판정으로 헤더 ack 자리에서 거절한다

CAS 폴드(CBRD-27430, PR 7837)에서 브로커는 드라이버 연결을 로컬 서버에만 넘긴다. CAS가 `databases.txt`의 호스트 목록을 돌며 맞는 HA 상태의 서버를 찾던 일은 드라이버의 altHosts가 맡는다(ADR 0063의 4, [#121](https://github.com/xmilex-git/workspace/issues/121) D3). 그 전제는 "거절당한 드라이버가 다음 altHost로 간다"인데, [지도 티켓 #650](https://github.com/xmilex-git/workspace/issues/650)의 실측에서 JDBC에는 성립하지 않았다.

| 거절 형태 | JDBC | CCI |
|---|---|---|
| 헤더 ack 자리에 `CAS_ER_FREE_SERVER`(-10017), 또는 ack 없이 연결 종료 | 다음 호스트로 감 | 감 |
| ack 뒤 connect 응답에 CAS 오류 -10017 (접속 판정의 거절) | **안 감** | 감 |
| ack 뒤 connect 응답에 DBMS 오류 -677 (서버 없음) | 안 감 | 안 감 |
| ack 뒤 응답 없이 연결 종료 | 안 감 | 감 |

JDBC의 접속 루프는 connect 응답의 오류를 모두 `ER_DBMS`로 포장해 던지고, 그 단계의 `IOException`도 그대로 던진다. 두 드라이버를 모두 다음 호스트로 보내는 것은 ack 단계의 거절뿐이다. 그런데 브로커는 DB 이름을 읽어야 서버를 고르고, 드라이버는 ack를 받아야 DB 이름을 보낸다. develop에서 되던 구성(HA 두 노드, `jdbc:cubrid:nodeA:33000:db:::?altHosts=nodeB:33000`, nodeA가 standby)이 폴드에서는 JDBC에 -10017로 끝났다.

결정(사용자 2026-12-04):

1. **서버가 자기 접속 판정을 브로커에 알린다.** 서버는 control channel마다 `ADMISSION` 메시지로 "지금 거절하는 브로커 타입"(접근 모드 3 × replica-only 2의 비트)을 보낸다: `HELLO_ACK` 바로 뒤에 한 번, 그리고 HA 상태나 복제 지연 표시가 바뀔 때마다. 비트는 세션 수립 때의 접속 판정과 같은 함수(`admission_check`)로 낸다. 상태를 읽어 보내기까지 `admission_mutex`를 잡으므로 채널이 마지막으로 받는 것은 마지막 상태의 것이다.
2. **브로커는 ack 자리에서 거절한다.** 채널마다 마지막 `ADMISSION`을 들고 있다가, 드라이버의 헤더를 받으면 ack를 보내기 전에 본다. 채널이 있는 서버가 모두 자기 타입을 거절하면, 또는 채널이 없어 listen 중인 서버에 dial해 봐도 하나도 없으면, ack 대신 `CAS_ER_FREE_SERVER`를 보낸다. SSL 클라이언트도 같다.
3. **세션 수립 때의 접속 판정은 그대로 남는다.** 브로커의 사본은 서버 상태보다 늦을 수 있다(알림이 가는 동안의 접속). 그 접속은 ack 뒤에 -10017로 거절된다(CCI만 다음 호스트로 간다).

받아들인 한계(사용자에게 보인 채로 선택됨):

- 브로커 하나가 여러 DB를 받을 때 한 서버라도 타입을 받으면 ack를 보낸다. 드라이버가 이름을 댄 DB의 서버만 거절하거나 그 DB의 서버만 없는 경우는 ack 뒤의 거절(-10017, -677)이라 JDBC는 다음 호스트로 가지 않는다.
- 호스트에 listen 중인 서버가 하나도 없으면 altHosts가 없는 드라이버도 -677("Failed to connect to database server …") 대신 -10017을 받는다. JDBC는 ack 단계의 CAS 오류에 문구를 붙이지 않는다(메시지 `null`).

검증(`cas-fold-v2`): 모델 `docs/tla/CBRD-27430-admission`(`AdmissionPush`), 스모크 툴링 scratch `fold-v2/m650/smoke/smoke_m650.sh`(SO 브로커 + altHosts=RW 브로커에서 JDBC·CCI 모두 RW 브로커로 붙음, 서버 정지 뒤 altHost로 감).

## Considered Options

- **JDBC 드라이버 수정**(connect 응답의 -10017에 다음 호스트로): 선택 안 함 — cubrid-jdbc 별도 PR이고, 이미 배포된 jar는 폴드 서버에서 failover가 안 된다.
- **브로커 conf에 DB 이름을 지정해 handoff 뒤에 ack**(SSL의 `DIRECT_HANDOFF_SSL_DB`와 같은 순서): 선택 안 함 — 새 conf가 필요하고 DB 하나짜리 브로커에만 된다.
- **동작은 두고 문서만 수정**: 선택 안 함 — 위 HA 구성의 JDBC 접속이 실패한 채 남는다.
- **브로커가 접속마다 서버에 묻기**: 기각 — 정상 상태의 모든 접속에 control channel 왕복이 붙는다. 알림은 상태가 바뀔 때만 든다.
