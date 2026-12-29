---
status: accepted (일부는 PR 7837 머지 뒤 ADR 0109가 대체)
date: 2026-12-07
supersedes: 0060 (결정 3), 0064, 0075 (결정 3)
---

# 2티어 thin client 설계안이 더한 방침은 PR 7837 머지 전에 구현한다

CAS 폴드(CBRD-27430, PR 7837)의 2티어 thin client 전환 설계안(2026-11-23, `docs/research/cbrd-27430-2tier-thin-client-design-2026-11-23.md`)은 옛 PoC 에 없는 방침을 더했다. `cas-fold-v2` @ `8450e07685` 와 항목별로 대조한 결과([설계안 검토 티켓](https://github.com/xmilex-git/workspace/issues/657), `docs/research/cbrd-27430-design-vs-cas-fold-v2-2026-12-07.md`)에서 그 방침은 지금 구현과 반대이거나 구현에 없었다. 리드의 권고는 "머지 뒤의 별도 과제"였다.

결정(사용자, 2026-12-07): **"머지전에 그 설계 전부 구현되어야한다."** 지금 구현과 반대인 항목도 설계안 쪽으로 뒤집는다("뒤집어"). 범위 밖은 설계안 스스로 별도 과제로 둔 새 샤딩과 DBLINK 의 커밋 방식뿐이다.

뒤집히는 앞선 결정:

1. **ADR 0060 결정 3(세션 스레드를 재사용하지 않는다)**: 붙어 있는(세션 스레드를 쥔) 세션의 수를 서버의 `max_clients` 하나로 정한다. 자리를 양보하고 쉬는 보관 세션은 develop 처럼 그 수에 들지 않고, 그 수에 따로 상한도 두지 않는다(사용자 2026-12-14 "보관 세션은 자리 안 쥠"; 설계안 9장의 "쉬는 접속도 센다"를 대체. 근거 실측: 브로커 둘에 `MAX_NUM_APPL_SERVER=4`, `max_clients=10`, 접속 풀 8개 × 2 이면 develop 은 16개가 모두 붙는다, `tools/fold-v2/harness/r672/pool-probe.sh`). 자리가 차면 서버가 쉬는 세션을 양보시켜 자리를 만든다. 동시 실행 수와 미리 만들어 두는 스레드 수의 설정은 두지 않는다(사용자 2026-12-14 "이거 왜만듬? … max clients 로 하면 되는거아냐?", [I4 티켓](https://github.com/xmilex-git/workspace/issues/672); 설계안 가칭 `max_concurrent_connections`·`min_concurrent_connections` 를 대체). 실행 중인 서버 요청의 수는 `max_request_concurrency` 가 따로 묶는다(ADR 0087). 세션 스레드는 필요할 때 만들고, 세션이 끝난 스레드는 풀에 남아 다음 접속을 맡으므로 스레드를 재사용한다. 풀의 스레드 수는 접속 자리의 수를 넘지 않는다. 브로커의 `MAX_NUM_APPL_SERVER` 가 슬롯 상한이던 것이 바뀐다: 브로커마다 붙는 수를 묶던 그 값 대신, 서버의 `max_clients` 가 모든 브로커의 세션을 합쳐 묶는다.
2. **ADR 0064(세션 토큰은 커널 스레드 id)**: 토큰은 추측할 수 없는 값이다. 취소·상태 요청이 클라이언트 포트와 세션 id 를 서버까지 가져가 다시 비교하는 것은 그대로 둔다. 값은 브로커가 뽑는다(사용자 2026-12-14, #673): 브로커는 자기 토큰 표(모든 DB)에 없는 1..2^31-1 의 무작위 값을 HANDOFF 에 싣고(프로토콜 4), 서버는 자기 세션이 이미 가진 값이면 TOKEN_TAKEN 으로 거절해 브로커가 다시 뽑게 한다. 브로커를 거치지 않는 직접 접속의 값은 서버가 자기 세션에 없는 것으로 뽑는다. 서버가 모두 뽑는 안은 두 DB 의 살아 있는 세션끼리 겹칠 수 있어서, 서버 registry 를 (브로커, 토큰)으로 찾는 안은 registry 를 토큰으로 찾는 함수를 모두 바꿔야 해서 버렸다. 두 DB 의 세션이 같은 토큰을 갖는 것은 브로커가 채널을 포기했다가 다시 받아들인 경우와, 브로커가 다시 시작한 뒤 아직 RESYNC 하지 않은 서버의 보관 세션 경우뿐이다(`docs/tla/CBRD-27430-B4` C1·C5; 뒤의 경우는 I3 의 DB 별 RESYNC, #675).
3. **ADR 0075 결정 3(SSL 브로커에 `DIRECT_HANDOFF_SSL_DB` 가 없으면 기동 오류)**: SSL 접속도 여러 DB 로 간다. 드라이버가 암호화 전에 DB 이름을 알리고, 그렇게 하지 않는 드라이버의 SSL 접속만 설정된 기본 DB 로 간다.

새로 들어가는 것: DB 끼리의 격리(한 DB 의 서버나 대기가 다른 DB 의 접속을 막지 않음, DB 별 접근 제어; DB 별 접속 수는 서버의 `max_clients` 가 묶고 초당 접속 수 한도는 두지 않는다 — I3 절), 관리자 접속용 예약 자리, 메모리 상한과 예약분·세션 메모리 회수, SQL 로그의 사용자·접속 주소·세션 단위 제어와 서버가 죽기 직전의 SQL 기록, 같은 문장이 서버를 거듭 죽일 때의 차단, 상태 조회 유틸리티와 `SHOW SESSION STATUS` 의 칸, 서버 발신 장애 알림과 주소 안내, 구 버전 CUBRID 로의 DBLINK 불허. 항목별 코드 자리와 선후는 대조 문서 8장(I3–I14).

**하지 않는 것**(사용자, 2026-12-07 "A로닫아."): 포트 하나·호스트마다 브로커 하나(I1)와 브로커 설정 파일 폐지(I2). 접속 모드는 지금처럼 포트(브로커 절)가 정하고, 서버 안의 세션이 그 모드로 write 를 막는다(-581). `cubrid_broker.conf`, 브로커별 포트, `broker_changer` 는 그대로이고 ADR 0061 결정 1 이 선다. 포트 하나를 원하는 배포는 브로커 절을 하나만 둔다. 이유: 접속 헤더 ack 앞에서 브로커가 아는 것은 들어온 포트뿐이라, 접속 모드를 URL 속성이나 DB 사용자로 정하면 standby 에 닿은 읽기 쓰기 접속을 ack 자리에서 돌려보낼 수 없고 갱신하지 않은 JDBC 는 다음 altHost 로 가지 못한다(ADR 0078 의 실측). 설계안이 든 이유 가운데 "설정이 한 군데"는 ADR 0061 이 이미 채웠다. 대조 문서 9장.

관리자 접속용 예약 자리(사용자, 2026-12-07 "예약 자리 둬야지."): 얇은 명령어 도구는 지금의 관리 유틸리티 자리 규칙(`max_clients` 밖 1자리)을 쓰고, 새 예약 자리는 서버 파라미터 하나(기본 3)다. 일반 자리가 가득 찼을 때만 임시로 받고 로그인 뒤 DBA 그룹이 아니면 -669 로 끊는다.

관리자 접속용 예약 자리의 나머지(오케스트레이터 2026-12-14, [I5 티켓](https://github.com/xmilex-git/workspace/issues/671)): 파라미터는 `reserved_dba_clients`(서버 전용 정수, 기본 3, 범위 0–100, 재기동 때만 바뀐다; 0 이면 develop 과 같다). 임시로 받은 접속에 새 로그인 제한 시간은 두지 않는다: 평문 handoff 와 DIRECT_CONNECT 는 로그인 정보를 들고 들어와 서버가 클라이언트를 기다리지 않고 로그인하고, SSL 은 develop CAS 와 같은 읽기마다 60초 상한이다(비밀번호 없는 SSL 클라이언트가 바이트를 흘려 자리를 오래 잡을 수 있다는 것은 develop 에서도 CAS 자리에 같다; 매뉴얼 주의사항에 한 줄). 로그인을 마친 비-DBA 접속은 그 사이 난 일반 자리로 옮겨 붙고, 없으면 -669 다. 예약 자리의 DBA 세션은 관리 유틸리티 1자리와 같은 이동(`css_decrement_num_conn_internal`)으로 일반 자리가 나면 그리로 옮긴다. 자리는 pool 로 세므로 옮겨 간 DBA 의 일반 자리는 다음에 로그인하는 비-DBA 가 가져가고 그 DBA 는 다시 예약 자리로 세어진다: 비-DBA 세션은 정확히 `max_clients` 까지, 예약 자리는 DBA 만 쓴다. 예약 자리는 폴드 접수 두 곳(브로커 handoff, DIRECT_CONNECT)에서만 잡히고 관리 client type, HA 자리, cub_master 를 거치는 조기 client type 은 develop 규칙 그대로다. 검증: `docs/tla/CBRD-27430-reserve` `RESULT: OK`(2026-12-14, 주장 C1–C7, trace 1건 수용·변조 3건 거부, MAP.md `## Result`).

구 버전 CUBRID 로의 DBLINK 불허의 경계(사용자, 2026-12-09, [I14 티켓](https://github.com/xmilex-git/workspace/issues/681)): "구 버전"은 릴리스 버전으로 가른다. DBLINK 가 CUBRID 원격에 새 연결을 연 직후 원격의 릴리스(`cci_get_db_version`)를 읽어, major.minor.patch 가 로컬보다 낮거나 원격이 버전을 알리지 않으면 기존 오류 -1302(`dblink - remote CUBRID <원격> is older than this server (<로컬>)`)로 거절한다. 빌드 번호(네 번째 자리)는 비교하지 않는다. 검사 자리는 컴파일 때의 컬럼 수집 연결과 실행 연결 두 곳이고, 풀에서 다시 쓰는 연결과 2PC 결정 전달 연결, 게이트웨이를 거치는 이기종 원격은 검사하지 않는다. `CREATE SERVER` 는 접속하지 않으므로 그대로 성공한다. 프로토콜 버전으로 가르지 않은 이유: 3티어 develop 과 폴드가 같은 `PROTOCOL_V13` 을 알리고, 새 표지는 cubrid-cci 저장소의 공개 함수 추가를 PR 7837 머지의 선행 작업으로 만든다. 같은 릴리스 번호의 3티어 빌드는 통과한다(그런 릴리스는 나오지 않는다). 설계안의 "CCI 에 구 프로토콜을 남기지 않는다"는 하지 않는다: cubrid-cci 는 응용이 구 서버에 붙을 때도 쓰는 공개 드라이버다.

## Considered Options

- **머지 뒤의 별도 과제로(리드 권고)**: 기각(사용자). 사유는 위의 사용자 문장이다.
- **지금 구현과 반대인 항목만 빼고 구현**: 기각(사용자, "뒤집어").
- **포트 하나 + URL 속성 또는 DB 사용자가 접속 모드를 정한다**, **브로커 절을 서버 설정의 접속 프로파일로 옮긴다**: 기각(사용자, "A로닫아.") — 앞의 것은 HA 접속 전환을 깨고, 뒤의 것은 같은 동작을 파일만 옮겨 다시 만들며 브로커끼리의 장애 격리를 잃는다.

## Consequences

- 지도 [CAS 폴드 v2](https://github.com/xmilex-git/workspace/issues/618)의 [최종 게이트](https://github.com/xmilex-git/workspace/issues/662) 앞에 I3–I14 의 단계 티켓이 선다.
- develop 에서 되던 것이 달라진다: develop 에서 브로커마다 `MAX_NUM_APPL_SERVER` 가 묶던 붙는 수를, 폴드는 서버의 `max_clients` 가 모든 브로커를 합쳐 묶는다. 접속 풀이 그보다 크면 develop 처럼 쉬는 세션의 양보로 번갈아 실행된다. 드라이버가 보이는 CAS pid(JDBC `[CAS INFO]`, CCI 의 cas_info)는 어떤 프로세스도 스레드도 아닌 1..2^31-1 의 무작위 수다. 브로커가 자기 토큰 표에 없는 값을 뽑고 서버가 자기 세션과 겹치면 거절해 다시 뽑게 하며, 직접 접속의 값은 서버가 뽑는다(#673, 사용자 2026-12-14; `docs/tla/CBRD-27430-B4` C1·C5). `broker status` 의 PID 칸은 칸 자리를 지키고 cub_server 의 pid 를 보인다(#679).
- SSL 로 여러 DB 를 쓰려면 JDBC·CCI 가 바뀌어야 하고, 장애 알림도 드라이버가 읽어야 한다.
- 슬롯·양보·토큰 표를 다룬 모델(`docs/tla/CBRD-27430-B1a`, `-B1b`, `-B4`)은 다시 세운다(ADR 0082: 동시성에 닿는 변경).
- 설계안이 미결로 남긴 것(관리자를 가려내는 방법, DB 이름을 싣는 자리, 알림의 형식, 메모리 파라미터, 반복 크래시 차단의 설계 등)은 각 단계의 구현 전에 사용자와 정한다.

## I11 — 브로커 상태 조회 (2026-12-10, [브로커 상태 조회 티켓](https://github.com/xmilex-git/workspace/issues/679))

설계안 15장은 CAS별 줄이 없어진 자리를 관리자용 조회문(`SHOW SESSION STATUS`)의 새 칸과 새 명령줄 유틸리티로 채우자고 했다. 사용자가 2026-12-10에 다르게 정했다.

- **새 유틸리티도 조회문도 두지 않는다. `cubrid broker status [-f]`가 폴드 세션을 develop의 CAS 행처럼 브로커별로 보인다.** 머리줄·칸·STATUS 문자열(BUSY / CLIENT_WAIT / CLOSE_WAIT)·`SQL:` 줄은 develop의 출력 코드가 그대로 찍는다. `SHOW SESSION STATUS`는 develop에 없던 문장이라 폴드에서 없앤다(문법의 `SESSION STATUS` 대안 둘, `show_meta.c`·`show_scan.c`·`storage_common.h`의 항목; 예약어는 늘지 않았었다).
- **값을 낼 수 있는 칸은 develop과 같은 값이다.** LAST ACCESS TIME, LAST CONNECT TIME, CLIENT IP, CLIENT VERSION, QPS·LQS, TRANSACTION STIME(트랜잭션이 끝나도 지우지 않고 다음 트랜잭션이 시작할 때 덮어쓴다 — develop의 CAS와 같다).
- **낼 수 없는 칸은 칸을 두고 값만 정한다.** 행은 세션이 있는 자리만(쉬는 CAS가 없으므로 IDLE 행이 없다), ID는 그 세션의 SQL 로그 파일 `<브로커>_<N>.sql.log`의 N(`broker_changer`가 받는 번호와 같다, ADR 0088), PID는 그 세션이 있는 `cub_server`의 pid, PSIZE는 0([I8](https://github.com/xmilex-git/workspace/issues/676)이 세션 메모리를 싣는다), #RESTART 0, #CONNECT 1, HOST `localhost`, SQL_LOG_MODE `-`.
- **폴드 전용 한 줄(`ACCEPTED : n, HANDOFFS : n, REJECTED : n, SLOTS : u/m`)은 뺀다.** develop에 없는 줄이다. 같은 수치는 `-b` 출력에 남는다.
- **읽는 길은 메시지다(ADR 0061 결정 5).** 모니터 → 브로커의 세션 제어 소켓(`BRD_CONTROL_STATUS`) → 서버마다 제어 채널 `SESSION_STATUS` → 세션이 게시한 복사본. 제어 채널은 접속 자리가 아니므로 `max_clients`가 가득 차도 나온다. 브로커나 서버가 답하지 않으면 그 세션들 없이 머리줄만 찍는다.
- 세션별 메모리 칸은 I8에 딸린다.

## I4 — 동시 접속 상한 (2026-12-14, [I4 티켓](https://github.com/xmilex-git/workspace/issues/672))

설계안 9장의 가칭 설정(`max_concurrent_connections`, `min_concurrent_connections`)과 "쉬는 접속도 센다"는 사용자가 2026-12-14에 다르게 정했다.

- **자리는 붙어 있는(세션 스레드를 쥔) 세션만 쥔다.** 서버의 `max_clients` 가 모든 브로커의 붙은 세션을 합쳐 묶는다. 보관 세션은 develop 처럼 세지 않고 그 수에 상한도 없다("보관 세션은 자리 안 쥠"). `MAX_NUM_APPL_SERVER`·`MIN_NUM_APPL_SERVER` 는 효과가 없다. 새 설정은 두지 않는다("이거 왜만듬? … max clients 로 하면 되는거아냐?"). 실행 중인 요청 수는 `max_request_concurrency` 가 묶는다(ADR 0087).
- **자리가 차면 서버가 쉬는 세션을 양보시킨다.** 양보할 세션이 없으면 새 접속은 브로커의 DB 별 대기열에서 기다리고, 서버는 자리를 돌려줄 때마다 세대 번호가 붙은 힌트를 보낸다. 상한은 60초(고정, 새 설정 없음)이다. 다른 DB 의 접속은 막히지 않는다. 근거 실측(`tools/fold-v2/harness/r672/busy-probe.sh`): develop 은 세션이 모두 트랜잭션 안일 때 잡큐에서 끝없이 기다리고 드라이버의 connectTimeout 이 끝낸다(30.1초, 10.0초; 5초 뒤 풀리면 5.06초에 붙음).
- **예약 자리(I5)와 대기의 순서:** 일반 자리가 찬 서버에 온 접속은 예약 자리에서 로그인한다. 로그인에서 비-DBA 로 밝혀졌는데 일반 자리가 없으면, 평문 접속은 서버가 세션을 끝내고 fd 를 브로커로 돌려보내 DB 별 대기열에서 일반 자리를 기다린다(사용자 "(3) 브로커로 되돌림"). SSL 접속은 되돌릴 수 없어 예약 자리에서 `reserved_dba_clients`-1 개까지만 기다리고, 넘으면 -669 다. 그래서 기다리는 비-DBA 가 예약 자리를 다 차지해 DBA 를 막는 일이 없다. 새 접속은 대기열의 접속 뒤에 서지만, 이렇게 돌아와 일반 자리만 기다리는 접속 뒤에는 서지 않는다 — 새 접속이 DBA 면 예약 자리로 들어가야 한다(구현 중 `test_fold_dba_reserve_connects` 가 찾은 결함의 수정, reserve 모델 C11 `DbaNotHeld`, fork `799d70c342`).
- **세션 스레드는 재사용한다.** 필요할 때 만들고, 끝난 세션의 스레드는 TLS 를 지운 뒤 풀에 남는다. 풀의 스레드 수는 자리 수를 넘지 않는다. 스레드는 thread entry 를 평생 쥐고 세션 사이에 요청 워커처럼 정리한다. TLS 를 지우는 목록은 census(`tools/fold-v2/harness/r672/reset-list.md`)에서 나왔고, optdebug 는 풀로 돌아갈 때 TLS 블록을 검사한다.
- 검증: `docs/tla/CBRD-27430-seats`(Seats·SessionPool·ReserveWait, 주장 C1–C14). 앞의 결정들(보관 세션도 자리를 쥠, 재개의 자리 넘김)로 짠 모델은 workspace `6c529fd9` 에 남아 있다.

## I7 — SSL 접속에서 여러 DB (2026-12-14, [I7 티켓](https://github.com/xmilex-git/workspace/issues/674))

설계안 7장 방법 1 의 "SSL 연결을 시작하는 첫 메시지"와 미결 세부를 정했다(오케스트레이터 1차 답과 사용자 답, 2026-12-14).

- **DB 이름은 접속 헤더 뒤에 평문으로, 브로커가 물을 때만 보낸다.** 드라이버는 SSL 헤더 10바이트의 function flag 에 `BROKER_SSL_DBNAME_BEFORE_TLS`(0x08)를 세운다. 브로커가 접속 응답 자리에 `SRV_CON_SSL_DBNAME_REQUEST`(65536)로 답하면 드라이버는 32바이트 DB 이름(db_info 의 이름 칸과 같은 크기)을 보내고, 브로커는 그 이름의 서버로 넘긴 뒤 지금처럼 서버가 연결을 쥐면 접속 응답 0 을 보낸다. 그러면 TLS 가 시작된다. 서버는 넘겨받은 이름과 TLS 안 db_info 의 이름을 대조한다. develop 브로커는 이 비트를 무시하고 0 을 주므로(실측 `tools/fold-v2/harness/r674/ssl-probe.sh`), 새 드라이버는 이름 없이 바로 TLS 로 가서 develop 에 그대로 붙는다. 왕복이 한 번 는다. 버린 안: TLS 의 서버 이름 칸(드라이버가 호스트 이름으로 쓰고 Java 8 이 밑줄 이름을 거절, 대조 문서 7.6 의 5번), TLS ALPN(브로커가 ClientHello 를 엿보려면 서버가 연결을 쥐기 전에 접속 응답을 보내야 해서 JDBC 의 핸드셰이크 예산 1초가 DB 별 입장 대기와 부딪힘), 비트 없이 이름을 이어 보내기(develop CAS 가 그 바이트를 ClientHello 로 읽음).
- **서버가 없는 DB 는 develop 과 같은 -677 이다.** 브로커가 이름 다음 답으로 `SRV_CON_SSL_ERROR_FOLLOWS`(65537)를 보내고 평문 경로와 같은 연결 오류 응답(`Failed to connect to database server, '<db>', on the following host(s): …`)을 평문으로 보낸다.
- **SSL health check 는 서버가 TLS 안에서 답한다.** 브로커는 TLS 를 하지 않으므로, 이름이 health check 의 dummy 이름이면 SSL 기본 DB 의 서버로, 기본 DB 가 없으면 이 브로커의 세션을 받는 아무 서버로 넘긴다.
- **`DIRECT_HANDOFF_SSL_DB` 는 이름을 알리지 않는 드라이버가 가는 SSL 기본 DB 다.** 비어 있어도 브로커는 기동한다(ADR 0075 결정 3 의 기동 오류를 없앴다: develop 의 브로커 conf 로 폴드의 모든 브로커가 기동에 실패하던 것). 기본 DB 가 없으면 그런 접속은 접속 응답 자리에서 -10103(`CAS_ER_SSL_TYPE_NOT_ALLOWED`)이다.
- **옛 드라이버는 지원하지 않는다**(사용자 2026-12-14 "옛드라이버로 새 버전서버에 접속할일은 없다고 생각하고 진행. 너무 큰 변경이라 호환안됨.", 원칙으로 "옛 드라이버 호환 전부 안 함"). 위의 기본 DB 와 -10103 밖에 옛 드라이버만을 위한 처리(databases.txt 에 DB 가 하나면 그것을 기본 DB 로 삼기, 다른 DB 를 적은 옛 드라이버에게 원인 문구)는 두지 않는다. #662 스펙 변화에 한 줄로 적는다.
- **드라이버 변경은 #662 까지 fork 에만 둔다**(사용자 "#662까지 fork에만"). JDBC·CCI 의 diff 는 `xmilex-git/cubrid-jdbc`·`xmilex-git/cubrid-cci` 의 브랜치에 두고 폴드의 submodule 이 그것을 가리킨다. APIS 이슈와 CUBRID 저장소의 PR 두 개는 #662 때 만든다.
- 동시성에 닿지 않는다(GLOSSARY 동시성에 닿는 변경): 이름을 읽는 일은 평문 db_info 와 같은 peek 스레드 경로를 쓰고, 공유 상태와 스레드 사이 전이가 새로 생기지 않는다. TLA+ 는 쓰지 않았다(ADR 0082).
- 검증: `tools/fold-v2/harness/r674/ssl-probe.sh`(develop·폴드, 옛·새 JDBC, 바이트 에뮬레이터 `hdr.py`), `unit_tests/fold/test_fold_ssl_databases.cpp`. 착지: fork `cas-fold-v2` `c5bfd9b0c5`, 드라이버 fork `cas-fold-v2` JDBC `1175ff5`·CCI `50764d7`([해결](https://github.com/xmilex-git/workspace/issues/674#issuecomment-7698077966)).

## I3 — DB 끼리의 격리 (2026-12-14, [I3 티켓](https://github.com/xmilex-git/workspace/issues/675))

폴드 브로커는 dispatch 스레드가 하나이고, 그 스레드가 서버의 HANDOFF 응답과 채널 dial·RESYNC 를 `connection_timeout`(5초)까지 기다린다. 그래서 한 DB 의 서버가 멈추면 다른 DB 의 접속도 밀린다. 실측(`tools/fold-v2/harness/r675/i3-probe.sh`, 서버 A 를 SIGSTOP): B 접속이 develop 0.33초 / 폴드 4.63초(A 접속 1개가 막힘), 6.0초 / 19.6초(3개), 브로커 재시작 뒤 0.47초 / 10.2초. 오케스트레이터 1차 답(2026-12-14)으로 정했다.

- **DB 마다 접속 줄(dispatch lane)을 둔다.** 줄의 스레드는 그 DB 의 첫 접속에 생기고 브로커가 끝날 때까지 남는다. 서버를 기다리는 스레드는 그 서버 DB 의 접속만 쥐고 있다(C1). B 의 접속은 A 의 서버가 무엇을 하든 답을 받는다(C2). C2 의 환경 가정은 B 의 서버가 `connection_timeout` 안에 답한다는 것이고, A 의 서버와 timeout 에는 공정성이 없다.
- **채널이 하나도 없으면 수신 스레드가 listen 중인 서버를 한꺼번에 dial 한다.** 브로커의 종류를 받는 서버 하나가 답하면 바로 ack 한다.
- **RESYNC 는 DB 별로 한다.** 줄은 자기 서버만 다시 동기화하고 다른 서버를 기다리지 않는다. 그래서 위 결정 2 의 같은 토큰 경우가 하나 는다.
- **DB 별 대기 한도는 기존 `JOB_QUEUE_SIZE` 다.** 줄의 대기열과 입장 대기(I4)를 합쳐 센다. 넘는 접속은 ack 뒤 `CAS_ER_FREE_SERVER` 로 거절하고(#662 스펙 변화), 브로커 전체의 잡큐 검사는 그대로 둔다. 새 설정은 두지 않는다.
- **서버의 역할은 이미 ADMISSION 이 브로커에 보낸다.** 그룹 노드를 브로커에 알리는 일은 I12(#680)로 넘긴다.
- **DB 별 접속 수·초당 접속 수 한도는 만들지 않는다**(사용자 2026-12-14). DB 별 접속 수는 그 DB 서버의 `max_clients`(I4)가 묶는다. 초당 접속 수에 대응하는 develop 설정은 없다. 위 "새로 들어가는 것"의 문구를 그에 맞게 고쳤다.
- **접근 제어의 유일한 출처는 develop 의 브로커 conf 다**(사용자 2026-12-14). `[broker]` 의 `ACCESS_CONTROL`·`ACCESS_CONTROL_FILE`·`ACCESS_CONTROL_DEFAULT_POLICY` 를 쓰고, 서버 파라미터 `cas_access_control*`(ADR 0061 결정 1)는 없앤다. 검사는 서버 세션이 로그인 전에 한다. 서버는 접속을 넘긴 브로커의 공유 메모리에 그 검사 한 번 동안만 붙어 develop 의 검사 함수로 검사하고 LAST ACCESS TIME 을 적는다(2차 Q8, ADR 0061 고침 2026-12-15). 붙지 못하면 loopback 만 받고, DIRECT_CONNECT 는 develop 처럼 검사하지 않는다. 이 변경 전 폴드는 develop conf 의 `ACCESS_CONTROL=ON` 을 읽지 않아 허용 목록 밖 IP 도 붙었다(#662 스펙 변화 아님: 고친 결함).
- 검증: `docs/tla/CBRD-27430-isolation`(Dispatch, 주장 C1–C3; 이전 코드의 모양인 dispatch 스레드 하나·전역 dial 잠금·전 서버 RESYNC·수신 스레드의 직렬 dial 은 mutant 로 위반된다) `RESULT: OK`(2026-12-15, run `CBRD-27430-isolation-20261215-114456-620407`; IndInv 귀납성 Apalache; 구현의 계측 빌드로 trace validation 수용 4건·거부 2건). B4 의 C2 는 아직 RESYNC 하지 않은 서버를 빼고 좁혔다(`docs/tla/CBRD-27430-B4`, mutant `no-resync`).
- 구현(2026-12-15, fork `cas-fold-v2` 위 `wip/cas-fold-v2-675`): 실측 `tools/fold-v2/harness/r675/i3-probe.sh`(서버 A SIGSTOP, develop `2036fefc74a1` / 폴드 optdebug `616015dcf4c5`·release `8ac92029b305`): A 접속 3개가 막힌 동안 B 접속 5.7초 / 0.20초·0.15초, 브로커 재시작 뒤 0.16초 / 0.16초·0.16초, `JOB_QUEUE_SIZE=2` 에서 B 5.1초 / 0.16초, A 의 셋째 접속은 -10017. 접근 제어는 develop 과 줄마다 같다(원격 -10018, LAST ACCESS TIME, reload 뒤 -10018).

## I8 — 메모리 상한·예약분·세션 메모리 회수 (2026-12-15, [I8 티켓](https://github.com/xmilex-git/workspace/issues/676))

설계안 10장(원칙 6·7)의 영역별 상한·새 할당 영역·예약분은 사용자가 2026-12-15 grill 1회차(Q1–Q7, 모두 권고대로)에서 줄였다. develop 에 없던 장치는 기존 파라미터나 같은 티켓의 결정이 목적을 채우면 두지 않는다.

- **범위는 서버 전체 상한, 세션 상한 두 개, 세션 메모리 회수, `broker status` 의 PSIZE 칸이다.** 쿼리·공유 캐시·통신 버퍼의 새 상한, 요청 단위·프리페어 단위의 새 할당 영역, 반납 시 검산은 두지 않는다. 쿼리 실행 메모리와 캐시는 develop 의 파라미터(`sort_buffer_size`, `max_hash_list_scan_size`, 캐시 항목 수 등)가 묶고, 요청 단위 메모리의 몫은 요청 끝의 private heap 비우기(ADR 0089 1항)가 한다. 위 "새로 들어가는 것"의 "메모리 상한과 예약분·세션 메모리 회수"는 이 범위를 뜻한다.
- **세션 메모리는 세션이 쥔 영역의 합이다**: 작업영역 heap, 그 세션 파서들의 블록, 문장 캐시, 통신 버퍼. 세션 스레드의 모든 malloc 을 세지 않는다. HA applier 의 `ha_apply_max_mem_size` 와 같은 잣대이고(#669), 이 값(KB)이 PSIZE 다.
- **세션 상한은 develop 브로커 conf 의 `APPL_SERVER_MAX_SIZE`(소프트)와 `APPL_SERVER_MAX_SIZE_HARD_LIMIT`(하드, 기본 1G)를 그 브로커의 세션에 적용한다.** 새 서버 파라미터는 없고 `broker_changer` 로 바꾼 값도 따른다. `APPL_SERVER_MAX_SIZE=0`(develop Linux 기본: 기동 때 크기의 10배)은 폴드에서 소프트 상한 없음이다(#662 스펙 변화). 80% 를 넘으면 문장 캐시에 새 문장을 넣지 않는 develop 동작은 같은 값으로 되살린다.
- **넘었을 때**: 소프트는 develop 이 CAS 를 재시작하던 자리(트랜잭션 밖, holdable 결과·KEEP 모드 없음)에서 세션의 client 절반 메모리를 돌려준다. 하드는 실행 중인 문장을 오류로 끝내고 트랜잭션을 롤백한다.
- **회수는 양보와 같은 길이다(바뀜: 2회차 Q2 — 1회차 Q4 의 "연결·드라이버 문장 핸들은 그대로"를 대체).** 응답을 보낸 뒤 드라이버 연결을 닫고, 세션은 보관 세션이 되어 그 스레드가 client 절반(핸들, 작업영역, 문장 캐시)을 비운 뒤에야 다른 접속이 재개할 수 있다. 드라이버는 다음 요청에서 다시 접속해 재개하고 문장을 다시 prepare 한다 — develop 의 CAS 재시작(FN_KEEP_SESS)이 드라이버에 보이는 모습과 같다. 하드 상한에서 실패한 뒤에도 같은 회수가 온다(`APPL_SERVER_MAX_SIZE=0` 이어도). 이유: prepare 핸들의 파스 트리가 작업영역의 클래스 MOP 를 쥐고 작업영역은 released 된 MOP 만 치우므로, 연결을 남기는 회수는 핸들이 쥔 것을 돌려주지 못한다. 핸들이 하드 상한보다 많이 쥐면 그 세션의 이후 모든 문장이 하드 검사에서 실패한다(`Memory.mutant-inplace.cfg`). develop 과 달라지는 점: 하드는 요청 도중 연결이 끊기던 것이 "문장 오류 + 롤백 응답 → 연결 닫힘 → 다음 요청에서 투명 재접속"이 된다(#662 스펙 변화).
- **하드 상한은 세션 스레드가 스스로 검사한다(2회차 Q1).** 모든 서버 호출의 입구(`enter_server`, 중첩 깊이와 상관없이)와 드라이버 응답 직전에 자기 세션 메모리를 보고 넘었으면 그 문장을 오류로 끝낸다. develop 처럼 데몬이 1초마다 보고 다른 스레드에서 끊는 방식은 버렸다: 읽은 tran index 가 그 사이 다른 세션에 다시 쓰이면 그 세션의 문장을 끊고(`Memory.mutant-daemon-kill.cfg`), 데몬이 보기 전에 넘은 문장이 성공으로 끝난다(`Memory.mutant-daemon-late.cfg`). 대가: 서버를 부르지 않고 client 절반만 도는 동안(파서가 트리를 만드는 동안 등)에는 검사가 없고, 끝난 뒤 첫 서버 호출에서 걸린다.
- **오류는 새 서버 오류 코드 둘이다(2회차 Q4)**: 서버 메모리 상한의 거절(새 접속과 새 문장 공통)과 세션 하드 상한의 중단. 세션 SQL 로그에는 develop 의 CAS 로그 줄(`CAS MEMORY USAGE (%dM) HAS EXCEEDED MAX SIZE (%dM)`, `... HARD LIMIT (%dM)`)을 그대로 남긴다.
- **서버 전체 상한은 새 서버 파라미터 `max_server_memory_size` 하나다**(기존 파라미터가 정하지 못하는 한계; 서버 전용, 크기 문자열, 재기동 때만 바뀐다; 이름은 2회차 Q3). 기본 0 은 상한 없음, 측정은 `cub_server` 의 VmRSS+VmSwap(develop 이 CAS 크기에 쓰던 잣대)을 1초마다 읽는다. 0 이 아닌데 `data_buffer_size + log_buffer_size` 보다 작으면 서버를 띄우지 않는다.
- **상한에 닿으면 DBA 그룹 밖 세션의 새 접속과 새 문장(prepare, execute, execute batch)만 거절한다.** 커밋·롤백·fetch·핸들 닫기·접속 종료, DBA 그룹 세션, 관리 유틸리티 자리, HA 는 거절하지 않는다. 예약분은 파라미터가 아니라 이 거절하지 않는 일들이 상한 위에서 쓰는 몫이며, 운영자가 상한을 실제 메모리보다 낮게 잡아 남긴다.
- **양보한 보관 세션은 소프트 상한을 넘었을 때만 client 절반을 비운다(바뀜: 구현 중 Q1, 근거 정정).** 1회차 Q7 은 "양보하면 비운다"였고 그 근거로 "develop 의 CHANGE CLIENT 뒤에도 작업영역은 남지 않았다"를 들었으나, develop 의 CAS 는 같은 DB 면 다시 접속하지 않고 `au_login` 만 하므로(develop `0e61c6cdb8` `cas_execute.c:592-617`) 재개하는 클라이언트는 따뜻한 작업영역을 받았다. 차가워지는 것은 메모리 재시작뿐이었다. 그래서 자리 양보와 `broker reset` 의 양보는 컨텍스트를 남기고, 회수와 소프트 상한을 넘은 채 하는 양보만 비운다. 비우기는 세션의 client 컨텍스트를 통째로 버리는 것이고, 재개는 새 컨텍스트로 로그인한 뒤 서버 세션 변수의 복원 기록(`ux_restore_session_state`)으로 설정을 되살린다 — develop CAS 재시작 뒤와 같다. 서버 전체 상한에서 서버가 보관 세션을 스스로 지우지는 않는다(관리자의 `killtran`, `session_state_timeout`).
- **KEEP_CONNECTION=ON 세션도 같은 경계에서 회수한다(구현 중 Q2).** [ON 세션 보관 티켓](https://github.com/xmilex-git/workspace/issues/689)이 착지할 때까지는 지금 폴드의 ON 규칙대로 연결이 끝나면 세션도 끝난다. 드라이버는 새 세션으로 재접속하고 세션 변수를 잃는다(#662 스펙 변화, #689 착지 전까지의 임시 줄).
- **하드 상한은 문장 안의 최고점도 본다(구현 중, orchestrator 2026-12-15 "Q1 예").** 자기 검사는 서버 호출마다 할당 바이트(작업영역 힙, 파서 블록, 응답 버퍼)를 잰다. develop 의 브로커는 CAS 의 상주 크기를 1초마다 표본한다. 그래서 compile 중 잠깐 1G 를 넘는 문장(1+ 를 16383 번 이은 `SELECT`: 파서 블록 약 1.7G, SA 최대 RSS develop 2.55G)은 develop 에서 표본을 피하면 성공하고, 폴드에서는 기본 상한 1G 에서 -1433 이다(#662 스펙 변화). 받아들인 이유: develop 의 성공은 표본을 피한 운이고, 바뀌는 것은 퇴화한 질의뿐이다. 오류 문구의 크기는 걸린 순간에 잰 값이다.
- 검증: `docs/tla/CBRD-27430-I8`(Memory, 주장 C1–C10) `RESULT: OK`(2026-12-15, 구현 중 Q1 뒤 run `CBRD-27430-I8-20261215-104039-199140`; IndInv 귀납성 Apalache; 구현 전 설계라 trace-exempt). 기각한 안은 mutant `daemon-kill`·`daemon-late`(2회차 Q1)와 `inplace`(2회차 Q2)다. 구현 뒤: 구현 모델 MemoryImpl 이 Memory 를 refine 하고, 계측 빌드의 실행 기록 4건을 수용하고 변조 기록 3건을 거부한다. 경로 테스트는 witness 6, mutant 9(`mutant-paths`)이고 run `CBRD-27430-I8-20261215-135007-1454002` `RESULT: OK`(48 cfg). 경로 테스트가 찾아 고친 결함: 하드 상한 응답의 롤백이 상한을 다시 건드리던 것(fork `5371eb21cb`).

## I10 — 반복 크래시 차단 (2026-12-15, [I10 티켓](https://github.com/xmilex-git/workspace/issues/678))

설계안 14·16·18장의 "같은 문장이 서버를 거듭 죽이면 그 문장을 막는다"는 구체 설계가 없었다(대조 문서 7.6 의 8번). 오케스트레이터 1·2라운드 답(2026-12-15)으로 정했다. develop 에서 client 절반의 결함은 CAS 하나만 죽였으므로 범위를 그 격리에 맞춘다.

- **세는 크래시는 세션 스레드가 client 절반(`enter_server` 밖)에서 드라이버의 문장을 처리하다 낸 fault 뿐이다.** 서버 절반·병렬 워커·데몬의 fault 는 develop 에서도 서버를 죽였으므로 세지 않는다. 함께 돌던 다른 세션의 문장은 기록하지 않고(그 문장들은 크래시 SQL 기록에만 남는다), 사용자가 보낸 시그널(`si_code <= 0`, 스레드 자신의 `abort ()` 제외)도 세지 않는다.
- **같은 문장은 컴파일한 문장의 바이트가 같은 것이다**(query replace 뒤, 바인드 값 제외, `execute_batch` 는 묶음 전체). **두 번이면 막는다**: 상수이고 새 파라미터와 기간 제한은 없다.
- **기록은 DB 로그 디렉터리의 파일 하나다.** 크래시 핸들러가 기본 동작으로 되돌리기 전에 줄 하나(빌드 id, 문장 해시, 시각, 문장 앞부분)를 `write` 한 번과 `fsync` 로 쓴다. 서버는 기동할 때 한 번 읽어 자기 빌드의 줄만 세고 세션을 받기 전에 표를 고정하며, 막힌 문장을 에러 로그에 한 번 쓴다. 노드마다 따로이고 HA 로 복제하지 않는다: HA 에서는 노드마다 두 번, 합쳐 네 번까지 죽을 수 있다(#662 스펙 변화). 파일은 첫 줄이 만들고(줄이 없는 DB 의 로그 디렉터리에는 생기지 않는다) DB 와 함께 지워진다: `deletedb` 와 옛 DB 위의 `createdb` 가 지우므로 같은 이름으로 다시 만든 DB 는 빈 기록에서 시작한다(구현 중 fold 유닛의 로그 디렉터리 golden 이 드러냄).
- **막힌 문장은 입구(prepare, prepare 없이 도는 `execute_batch`)에서 새 오류 코드를 받고 컴파일되지 않는다.** 운영자가 그 줄을 지우고 서버를 재시작하면 풀린다. 다른 빌드로 기동하면 이전 빌드의 줄은 세지 않는다. 운영 중 해제 수단·유틸리티·문장은 두지 않는다(#662 스펙 변화: 새 오류 코드, 해제 방법).
- **기록하지 않는 다른 fault 의 핸들러가 몇 마이크로초 안에 겹쳐 먼저 서버를 끝내면 기록 줄이 빠질 수 있다**(그 문장은 한 번 더 죽인 뒤 막힌다). `crash_handler` 에 원자 카운터와 대기를 넣어 막는 안은 crash 경로의 위험이 더 커서 버렸다.
- **덮지 않는 경로**: 로컬 thin csql 의 문장, `get_query_info`, HA applier·유틸리티가 서버 안에서 돌리는 문장은 기록도 차단도 되지 않는다. 저장 프로시저 안의 SQL 이 컴파일 중 죽으면 바깥 `CALL` 문장으로 기록·차단된다. 비밀번호를 담을 수 있는 문장(`password`·`dblink` 가 든 문장)은 I9 이 크래시 핸들러에 보이지 않으므로 기록·차단되지 않는다(구현 중 확인, I9 결정의 귀결). 질의 대체 규칙의 대체 문장이 막히면 기존 대체 실패 경로대로 그 규칙이 꺼지고 클라이언트의 원래 문장이 검사된 뒤 준비된다.
- 검증: `docs/tla/CBRD-27430-I10`(CrashBlock, 주장 C1–C4; 기각한 안은 mutant `count_server`·`attrib_all`·`user_signal`·`all_builds`·`reset_first`, 받아들인 줄 유실은 witness `concurrent-loss`) `RESULT: OK`(2026-12-15 설계 run `CBRD-27430-I10-20261215-123112-893943`; 구현 뒤 run `CBRD-27430-I10-20261215-140957-1615254`: IndInv 귀납성 Apalache, fork `7291fb590e` 계측 빌드의 실행 기록 trace validation 수용 1건·거부 3건, 경로 테스트 24항목과 mutant 6개 `mutant-paths` `RESULT: OK`).
