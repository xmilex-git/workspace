---
status: accepted
date: 2026-12-06
---

# 폴드는 관리 유틸리티와 HA 데몬까지 서버로 옮기고 libcubridcs를 지운 뒤에 머지한다

CAS 폴드(CBRD-27430, PR 7837)는 드라이버와 csql의 경로만 서버로 옮기고, 관리 유틸리티와 HA 데몬은 "유틸리티 채널"(#126 D7/D8: legacy client RPC 존치, `libcubridcs` 무이동)로 남겨 두기로 했었다. 사용자가 2026-12-06에 이 결정을 바꿨다: **밖의 도구는 서버에 명령만 보내는 얇은 명령어 도구로 남고, 기능은 전부 서버 안에 있어야 하며, 그렇게 되기 전에는 PR 7837을 머지하지 못한다.** 이유는 사용자가 현실에서(오프라인으로) 받은 피드백이다. [지도 티켓 #656](https://github.com/xmilex-git/workspace/issues/656)의 그릴링에서 정했다.

## 결정 (사용자 2026-12-06, R2·R4는 오케스트레이터가 규칙으로 답함)

1. **머지 전제의 범위는 전부다.** `cub_admin`의 CS 유틸리티 25개(CS 전용 14 + SA·CS 겸용 11, `loaddb`·`unloaddb`·`compactdb` 포함)와 HA 데몬(`copylogdb`, `applylogdb`)·`applyinfo`의 실행 로직을 서버로 옮기고, legacy client RPC와 `libcubridcs`·`libcubridcs_mc` 타깃, `CS_MODE` 컴파일을 지운다.
2. **한 PR, 단계 커밋, 최종 게이트는 맨 뒤.** 지도 #618 안의 단계 티켓(U0 공통 틀과 조회형 → U1 서버 작업형 → U2 `loaddb`·`unloaddb`·`compactdb` → U3 HA 데몬 → U4 라이브러리·`CS_MODE` 삭제)으로 `cas-fold-v2` 위에 쌓고 PR은 7837 하나다(ADR 0025). 최종 게이트는 U4 뒤의 최종 head에서 한 번 돈다.
3. **얇은 도구는 thin csql과 같은 길로 서버에 닿는다.** 폴드 세션을 열고, 유틸리티별 요청을 보내 서버가 실행한 결과 텍스트를 받으며, 파일 바이트는 스트림 세션(CBRD-26961)으로 싣는다. legacy RPC 위에 "유틸리티 실행" 요청을 얹지 않는다.
4. **SA 쪽은 그대로다.** `libcubridsa`, `SA_MODE` 빌드, SA 전용 유틸리티, 겸용 유틸리티의 `-S`, `csql -S`는 남는다. 서버 없이 돌아야 하는 `createdb`·`restoredb`가 있기 때문이다.
5. **마스터와 브로커는 바이너리로 남는다.** `cub_master`, `cub_commdb`, 브로커 계열, `cmdep`/`cmstat`은 client 절반이 없는 작은 공용 라이브러리(기존 base·connection 소스를 묶은 CMake 타깃)로 링크한다.
6. **유틸리티 채널 결정을 대체하고 외부 단절을 받아들인다.** (a) #126 D7/D8의 유틸리티 채널은 PR 7837 안에서 폐기한다. (b) `dbi.h`의 `db_*` API를 `libcubridcs`로 링크하던 외부 C 프로그램은 CS 모드로 접속하지 못한다(SA는 `libcubridsa`, 원격은 CCI). 호환 라이브러리는 만들지 않는다. (c) `cub_cas` 전용으로 남은 소스는 U4에서 지우고, 게이트웨이(`cub_gateway`, `cub_cas_cgw`)는 재링크만 한다.

7. **원격 지정(`db@host`)은 남는다.** develop에서 되는 명령이므로, 얇은 명령어 도구는 그 호스트의 `cub_master`로 붙고 마스터가 소켓을 서버에 넘겨 서버가 폴드 세션으로 입양한다. 수락 조건은 develop과 같고(이 호스트 또는 HA 노드에서 온 연결) 로그인은 비밀번호 검사를 거친다. 브로커를 거치지 않는다. (오케스트레이터가 규칙으로 답함: develop에서 도는 문장은 계속 돈다)
8. **출력과 종료 코드는 옮기기 전과 같다.** stdout·stderr·종료 코드를 옮기기 전 빌드와 줄 단위로 비교하고, 다른 줄은 전부 나열해 사유를 적은 것만 허용한다. 진행 출력은 서버가 만드는 대로 내려보내고, Ctrl-C는 thin csql의 취소 경로(ADR 0079)로 서버 작업을 멈추며, 도구가 죽으면 서버는 그 작업을 중단하고 롤백한다. (같은 규칙)
9. **파일은 명령을 실행한 호스트의 것이다.** 유틸리티가 지금 명령을 실행한 호스트에서 읽고 쓰는 파일(`loaddb` 입력, `unloaddb` 출력, `-o` 출력 파일)은 도구가 열어 스트림 세션으로 싣는다. 서버가 직접 쓰는 것(`backupdb -D`)은 그대로 서버 호스트다. 서버 쪽 경로를 읽는 새 옵션은 만들지 않는다. (같은 규칙)

10. **얇은 명령어 도구는 서버와 같은 OS 사용자만 실행한다.** 로컬 접속은 thin csql과 같은 UNIX 소켓(`DIRECT_CONNECT`, ADR 0075)이고 서버는 `SO_PEERCRED`로 자기와 같은 OS 사용자만 받는다. 사용자·비밀번호 규칙은 유틸리티마다 지금 그대로다(`-u`/`-p`를 받는 것은 그 계정으로, DBA 비밀번호를 묻는 것은 그대로 묻고, 비밀번호 없이 DBA로 돌던 것은 OS 사용자 확인만으로 DBA 권한). 지금 되는 것을 좁히는 변화다: develop은 admin 유틸리티 연결을 주소만으로 판정해(`boot_sr.c` `css_peer_is_this_host`) 같은 호스트의 다른 OS 계정도 비밀번호 없이 받는다. (사용자 2026-12-07)
11. **HA 데몬은 slave 서버 안의 스레드가 된다.** 로그 수신기는 slave `cub_server`가 마스터 서버에 직접 거는 서버 간 연결 하나로 로그 페이지를 받아 지금과 같은 위치·형식의 사본 로그를 쓰고, 적용기는 서버 안의 내부 폴드 세션(소켓 없는 세션 컨텍스트)으로 지금의 적용 로직을 그대로 돌린다. 사본 로그 파일과 `db_ha_apply_info`의 형식은 바뀌지 않는다. (사용자 2026-12-07)
12. **heartbeat 명령은 그대로, 마스터는 요청을 보낸다.** `cubrid heartbeat start/stop/status`와 `copylogdb|applylogdb start|stop`, status의 항목은 남고, `cub_master`는 프로세스를 띄우는 대신 서버에 수신기·적용기의 시작·중지를 요청한다. 에러로 끝난 수신기·적용기는 그 스레드 묶음만 끝나고 지금 프로세스를 다시 띄우던 규칙으로 다시 시작되며, 적용기의 메모리 한도 재시작은 스레드 묶음과 세션 워크스페이스를 버리고 다시 시작하는 것으로 옮긴다. 받아들인 대가: 적용기의 크래시(SIGSEGV)는 slave 서버를 죽이고, status의 pid 칸은 서버의 것이 된다. (사용자 2026-12-07)

## U0에서 정한 것 (2026-12-07, [U0 공통 틀과 조회형 유틸리티](https://github.com/xmilex-git/workspace/issues/666))

결정 3·8·10을 코드로 옮기면서 작업 세션이 정했다. 13은 오케스트레이터가 답했고, 14–17은 규칙(가장 작은 변경, 지금의 구조)으로 정해 보고한 것이다.

13. **원격 지정의 구현은 따로 한다.** 결정 7의 경로(마스터가 넘긴 소켓의 입양)는 [원격 지정 티켓](https://github.com/xmilex-git/workspace/issues/682)이 TLA+ 모델과 함께 만든다. 그때까지 얇은 명령어 도구의 `db@다른호스트`는 legacy로 떨어지지 않고 `connecting to a database server on another host (<host>) is not supported`로 끝난다. `db@localhost`와 이 호스트의 이름·주소는 로컬 소켓으로 간다.
14. **도구 쪽 코드는 `libcubridsa` 안에 있다.** `cub_admin`은 옮긴 유틸리티의 CS 실행에서도 `libcubridsa`를 열고(`UTIL_FUNCTION_ARG.thin`), 그 안의 유틸리티 함수가 thin csql의 접속·요청 코드(`csql_wire.c`)로 서버에 붙는다. 새 라이브러리는 만들지 않았다. 결정 5의 작은 공용 라이브러리가 생기면(U4) 거기로 옮길지 그때 정한다.
15. **요청은 thin csql의 요청 틀에 얹은 sub-command 하나다.** `CAS_FC_CSQL_REQUEST`의 `CAS_CSQL_SUB_UTILITY`가 유틸리티 이름, 정수 4개, 문자열 3개를 싣고, 서버의 `util_server_request ()`(`util_cs.c`를 서버 라이브러리에도 컴파일)가 그 세션의 스레드에서 유틸리티를 돌려 출력 파일·stdout·stderr·유틸리티 로그로 갈 텍스트를 청크로 돌려준다. 값의 뜻은 유틸리티마다 정한다. 주기적으로 찍는 유틸리티(`statdump -i`)는 한 요청 안에서 돌며 주기마다 부분 프레임을 보내고, 도구의 SIGINT는 thin csql의 취소로 그 요청을 끝낸다.
16. **비밀번호 없이 DBA로 돌던 유틸리티는 접속 헤더의 표시로 그것을 말한다.** 도구가 `UTIL_CONNECT_TRUST_OS_USER`를 싣고 비밀번호를 비워 보내면, 서버는 그 연결이 로컬 직결(`SO_PEERCRED`가 자기 OS 사용자)이고 client type이 관리 유틸리티일 때만 비밀번호 검사를 끄고 DBA로 로그인시킨다. 비밀번호를 준 실행은 그 비밀번호를 검사하고, `killtran`의 kill은 표시 없이 가서 지금처럼 DBA 비밀번호를 요구한다. 소켓 파일의 권한(0700)이 다른 OS 사용자를 먼저 막는다.
17. **`paramdump`의 client 구역은 서버 안 세션의 값이다.** 도구는 더 이상 DB client가 아니므로 자기 프로세스의 값을 찍지 않고, 서버가 그 세션의 client 파라미터를 찍는다. 옮기기 전과 6줄이 다르다: `error_log`·`call_stack_dump_activation_list`는 서버 프로세스의 값이 되고, `intl_number_lang`·`intl_date_lang`·`intl_collation`·`timezone`은 빈 값으로 나온다(fat client는 접속 때 DB의 언어와 서버 타임존을 자기 사본에 써 넣었고, 폴드 세션은 비워 두고 쓸 때 DB 기본값을 읽는다 — 동작하는 값은 같다).

## U1에서 정한 것 (2026-12-07, [U1 서버 작업형 유틸리티](https://github.com/xmilex-git/workspace/issues/667))

결정 3·8·9를 `backupdb`·`addvoldb`·`checkdb`·`vacuumdb`·`cleanfiledb`·`tde`·`flashback`·`checksumdb`에 옮기면서 작업 세션이 규칙(가장 작은 변경, 지금의 구조)으로 정해 보고한 것이다. 동시성에 닿는 20·21은 TLA+ 모델(`docs/tla/CBRD-27430-U1/`)로 확인했다.

18. **유틸리티 요청의 정수는 8개다.** 결정 15의 틀에서 `CAS_CSQL_UTILITY_INT_ARGS`만 4에서 8로 늘렸다(`addvoldb`의 크기와 옵션 유무 표시가 4개를 넘는다). 문자열은 3개 그대로이고, 이름 목록(`checkdb`·`flashback`·`checksumdb`의 테이블들)은 한 문자열에 이어 붙여 보낸다.
19. **서버 작업이 묻는 것은 응답 안의 청크로 도구에 간다.** 서버가 일하다 사용자에게 묻는 자리(`backupdb`가 이전 백업 위에 쓸 때의 계속 여부, `flashback`의 페이저와 트랜잭션 id 입력)는 `CAS_CSQL_CHUNK_PROMPT` 청크를 부분 프레임으로 보내고 도구의 답 프레임을 기다린다. 도구는 자기 터미널에서 옮기기 전과 같은 코드로 묻는다. 기다리는 동안 도구가 죽거나 끊으면 그 요청은 인터럽트된다. 백업의 콘솔 메시지도 같은 응답으로 도구의 stdout에 간다.
20. **`flashback`은 한 세션의 요청 셋이고, 세션 주인은 소켓 없는 연결일 수 있다.** 도구는 확인 → 요약 → 로그 정보 순으로 요청을 보내고, 요약과 로그 정보 사이의 상태(요약 맵, 범위)는 서버 세션이 든다. 서버의 flashback 세션 주인(`flashback_Owner`)은 소켓으로 살아 있음을 판정했는데, 폴드 세션의 연결 항목은 소켓이 없으므로 "세션을 가졌다"는 표시를 `client_id`로 바꾸고 소켓 없는 주인은 세션 종료 때 스스로 내려놓을 때까지 살아 있는 것으로 본다. 도구가 죽으면 세션 정리가 주인을 비운다.
21. **`tde`의 키 파일은 서버가 연다.** `tde`는 경로 인자가 없고 DB의 `_keys` 파일만 다루므로 결정 9의 "서버가 직접 쓰는 것"에 든다. 서버는 그 파일을 볼륨 캐시(`fileio_mount`)가 아니라 자기 디스크립터로 열고(백업이 같은 파일을 볼륨으로 마운트해 읽는 디스크립터를 닫지 않게), 프로세스 안의 뮤텍스를 trylock으로 잡는다. 동시에 온 두 번째 `tde`는 옮기기 전 파일 락이 거절하던 것과 같은 오류(`ER_IO_MOUNT_LOCKED`)로 끝난다. `tde`와 진행 중인 백업은 옮기기 전에도 서로 막지 않았고(옮기기 전 빌드에서 확인) 지금도 그렇다.
22. **`checksumdb`의 보고 파일은 도구가 쓴다.** `-r`의 `checksumdb_report.log`는 명령을 실행한 디렉터리의 파일이므로(결정 9) 도구가 열고, 서버는 그 내용을 출력 청크로 보낸다. `checksumdb.c`와 `flashback_cl.c`는 서버 라이브러리에도 컴파일한다.

옮기기 전과 다른 출력은 한 가지다: `db@다른호스트`의 오류 문구(결정 13).

## 고려한 선택지

- **PR 7837 머지 뒤 새 지도에서 정리** — 기각(사용자). 이 작업이 머지의 전제다.
- **유틸리티만 옮기고 HA 데몬은 `libcubridcs`로 남김** — 기각(사용자: "전부 옮겨야 해"). `libcubridcs`와 `CS_MODE`를 지울 수 없다.
- **사본 로그 없이 받은 로그를 바로 적용** — 기각. 복제 설계 자체의 변경이라 이 PR의 범위를 넘고, restoreslave·applyinfo·장애 뒤 재개가 사본 로그에 기대고 있다.
- **`db_*`를 CCI 위에 옮긴 호환 라이브러리** — 기각. `db_*`는 MOP과 워크스페이스를 밖으로 내보이는 API라 wire 위로 옮길 수 없다.

## 귀결

- 설계안(2026-11-23) 18장의 "applylogdb와 관리 유틸리티의 접속 경로는 당분간 지금의 내부 인터페이스를 유지한다"와 어긋난다. [설계안 검토 티켓 #657](https://github.com/xmilex-git/workspace/issues/657)의 피드백으로 넘긴다.
- 스펙 변화 목록(QA test.md·매뉴얼)에 들어가는 것: `db_*` CS 접속 단절, 다른 OS 계정의 유틸리티 실행 거절(결정 10), heartbeat status의 pid 칸과 HA 데몬 프로세스의 소멸(결정 12), `paramdump` client 구역의 6줄(결정 17).
- `applylogdb`를 서버 안으로 옮기는 U3이 가장 큰 조각이고 동시성에 닿는 변경이다(ADR 0082): 결정 11·12 위에서 TLA+ 모델로 시작한다.
- 작성자의 추정(사용자의 이유가 아님): 폴드가 client 소스를 서버 라이브러리에도 넣어 같은 코드가 server·sa·cs로 세 번 컴파일되는 상태가 이 결정으로 두 번(server·sa)이 된다.
