---
status: accepted
date: 2026-11-17
---

# 폴드 세션의 브로커 conf는 핸드오프로 받는 사본이고, 로그 인덱스는 호스트 잠금이며, 세션 상태는 요청 경계의 복사본이다

CAS 폴드(CBRD-27430, PR 7837)에서 CAS가 자기 연결을 위해 하던 일(브로커 conf 읽기, SQL/slow/access/DDL 로그, ACCESS_CONTROL, TLS 종단, 상태 표시, `broker_changer`·`cubrid broker reset`·kill의 대상이 되는 것)을 서버의 세션 스레드가 한다. 옛 구현(`cas-merge` @ `cdb9da11e`의 B2 커밋 36개, 설계는 [#139](https://github.com/xmilex-git/workspace/issues/139) B2-D1~D12)을 재이식([B2](https://github.com/xmilex-git/workspace/issues/633))하면서 다섯 가지를 옛 구현과 다르게 정했다.

1. **브로커 conf는 서버 파라미터가 아니라 세션 설정 사본이다**(사용자 결정 2026-11-17). 옛 구현은 `cas_*` 서버 파라미터 16개와 고정 `shm_appl` stub을 두었다. 이제 CAS가 공유 메모리에서 읽던 값은 모두 `session_config`의 필드이고, 핸드오프가 실어 오며 `broker_changer`가 바꾸면 SESSION_CONFIG로 다시 온다. 접근 제어는 사본에 싣지 않는다: develop 처럼 브로커 conf 의 `ACCESS_CONTROL`·`ACCESS_CONTROL_FILE`·`ACCESS_CONTROL_DEFAULT_POLICY` 가 유일한 출처이고, 브로커가 자기 shm 에 적재한 표를 서버 세션이 로그인 전 검사 한 번에만 붙여(세션 설정의 `broker_shm_id`) develop 의 `access_control_check_right` 로 검사한다(아래 "고침 2026-12-15"). 브로커를 거치지 않는 접속(thin csql)이 쓸 값은 B5가 정한다.
2. **사본에는 설정 seq가 붙는다.** 브로커는 타임아웃 뒤 채널을 버리고 다시 연결하는데, 서버에서는 버려진 채널의 스레드가 받아 둔 메시지를 뒤늦게 처리할 수 있다. 서버는 브로커별 최신 사본을 기억하고 세션의 사본을 더 큰 seq로만 바꾼다. 브로커 재시작 뒤의 seq는 시계(마이크로초)에서 시작해 이전보다 크다.
3. **변경은 요청 경계에서 적용된다.** 세션은 요청 헤더를 읽은 직후 새 사본을 가져가고, 트랜잭션 밖이면 로그를 다시 연다. CAS는 트랜잭션 밖에서 1초 안에 따라왔다 — 유휴 세션은 다음 요청 때 따라온다.
4. **로그 인덱스는 호스트의 잠금 파일 임대다.** 옛 구현은 서버 안의 할당기였고 파일 이름에 DB 이름을 썼다. 한 브로커의 세션이 여러 서버에 있고 브로커 재시작을 넘겨 살므로 `var/cas_log_slots/<브로커>_<N>.lock`의 `flock`으로 잡고, 파일 이름은 CAS 때와 같은 `<브로커>_<N>`이다.
5. **세션의 통계와 상태는 게시된 복사본으로만 읽는다**(사용자 결정 2026-11-17; 읽는 쪽은 2026-12-10에 바뀌었다). 옛 구현은 다른 스레드의 통계 슬롯을 동기화 없이 읽었다(C++ data race, "best-effort"). 세션이 행을 세션별 mutex 아래에 복사해 두고, 읽는 쪽은 그 복사본만 읽는다. 게시하는 때는 로그인 직후, 요청이 실행을 시작할 때(상태 BUSY, 시작 시각, 함수 이름), 그 요청의 SQL 문장을 알게 된 때, 요청이 끝날 때(통계 전부와 대기 상태)다. 세션의 요청 경로에는 요청마다 mutex 두세 번과 행 복사 한 번이 더해진다. 읽는 쪽은 `cubrid broker status`다: 모니터가 브로커의 세션 제어 소켓에 묻고, 브로커가 서버마다 제어 채널의 `SESSION_STATUS`로 16행씩 토큰 순서로 받아 모니터에 돌려주며, 모니터가 develop의 CAS 행 출력 코드로 찍는다(ID는 SQL 로그 파일의 N, PID는 그 세션이 있는 `cub_server`의 pid, PSIZE는 0). 처음의 읽는 쪽이던 `SHOW SESSION STATUS` 문장은 develop에 없던 것이라 없앴다(사용자 2026-12-10, [브로커 상태 조회 티켓](https://github.com/xmilex-git/workspace/issues/679); 모델 `docs/tla/CBRD-27430-status`).

그대로 둔 것: SSL 접속은 `DIRECT_HANDOFF_SSL_DB`로 보내고 접속 응답은 HANDOFF_ACK 뒤에 보낸다(B2-D9). TLS 컨텍스트는 develop의 CAS처럼 연결마다 만든다 — 옛 구현의 공유 `SSL_CTX`와 그 재적재는 이식하지 않았다. `broker_changer`의 CAS 번호 지정(`broker_changer <브로커> <N> ...`)은 DIRECT_HANDOFF 브로커에서 거절한다(세션 하나만 고르는 선택자는 만들지 않았다).

검증: `docs/tla/CBRD-27430-B2`(`ConfigPush`, `AclTable`, `LogLease`, `StatsKill`, `SslAck`). 2번과 ACL 적재 순서(적재 전체를 mutex로 직렬화)는 모델이 처음 설계에서 찾은 구멍이다. 결과 기록은 그 디렉터리 MAP.md의 `## Result`.

## Considered Options

- **`cas_*` 서버 파라미터(옛 방식)**: 기각(사용자) — 브로커 conf와 서버 conf에 같은 설정이 두 벌 생기고, 브로커마다 다른 값을 줄 수 없다.
- **서버가 브로커의 공유 메모리를 직접 읽기**: 기각 — 서버가 브로커의 shm key와 수명에 묶이고, 브로커 재시작 때 세션이 읽던 메모리가 사라진다. 접근 제어 표만은 예외다(2026-12-15): 살아 있는 브로커가 넘긴 접속의 검사 한 번에만 붙였다 떼므로 수명 문제가 없다.
- **세션이 브로커 공유 메모리의 CAS 행에 직접 쓰기**(`cubrid broker status`를 그대로 두는 길, 2026-12-10): 기각 — 같은 이유다. 세션은 브로커 재시작을 넘겨 살고, 브로커의 shm은 재시작 때 새로 생긴다.
- **새 조회 유틸리티(`cubrid sessionlist`)나 `SHOW SESSION STATUS`의 칸 추가**(2026-12-10): 기각 — 사용자: develop 그대로 `cubrid broker status`로 본다. 운영 스크립트가 읽던 출력과 `broker_changer`에 넘기던 ID가 그대로다.
- **읽는 쪽이 세션의 슬롯을 atomic 필드로 읽기**: 기각 — 필드마다는 온전해도 행은 요청 도중의 값이 섞인다. 통계 필드 전부를 atomic으로 바꾸는 것보다 경계마다 복사 한 번이 싸고, 모델의 단계도 하나다.
- **세션별 선택자(`broker_changer <브로커> <N>`)**: 기각 — CAS 번호는 없고, 로그 인덱스는 세션이 끝나면 다른 세션의 것이 된다.

## Consequences

- `broker_changer`의 "OK"는 그 브로커의 세션이 있는 모든 서버가 응답했다는 뜻이다. 응답하지 않은 서버가 있으면 "some sessions keep the previous setting"을 출력한다. 공유 메모리는 이미 바뀌었으므로 그 뒤의 핸드오프는 새 값을 갖는다.
- 브로커 conf 값은 세션이 로그인할 때의 사본에서 시작하므로, 브로커 없이 서버만 재시작해도 값이 유지된다.
- 로그 잠금 파일은 지우지 않는다(지우면 쥐고 있는 잠금 옆에 새 inode가 생긴다).
- 접근 제어 파일을 읽지 못하면 loopback 외에는 아무도 허용하지 않는다. 다시 읽기는 develop 처럼 `cubrid broker acl reload`다(고침 2026-12-15; 그 전에는 서버가 파일을 읽고 `cubrid server acl reload`로 다시 읽었다).
- KEEP_CONNECTION=ON 세션은 트랜잭션 밖 SESSION_TIMEOUT이 없다(연결이 곧 세션). 이 동작은 사용자 확인 대기 중이다(B2 해결 코멘트의 D-1). 2026-12-07 사용자 결정으로 ON 세션도 보관 세션 대상이 되어 "연결이 곧 세션" 전제가 바뀐다 — D-1 은 [ON 세션 보관 티켓](https://github.com/xmilex-git/workspace/issues/689)에서 같이 정한다(ADR 0060 Amended 절). 정해짐(2026-12-16, ADR 0097 결정 4): develop 처럼 트랜잭션 밖에서 `SESSION_TIMEOUT` 동안 쉰 ON 연결을 닫고 세션을 끝낸다.

## 추가 (2026-12-06, develop `7ccb5bc867` 머지, [develop 머지 티켓](https://github.com/xmilex-git/workspace/issues/664))

develop의 CAS statement cache(CBRD-28482: 닫힌 문장의 컴파일을 같은 연결의 다음 PREPARE가 다시 쓴다)를 세션이 그대로 갖는다.

- 브로커의 `MAX_CACHED_STMT_COUNT`는 `session_config`의 필드로 핸드오프와 함께 온다(`max_cached_stmt_count`). 로컬 thin csql의 기본 설정은 0(끔)이다 — develop의 csql에도 이 캐시는 없다.
- 캐시 저장소(`stmt_cache::store`)는 세션 스레드의 것(`CAS_TLS`)이고 세션의 핸들 테이블과 함께 해제한다(`hm_srv_handle_table_final`). 양보한 세션은 저장소를 비우고 끝나며, 재개한 스레드는 빈 저장소에서 시작한다 — CAS가 CHANGE CLIENT 때 캐시를 비우는 것과 같다.
- 컴파일 환경 버전(`db_compile_environment_version ()`)은 세션의 값이다(`csc_db ()->compile_env_version`). 서버 프로세스 전역으로 두면 한 세션의 SET·DDL이 다른 세션의 캐시까지 비우고, 증가가 스레드 사이에 경합한다.
- `restart_is_near ()`는 세션에서 항상 0이다. CAS는 프로세스가 재시작 크기의 80%를 넘으면 새 컴파일을 캐시에 넣지 않는데, 세션은 크기 때문에 재시작하지 않고 서버 프로세스의 크기는 한 세션의 캐시와 무관하다. 세션 하나의 캐시는 `MAX_CACHED_STMT_COUNT`개로만 묶인다(리드 판단, 사용자 확인 없음).

실측(`tools/fold-v2/harness/m664/smoke/smoke_m664.sh`, 같은 문장 600번 PREPARE·실행·닫기): 서버의 plan cache 조회가 캐시를 켠 브로커에서 603번, `MAX_CACHED_STMT_COUNT=0` 브로커에서 1803번 — develop `7ccb5bc867`의 CAS와 폴드 세션이 같다.

## 고침 (2026-12-15, [I3 티켓](https://github.com/xmilex-git/workspace/issues/675), 사용자 Q6 답과 오케스트레이터 Q8 답)

결정 1 의 "서버 파라미터는 ACCESS_CONTROL 3개뿐"을 바꾼다. 실측(`tools/fold-v2/harness/r675/i3-probe.sh` ACL·ACL2 단계): develop 은 브로커 conf `ACCESS_CONTROL=ON` 으로 허용 목록 밖 IP 를 -10018 로 거절한다. 허용 IP 의 접속은 `cubrid broker acl status` 의 LAST ACCESS TIME 에 찍힌다. 파일만 고치면 바뀌지 않고, `cubrid broker acl reload` 뒤에 바뀐다. 폴드는 이 conf 를 읽지 않아 모두 붙였다.

- **출처:** 브로커 conf 의 `ACCESS_CONTROL`·`ACCESS_CONTROL_FILE`·`ACCESS_CONTROL_DEFAULT_POLICY` 뿐이다. 서버 파라미터 `cas_access_control`·`cas_access_control_file`·`cas_access_control_default_allow` 와 서버의 ACL 파서는 없앤다.
- **검사:** 서버 세션이 로그인 전에, 넘겨받은 접속마다 한 번 검사한다. 세션 설정의 `broker_shm_id` 로 그 브로커의 shm 을 붙이고, develop 의 `access_control_check_right` 를 ACL 세마포어 아래에서 부른 뒤 뗀다. 표, reload, `acl status`, LAST ACCESS TIME 이 develop 과 같다.
- **붙이지 못하면** loopback 만 허용한다(파일을 읽지 못할 때의 규칙과 같다).
- **브로커를 거치지 않는 직접 접속(DIRECT_CONNECT)은 검사하지 않는다.** develop 에서도 ACL 은 브로커 접속에만 있다.
- `cubrid server acl reload` 는 develop 의 서버 접근 제어(`access_ip_control`)만 다시 읽는다.
- 모델 `docs/tla/CBRD-27430-B2` 의 `AclTable`(서버의 표 적재 순서)은 지운다. 검사는 develop 의 프로세스 사이 세마포어 규약을 그대로 쓴다.
