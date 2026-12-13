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

10. **얇은 명령어 도구는 서버와 같은 OS 사용자만 실행한다.** 로컬 접속은 thin csql과 같은 UNIX 소켓(`DIRECT_CONNECT`, ADR 0075)이고 서버는 `SO_PEERCRED`로 자기와 같은 OS 사용자만 받는다. 사용자·비밀번호 규칙은 유틸리티마다 지금 그대로다(`-u`/`-p`를 받는 것은 그 계정으로, DBA 비밀번호를 묻는 것은 그대로 묻고, 비밀번호 없이 DBA로 돌던 것은 OS 사용자 확인만으로 DBA 권한). 지금 되는 것을 좁히는 변화다: develop은 admin 유틸리티 연결을 주소만으로 판정해(`boot_sr.c` `css_peer_is_this_host`) 같은 호스트의 다른 OS 계정도 비밀번호 없이 받는다. (사용자 2026-12-07) 서버는 이 규칙을 세션의 사용자로 지킨다: develop에서 loaddb·unloaddb를 뺀 모든 도구가 DBA로 로그인하므로(`util_restart_as_dba`), 그 밖의 유틸리티 요청은 DBA 그룹이 아닌 세션에 `ER_AU_DBA_ONLY`로 거절되고, 요청 표의 `CHECK_AUTHORIZATION`은 그 위에 더해진다. 이 확인을 요청 표만으로 바꿨던 수정(fork `adfa6bdae9`)은 다른 호스트의 비-DBA가 서버 호스트의 TDE 키 파일을 읽고 바꾸게 해서 되돌렸다(#712).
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

## U2에서 정한 것 (2026-12-07, [U2 loaddb, unloaddb, compactdb](https://github.com/xmilex-git/workspace/issues/668))

**상태: 코드는 끝났고 성능 판정 하나가 남았다(2026-12-08).** 코드는 fork `cas-fold-v2`의 `f40f72bd8e`이고(`2702fd0e00` 위), 게이트 체인(U2 → U1 → U0 → M664 → …)을 0으로 통과했다. 아래 결정 가운데 23·24·28·30은 사용자 결정이고, 나머지는 작업 세션이 규칙으로 정한 것이다. 동시성에 닿는 28·29·30의 TLA+ 모델(`docs/tla/CBRD-27430-U2/`)은 디렉터리 전체 `RESULT: OK`다(MAP.md `## Result`). 남은 일: 결정 30의 판정인 성능 서버 측정(사용자 2026-12-08: "성능은 나중에 재고 다음 티켓 진행해"), 티켓은 그때까지 열려 있다.

23. **`loaddb`·`unloaddb`의 데이터 파일은 서버가 직접 연다. 결정 9를 대체한다.** 사용자(2026-12-07): "서버가 직접 그 파일을 열어서 보게 하는게 맞아." `loaddb`의 입력(스키마·인덱스·트리거·객체 파일, `--table`/`--ignore-class-file`의 목록)과 `unloaddb`의 출력(스키마·객체·인덱스·트리거 파일, 해시 파일, `-i` 목록)은 도구가 경로만 보내고 서버가 연다. 상대 경로는 도구를 실행한 디렉터리 기준이고, 새로 만드는 파일의 모드는 도구의 umask를 따른다(도구가 자기 디렉터리와 umask를 요청에 싣는다). 같은 호스트에서는 옮기기 전과 같은 파일이 같은 모드로 생긴다. 파일 바이트를 싣던 청크는 지웠다. 원격 지정에서는 이 파일들이 서버 호스트의 파일이 된다(옮기기 전에는 명령을 실행한 호스트의 파일이었다): 스펙 변화이고, 상대 경로의 처리는 [원격 지정 티켓](https://github.com/xmilex-git/workspace/issues/682)에서 정한다. → 원격 부분은 결정 48이 대체했다(사용자 2026-12-08).
24. **출력 텍스트로 가는 파일은 계속 도구가 쓴다.** 사용자(2026-12-07): "그건 네 추천대로 해." `-o` 출력 파일, `checksumdb -r`의 보고 파일(결정 22), `loaddb`의 `<db>_loaddb.log`, `compactdb -i`의 목록 파일은 도구가 다룬다. 이유: 이것들은 서버가 만든 텍스트를 받아 적거나 작은 목록을 읽는 것이라 U0·U1의 출력 청크로 이미 옮기기 전과 같고, 서버가 열게 바꾸면 얻는 것 없이 U0·U1을 다시 열어야 한다.
25. **얇은 명령어 도구의 세션은 유틸리티의 client type을 그대로 쓴다.** `compactdb`(`ADMIN_COMPACTDB_WOS`)와 `loaddb`의 client type이 서버 안에서 하는 일(잠금 대기 없는 접속, 로드 세션)을 가르므로, 폴드 세션 입양이 관리 유틸리티·compactdb·loaddb의 client type을 받는다(`BOOT_THIN_UTILITY_CLIENT_TYPE`).
26. **서버에 컴파일한 유틸리티 소스의 콘솔 출력은 요청의 스트림으로 간다.** `stdout`·`stderr`·`fopen`·`remove` 등은 그 파일 안에서 요청의 스트림과 도구 기준 경로 함수(`util_server_*`)로 바뀐다(`utility.h`의 `UTIL_SERVER_TOOL_CONSOLE`). 클라이언트 프로세스가 `exit`로 끝내던 자리는 요청의 오류로 끝난다.
27. **`loaddb`의 Ctrl-C는 트랜잭션 인터럽트로 온다.** 도구의 시그널은 thin csql의 취소 경로(ADR 0079)로 그 세션의 트랜잭션을 인터럽트하고, 서버 안의 로드 루프가 그것을 옮기기 전 시그널 핸들러가 세우던 표시로 읽는다. 출력("interrupt ...", 마지막 커밋 줄, 종료 코드 3)은 옮기기 전과 같다. 한계: 다른 사유의 인터럽트(killtran)도 같은 문구로 끝난다.
28. **`unloaddb --thread-count`의 추출·기록 스레드는 서버 스레드다.** 사용자(2026-12-07): "추출 스레드를 서버 워커 스레드로 만들어야해. 직접 파일 열어서 보는." 클래스마다 세션 스레드가 스레드 엔트리를 가진 스레드 N+1개를 띄우고 조인한다. 스레드는 세션 스레드의 실행 상태(실행 구조체 셋, `process_class`의 프레임, 워크스페이스의 클래스 구조)를 읽기로 빌리고, 레코드는 서버 스레드가 읽는 방식으로 디코딩하며, 자기 출력은 자기 텍스트에 모았다가 세션 스레드가 조인 뒤에 도구로 보낸다(요청의 출력 스트림은 세션 상태를 건드리므로 세션 스레드만 쓴다). A4의 "세션마다 워크스페이스 하나, 브래킷의 스레드 하나"는 "브래킷의 스레드가 자기가 띄운 스레드에 빌려주고, 떠나기 전에 조인한다"로 넓어진다. 스레드를 만들지 못하거나 가져오기가 예외로 끝나도 조인한 뒤에 오류로 끝난다(옮기기 전에는 프로세스가 `_exit`).
29. **한 실행의 전역 변수는 실행 구조체다.** `unloaddb`의 파일 전역 변수(`unloaddb.c`, `unload_object.c`, `unload_object_file.c`)는 서버에서 요청마다 만드는 구조체의 멤버가 되고(`UNLD_VAR`), 여러 도구의 unload가 동시에 돌아도 섞이지 않는다. `pr_Inhibit_oid_promotion`은 서버에서 스레드 로컬이다: 프로세스 전역일 때 동시에 도는 unload 둘이 저장·복원을 엇갈려 값을 켜진 채로 남겼고, 다음 세션의 클래스 디코딩이 MOP 대신 OID를 넣어 서버가 죽었다.
30. **목록이 꽉 차 기다리는 세션 스레드는 그 영역을 직접 추출한다.** 사용자(2026-12-07): "U2 안에서 세션 스레드 추출". 기본 `unloaddb -C`의 wall time은 추출 스레드 하나가 정했고(가져오기 비용은 추출의 1/5 수준), 가져오기 스레드는 목록이 꽉 차면 기다리기만 했다. 꽉 찬 목록 앞에서 세션(가져오기) 스레드가 자기가 가져온 영역을 추출 스레드와 같은 방식으로 추출한다. 설계는 `UnloadLend` 모델에 먼저 넣어 확인하고 구현했다: 세션 스레드는 목록에 자리가 없을 때만 직접 추출하고(목록에 넣는 스레드는 자기뿐이라 "자리 있음"을 본 뒤의 넣기는 기다리지 않는다), 자기가 추출한 텍스트는 추출 스레드를 모두 조인한 뒤 기록 스레드를 끝내기 전에 큐에 넣는다. 판정 기준은 기본 `unloaddb -C`의 wall time이 옮기기 전 빌드보다 줄었는가이고, 그 판정은 성능 서버 측정에서 내린다(아직 재지 않았다).

옮기기 전과 다른 출력: `db@다른호스트`의 오류 문구(결정 13), 서버가 내려가 있을 때 `compactdb`·`unloaddb`의 종료 코드(159 → 91: 도구가 마스터를 거치지 않고 서버의 소켓에 바로 붙는다), 도구를 `kill -9`한 뒤의 `compactdb`(옮기기 전 서버는 "COMPACTDB already started"를 남겼고 지금은 세션 정리가 푼다). 디버그 빌드에서만: 객체 파일에 쓸 수 없을 때 옮기기 전 클라이언트는 assert로 죽었고 지금은 종료 코드 1로 끝난다(release는 전후가 같다).

성능(성능 서버 perf-node0, release, 5M 행, 번갈아 잰 값): `loaddb -C` 4592 → 4374 ms, `unloaddb -C --thread-count 8` 871 → 548 ms(−37%), `--thread-count 0` 범위 겹침. 기본 `unloaddb -C`(추출 스레드 1개)는 처음 2631 → 2878 ms(+9.4%)였고, 행마다 읽는 스레드 로컬 셋(실행 구조체 포인터, `pr_Inhibit_oid_promotion`, 오류 컨텍스트 포인터)을 initial-exec TLS 모델로 바꾼 뒤 2630~2641 → 2633~2645 ms로 같아졌다(6회씩). 기본 경로의 wall time은 추출 스레드 하나가 정하므로 가져오기가 RPC에서 프로세스 안 호출로 바뀌어도 줄지 않는다; 줄어든 것은 CPU다(도구의 소켓 수신이 없어짐). 이 문단의 수치는 세션 스레드 추출(결정 30)을 넣기 전, `218feba273` 기준의 것이다.

결정 30 이후의 성능 서버 표(적재, 기본, 8스레드, 0스레드; 옮기기 전 = `2702fd0e00` release `d276454a175b`, 옮긴 뒤 = `f40f72bd8e` release `7f837e47ec71`)는 아직 재지 않았다. 판정용이 아닌 참고 수치(개발 호스트, 다른 작업이 도는 중, 1M 행, 기본 `unloaddb -C`, 3회씩, rebase 전 빌드): 옮기기 전 477/495/482 ms, 세션 스레드 추출 뒤 339/306/306 ms; 결과 파일은 정렬하면 같다.

## U3에서 정한 것 (2026-12-08, [U3 HA 데몬](https://github.com/xmilex-git/workspace/issues/669))

**상태: 그릴링 끝, 구현은 아래 "U3 구현에서 정한 것".** 구현은 [원격 지정 티켓](https://github.com/xmilex-git/workspace/issues/682) 뒤다(36). 31–33은 사용자 결정, 34–42는 작업 세션이 잠긴 규칙이나 모델로 정하고 오케스트레이터가 받은 것이다. TLA+ 모델은 `docs/tla/CBRD-27430-U3/`(`HaGroup` 제어면, `ApplyOwner` 적용기 간 배타, `ApplySlots` 승격 조건의 상태표)이고 결과는 MAP.md `## Result`에 있다.

31. **이 노드의 서버가 떠 있지 않으면 로그 수신기도 없다. 결정 12의 받아들인 대가에 더한다.** 옮기기 전 `copylogdb`는 로컬 `cub_server`와 무관하게 돌아서, slave 서버가 죽었거나 복구 중이어도 로그가 slave 호스트 디스크에 쌓였고 sync 모드의 master 커밋은 그 기록을 기다렸다. 옮긴 뒤 master는 `copylogdb`가 죽었을 때처럼 혼자 커밋하고, slave 서버가 뜬 뒤 수신기가 사본 로그의 마지막 페이지부터 따라잡는다. `cubrid heartbeat copylogdb start`도 로컬 서버가 떠 있어야 된다. (사용자 2026-12-08)
32. **`ha_apply_max_mem_size`는 그 적용기 세션이 잡은 메모리에 건다.** 세션 워크스페이스와 적용기의 로그 페이지 캐시·레코드 풀이다. 옮기기 전에는 프로세스 전체 크기였고(`la_check_mem_size`), "시작 때 크기의 2배" 조건은 프로세스 크기 전용이라 없앤다. (사용자 2026-12-08)
33. **멈추지 않는 수신기·적용기는 그 노드의 서버를 SIGKILL해서 끝낸다. 결정 12의 받아들인 대가에 더한다.** 중지 요청은 종료 표시, 적용기 세션 트랜잭션의 인터럽트, 수신기 소켓의 shutdown이다. 수신기·적용기의 대기 지점이 모두 이 중지에 깨어나는 것은 구현의 의무이고 기록 실행으로 확인한다. 그래도 `ha_max_process_dereg_confirm`회(기본 120회 × 500ms = 60초) 안에 끝나지 않으면 `cub_master`가 그 노드의 `cub_server`를 SIGKILL하고(`hb_resource_job_confirm_dereg`의 같은 줄, pid가 서버의 것) 지금의 서버 재기동 경로를 탄다. 대가: 따로 중지한 수신기·적용기가 60초 안에 끝나지 않으면 그 노드의 서버가 재기동된다(그 서버의 모든 세션과 다른 peer의 수신기·적용기가 같이 끝난다). `heartbeat stop`은 어차피 서버를 내리므로 추가 대가가 없다. 사용자는 "SIGKILL 단계 없이 서버를 내릴 때까지 남는다"를 거절했다: 옮기기 전 SIGKILL의 보장(반드시 끝나고 `cub_master`가 다시 시작할 수 있는 상태가 된다)을 지켜야 한다. 기각한 안: 서버의 HA 상태 변경(스레드를 끝내지 못한다, `HaGroup.mutant-no-escalation`), 코드 경로 보장만(코드 결함의 무한 루프는 가정 밖이다, `HaGroup.liveness-stop-assumed`), 스레드 강제 종료(래치와 잠금을 쥔 채 사라진다). 잠정: 사용자가 판단하기 애매해 구현하기 쉬운 쪽으로 둔 것이고, 구현 뒤 HA 담당자와 협의한다(사용자 2026-12-08). (사용자 2026-12-08, `HaGroup.liveness`)
34. **결정 11의 "slave 서버"는 각 HA 노드의 서버다.** develop은 모든 노드에서 peer마다 `copylogdb`·`applylogdb`를 띄운다. 한 서버 안에 peer 수만큼 수신기·적용기가 돌므로 `la_Info`·`logwr_Gl` 같은 파일 전역은 실행 구조체가 된다(결정 29와 같은 방식).
35. **수신기의 서버 간 연결은 결정 7의 입양 경로다.** peer 호스트의 `cub_master`가 소켓을 서버에 넘기고 서버가 client type `LOG_COPIER`의 폴드 세션으로 입양한다. 수락 조건은 develop과 같다: HA 노드 주소에서 온 `LOG_COPIER`는 비밀번호 없이 받는다(`copylogdb`가 지금 그렇게 붙는다). 보내는 쪽 서버의 `xlogwr_get_log_pages`와 로그 flush 스레드의 핸드셰이크는 그대로다. 결정 1이 legacy client RPC를 지우므로 다른 길은 없다.
36. **U3의 구현은 원격 지정 티켓 뒤다.** 수신기의 연결(35)과 `applyinfo -r`(37)가 그 입양 경로를 쓴다. U3는 그릴링과 모델을 먼저 끝낸다. (오케스트레이터 2026-12-08)
37. **`applyinfo`는 얇은 명령어 도구다.** 로컬 부분(반영 정보, 사본 로그 정보)은 서버가 실행해 텍스트를 돌려주고, `-r <host>`는 도구가 결정 7의 원격 경로로 그 호스트에 붙는다.
38. **손으로 실행하는 `cubrid copylogdb`·`cubrid applylogdb`는 남는다.** 얇은 명령어 도구가 `cub_master`에 시작을 요청하고 그 묶음이 끝날 때까지 붙어 있으며, SIGTERM은 중지 요청이고 종료 코드는 옮기기 전과 같다. 시작은 언제나 `cub_master`를 거친다(한 묶음의 시작을 두 곳이 정하지 않게). 에러로 끝난 뒤의 재시작은 지금처럼 `cub_master`가 한다.
39. **에러 로그 파일은 그대로다.** `<db>_copylogdb.err`, `<db>_applylogdb_<경로>.err`은 남고 그 묶음 스레드의 오류만 그리로 간다(결정 8; HA 셸 TC 488개 가운데 25개가 이 파일을 읽는다).
40. **락 파일은 그대로 두고 배타는 서버 안에서 한다.** `$CUBRID/var/APPLYLOGDB/<db>`와 사본 로그 경로의 락 파일(마지막으로 지운 아카이브 번호를 담는다)은 위치와 형식이 같다. 이 파일의 락은 프로세스 단위라 한 서버의 스레드끼리는 막지 못하므로, 소유 기록을 읽고 쓰는 구간은 서버의 뮤텍스가 감싼다(`ApplyOwner.mutant-no-mutex`: 두 적용기가 동시에 DB를 잡는다). 다른 peer의 기록이 있으면 그 적용기가 죽어 있어도 넘겨받지 않는 규칙은 그대로다. 같은 peer의 중복(`la_check_duplicated`)은 서버의 묶음 표가 막는다. 수신기는 사본 로그를 볼륨 캐시(`fileio_mount`)가 아니라 자기 디스크립터로 연다: 사본 로그의 볼륨 번호가 서버 자신의 활성 로그와 같다.
41. **`cub_master`의 항목은 그대로이고 요청은 지금의 master–서버 연결로 간다.** 시작·중지 요청과 "시작됨"·"끝남" 통지를 그 연결에 더한다. 여러 항목이 서버의 pid를 가지므로 항목은 인자로 찾는다. 서버가 죽으면 그 서버의 수신기·적용기 항목은 전부 dead가 되고 서버가 다시 등록한 뒤 다시 시작된다. 묶음의 끝남 통지는 그 묶음이 시작된 master 연결에만 보낸다(`HaGroup`의 `mutant-orphan-reports`). 세대 번호는 두지 않는다: 연결이 순서를 지키고 끝남 통지가 연결에 묶이면 필요 없다(`HaGroup.nogen-master`·`nogen-server`가 scale 경계에서 통과). 서버는 같은 종류·같은 peer의 묶음이 남아 있는 동안 시작 요청을 거절한다(`mutant-no-busy`).
42. **묶음은 그 세션이 unregister한 뒤에만 서버의 묶음 표에서 빠진다.** 끝남 통지도 그 뒤에 간다. 순서가 반대면 다시 시작된 적용기와 옛 세션의 항목이 상태표에서 겹친다(`ApplySlots.mutant-end-before-unreg`). 상태표의 루프 자체에 있는 구멍 후보(자기 항목보다 앞의 unregistered 항목을 잡는다)는 develop의 코드라 [따로 이슈](https://github.com/xmilex-git/workspace/issues/691)로 뗐고, U3의 모델은 고친 루프를 전제로 한다.

## 원격 지정에서 정한 것 (2026-12-08, [원격 지정 티켓](https://github.com/xmilex-git/workspace/issues/682))

설계 모델은 `docs/tla/CBRD-27430-remote/`(`tools/tla/tla-check` `RESULT: OK`, 구현 전 설계 spec)이다.

43. **원격 입양의 수락 판정은 develop과 같다. 결정 7의 "로그인은 비밀번호 검사를 거친다"와 결정 10의 원격 부분을 대체한다.** 사용자(2026-12-08): "develop 규칙 그대로". 비밀번호가 맞으면 어느 주소에서든 받고, 비밀번호 없이 DBA로 돌던 관리 유틸리티(결정 16의 표시)는 이 호스트나 HA 노드 주소에서 온 연결이면 비밀번호 없이 받으며, `LOG_COPIER`는 HA 노드 주소에서만 받는다(`boot_sr.c` `boot_check_client_admission`). 로컬 소켓의 OS 사용자 확인(결정 10)은 로컬에 그대로다. 기각한 안: 모든 로그인에 비밀번호 검사(HA 노드에서 `cubrid lockdb db@peer`처럼 비밀번호 없이 돌던 관리 명령이 DBA 비밀번호가 있는 DB에서 막힌다, `RemoteAdmit.mutant-policy-password`), 주소와 비밀번호 둘 다(다른 호스트에서 비밀번호로 붙던 것이 막힌다, `mutant-policy-addr-and-pw`). develop 실측: `tools/fold-v2/harness/r682/probe_admission.sh`(MAP.md "develop run").
44. **thin csql의 `db@다른호스트`도 `cub_master`로 붙는다.** develop의 `csql -u dba db@host`는 브로커 없이 되고 `--sysadm`·`--read-only`도 된다(같은 실측). 브로커는 `CUBRID_CSQL_BROKER_PORT`를 준 때만 쓴다. (오케스트레이터가 규칙으로 답함: develop에서 도는 문장은 계속 돈다)
45. **원격 접속의 비밀번호는 드라이버 프로토콜이 싣는 대로 간다.** 접속 프레임이 드라이버의 것(driver header + db_info)이라 SSL이 없으면 평문이다. develop의 legacy 접속은 일회용 challenge에 답하는 증명(CBRD-27445)이라 비밀번호가 선으로 가지 않았으므로 약해지는 점이다. 새 프로토콜은 만들지 않는다(결정 3). (사용자 2026-12-08)
46. **접속 프레임에는 제한 시간이 있다.** 마스터가 넘긴 연결의 첫 프레임이 `tcp_connection_timeout` 안에 오지 않으면 서버가 닫는다. 그동안 그 연결은 채널 하나를 쓸 뿐 자리를 쥐지 않는다(결정 47). develop에는 이 제한이 없다(등록하지 않은 연결이 자리를 쥔다).
47. **마스터가 넘긴 소켓은 원격 입양 채널이 된다.** 서버의 마스터 연결 스레드는 받은 소켓을 입양 관리자의 채널로 넣기만 하고, 로컬 UNIX 소켓의 연결과 같은 채널 스레드가 첫 프레임을 읽는다. `DIRECT_CONNECT`면 로컬과 같은 순서(`docs/tla/CBRD-27430-B5` `DirectConnectFd`가 검증한 것: 채널이 fd를 쥐다가 `send_mutex` → `registry_mutex` 아래에서 `stopping`을 다시 보고 넘긴다)로 세션이 되고, `CANCEL`이면 `handle_cancel`이 처리하고 닫는다. 원격 채널은 이 두 가지만 받는다(브로커 채널의 op는 로컬 소켓 전용). 접속 자리는 `DIRECT_CONNECT` 프레임을 읽은 뒤에 [I5](https://github.com/xmilex-git/workspace/issues/671) 결정 1의 규칙으로 잡으므로 결정 46의 제한 시간 동안 자리를 쥐는 연결이 없고, 이 세션은 브로커 자리가 없어 `SESSION_END`를 보내지 않는다. 채널을 넣는 스레드가 루프를 끝낸 뒤 `stop()`도 부르므로(`server_support.c` `css_init`) 둘은 겹치지 않고, 채널 스레드는 `stop()`이 join한다(`MasterAdopt.mutant-late-insert`·`mutant-no-join`). 처음 확인한 설계("마스터 연결 스레드가 자리를 잡고 세션을 직접 시작한다")를 그릴링 뒤에 고친 것이다(오케스트레이터 2026-12-08): 그 설계에는 결정 8의 Ctrl-C가 갈 길이 없었다. 취소는 두 번째 연결인데, 관리 유틸리티 자리는 `max_clients` 밖 1개이고 도구 자신의 세션이 그것을 쥐고 있어 자리가 필요한 취소 연결은 거절된다(`RemoteChannel.mutant-cancel-takes-seat`).
48. **원격 지정의 `loaddb`·`unloaddb`는 [파일 처리 티켓](https://github.com/xmilex-git/workspace/issues/693) 전까지 "not supported"이고, 결정 23의 원격 부분은 그 티켓이 대체한다.** 사용자(2026-12-08): 새 티켓으로 분리, 목표는 develop 동작(명령을 실행한 호스트의 파일). 결정 23대로 원격에서 서버 호스트의 파일을 여는 길은 택하지 않았다: 로컬 소켓은 `SO_PEERCRED`로 서버와 같은 OS 사용자만 받지만 `cub_master`가 넘긴 접속은 DB 비밀번호만 알고, 그 접속이 서버 OS 사용자 권한으로 서버 호스트의 경로를 읽고 쓰게 된다. 그때까지 도구는 U0의 문구("connecting to a database server on another host (...) is not supported")로 끝나고, 서버는 `cub_master`로 온 세션의 이 두 요청을 거절한다(`docs/tla/CBRD-27430-remote` claim A7 `NoToolFilesRemote`, `RemoteAdmit.mutant-files-remote`). 이 둘은 develop처럼 DBA 그룹이 아닌 사용자도 쓰므로 유틸리티 요청의 DBA 그룹 검사에서 뺀다. 스펙 변화 목록에는 넣지 않는다: 그 티켓이 [최종 게이트](https://github.com/xmilex-git/workspace/issues/662)를 막고, 머지 전에 develop 동작을 되찾는다. `compactdb`의 원격 지정은 열려 있다(develop과 같은 출력, 실측). → 설계는 결정 58–63이 정했다(구현 전).

## 원격 파일 처리에서 정한 것 (2026-12-08, [파일 처리 티켓](https://github.com/xmilex-git/workspace/issues/693))

**상태: 설계만 정했고 구현 전이다.** 설계 모델은 `docs/tla/CBRD-27430-files/`(`ToolFiles`, `ToolPaths`; `tools/tla/tla-check` `RESULT: OK`, 구현 전 설계 spec)와 `docs/tla/CBRD-27430-remote`의 `RemoteAdmit` A7·A8이다. 58–62는 오케스트레이터가 원칙("폴드는 develop 동작 그대로")으로 답했고 63은 사용자 결정이다.

58. **원격 입양으로 온 세션의 `loaddb`·`unloaddb` 파일은 도구가 연다. 결정 23의 원격 부분과 결정 48의 거절을 대체한다.** 서버는 그 세션에서 도구가 말한 경로를 열지 않고, 유틸리티 요청 안에서 파일 연산 프레임(열기, 오프셋 읽기, 쓰기, 닫기, 지우기, 접근 검사)을 세션 접속으로 보내며, 도구가 자기 호스트에서 실행해 답한다. 결정 19의 프롬프트 청크와 같은 틀이라 새 접속도 새 프로토콜도 없다. 로컬 소켓으로 온 세션은 결정 23 그대로 서버가 연다. `cub_master`로 온 접속은 주소가 이 호스트여도 원격으로 다룬다: OS 사용자를 보증하는 것은 로컬 소켓뿐이다(`RemoteAdmit` A7 `NoToolFilesRemote`, A8 `FilesRunRemote`). 기각한 안: 기록 스레드용 두 번째 접속(관리 유틸리티 자리가 1개라 결정 47의 취소 접속과 같은 이유로 거절된다), 서버 호스트에 임시로 받아 두었다가 옮기기(서버 디스크를 파일 크기만큼 쓴다).
59. **파일 연산마다 답을 받고 다음 프레임을 보낸다.** develop은 실패한 write에서 바로 멈춘다(`unload_object_file.c` `write_object_file`). 쓰기에 답을 받지 않고 닫을 때 알리는 안은 도구 호스트의 디스크가 찬 뒤에도 서버가 계속 추출해 보낸다(`ToolFiles.mutant-option-ack-at-close`). 대가: 쓰기 블록마다 왕복 한 번.
60. **`unloaddb`의 기록 스레드는 wire mutex를 잡고 자기 쓰기 프레임을 직접 보낸다.** 프레임의 머리부터 그 답까지 한 스레드가 mutex를 쥔다. 결정 28의 "요청의 출력 스트림은 세션 스레드만 쓴다"는 출력 청크에 그대로이고, 소켓만 mutex로 나눈다. 기각한 안: 세션 스레드만 소켓을 만지고 기록 스레드가 블록을 넘긴다 — 세션 스레드는 가득 찬 기록 큐에 넣기를 `error_occurred`까지 재시도하고, 기록 스레드는 넘긴 블록이 보내지기를 기다려 둘 다 영영 멈춘다(`ToolFiles.mutant-option-session-only`).
61. **답을 기다리거나 프레임을 보내다 막힌 스레드는 인터럽트에 포기하고, 포기한 요청은 그 세션 접속을 닫는다.** develop의 killtran은 멈춘 클라이언트의 트랜잭션도 끝낸다. 포기하지 않으면 멈춘 도구의 세션을 끝낼 길이 없고(`mutant-no-abandon`), 포기한 뒤 접속을 남기면 늦게 온 답을 다음 요청으로 읽으며(`mutant-keep-conn`), 포기한 뒤 다른 연산을 보내면 남의 답을 읽는다(`mutant-no-poison`). 받아들인 환경 가정: 죽지 않은 도구는 받은 연산을 수행하고 답한다. 멈춘 도구의 요청은 인터럽트가 올 때까지 남는다(develop도 멈춘 클라이언트의 세션은 남는다). 포기한 요청의 마지막 프레임은 유틸리티가 그때까지 찍은 것과 "서버를 잃었다"는 표식(`CAS_CSQL_CHUNK_LOST`)을 싣고, 도구는 그 출력을 보인 뒤 서버를 잃은 클라이언트로 끝난다(구현에서 정함, 사용자 2026-12-09: 합계 줄은 서버가 그때까지 센 값으로 develop과 같은 자리에). 실측 develop `7ccb5bc867`: 멈춘(SIGSTOP) 원격 `unloaddb`를 `killtran`하면 `unloaddb: Your transaction has been aborted by the system due to server failure or mode change.`, 종료 코드 1; 원격 `loaddb`는 `Start object loading.`, `Total N object(s) inserted, N object(s) failed.` 뒤에 `Server no longer responding.`(세 번), 종료 코드 3. 표식 없는 마지막 프레임을 보내면 `unloaddb`가 메시지 없이 1로 끝났고, 프레임을 보내지 않으면 `loaddb`의 합계 줄이 없었다. 도구를 잃은 `loaddb`는 도구의 인터럽트로 보지 않는다(`interrupt ...` 줄을 찍지 않는다). `Server no longer responding.`은 한 번만 찍는다(사용자: 세 번을 맞출 필요 없다). 반쯤 나간 프레임 뒤에는 마지막 프레임도 없다. 대가: 답을 1초 넘게 못 받은 채 인터럽트된 요청(멈춘 도구의 Ctrl-C 포함)은 도구의 인터럽트가 아니라 서버를 잃은 것으로 끝나고, 도구가 자기 파일을 닫는다.
62. **도구는 서버가 말한 경로를 그대로 열지 않고 자기 명령줄에서 나온 파일만 연다.** `loaddb`는 명령줄의 입력 파일과 스키마 파일 목록에 적힌 파일을 읽기로만, `unloaddb`는 `-i` 파일과 현재 디렉터리의 `unloaddb.cfg`를 읽기로, 출력 디렉터리 안의 출력 prefix로 시작하는 이름을 쓰기로 연다(`ToolPaths`). develop의 클라이언트는 서버의 말로 파일을 연 적이 없다. 구현(2026-12-08): 현재 디렉터리의 `unloaddb.cfg`는 읽는 코드가 빌드에서 빠져 있어(`unload_object.c` `read_unload_cfg`, `USE_CFG_FILE_TUNNING_TEST`) 도구가 그 경로를 다른 경로처럼 거절한다.

63. **원격 입양으로 온 세션의 `unloaddb` 해시 파일은 서버가 자기 임시 영역에 만든다.** 사용자(2026-12-08): "서버 임시 영역". 해시 파일(`--hash-file`, `file_hash.c` `fh_create`)은 결과가 아닌 작업 파일이고 페이지 단위로 임의 읽기·쓰기를 하므로 선으로 실으면 페이지마다 왕복이다. 이름은 서버가 정하므로 도구가 서버 경로를 지정하는 길은 없다. `--hash-file`로 준 경로는 도구가 만들 수 있는지만 확인해(만들고 지운다) 만들 수 없는 경로의 오류를 develop과 같게 둔다(`ToolPaths` C12 `HashNotOnTool`). 대가(스펙 변화): develop은 unload가 도는 동안 그 파일이 명령을 실행한 호스트에 있고 도구가 `kill -9`로 죽으면 남는데, 원격 폴드에서는 그 호스트에 해시 페이지가 생기지 않는다.
64. **서버는 `DIRECT_CONNECT`를 받아들이면 세션의 접속 응답보다 먼저 `DIRECT_ACCEPT` 프레임을 보내고, 보낸 쪽은 그 프레임까지만 `connection_timeout`으로 기다린다([#695](https://github.com/xmilex-git/workspace/issues/695)).** develop의 클라이언트는 `SERVER_CONNECTED`까지만 `connection_timeout`(기본 5초)으로 기다리고 그 뒤의 로그인에는 제한이 없다(`connection_cl.cpp` `css_connect_to_cubrid_server`). 서버는 IP·접속 수 검사 뒤에 `SERVER_CONNECTED`를 보낸다(`master_connector.cpp` `request_new_client`). `DIRECT_ACCEPT`는 같은 자리다: `handle_direct_connect`의 검사를 지나 세션 스레드에 fd를 넘기기 직전이다. 접속은 받지만 응답하지 않는 서버나 `cub_master`에는 develop처럼 `connection_timeout` 뒤 -677로 끝나고, 로그인이 그보다 오래 걸리는 바쁜 서버의 접속은 develop처럼 성공한다. thin csql·명령 도구(`csql_wire.c` `wire_wait_first_frame`)와 HA 로그 수신(`log_writer.c` `logwr_peer_connect`)이 같다. 로컬 유닉스 소켓의 `connect ()`도 같은 제한을 받는다(멈춘 서버의 대기열이 차면 `connect ()`가 기다린다). 드라이버(JDBC/CCI) 프로토콜은 그대로다: 드라이버는 브로커의 `HANDOFF`로 오고 `DIRECT_CONNECT`를 보내지 않는다. 기각한 안: 첫 응답 전체에 `connection_timeout`을 건다 — 로그인이 5초를 넘는 서버에서 develop이 성공하던 접속이 실패한다.
65. **`cub_master`가 응답하지 않아도 같은 호스트의 csql·명령 도구는 접속한다.** 사용자(2026-12-09): 유지. 폴드의 로컬 접속은 서버의 유닉스 소켓으로 바로 가고 `cub_master`를 거치지 않는다(`csql_wire.c` `wire_connect_local`). develop은 로컬 접속도 `cub_master`를 거치므로 멈춘(`SIGSTOP`) `cub_master`에서 `connection_timeout` 뒤 -677로 끝난다(실측: develop 5.0초 뒤 종료 코드 1, 폴드 즉시 성공). develop에 맞추려면 접속마다 `cub_master` 왕복을 새로 넣어야 하고, 그것은 되던 접속을 지키는 일이 아니라 실패를 만드는 의존성이다. `cub_master`를 거치지 않아 잃는 접속 대기 자리는 없다: 로컬 csql 200개·500개를 한꺼번에 붙이면 develop과 폴드 모두 전부 성공하고(서버를 2초 멈춘 경우 포함, 최장 2.1~2.5초) 유닉스 소켓의 `connect ()`는 대기열이 차도 자리가 날 때까지 기다린다. 원격 지정(`db@host`)은 `cub_master`를 거치므로 develop과 같이 실패한다.
66. **브로커는 드라이버의 접속을 위해 서버의 응답을 기다릴 때 `connection_timeout`을 따른다([#696](https://github.com/xmilex-git/workspace/issues/696)).** 채널을 여는 `HELLO`·`RESYNC`와 접속을 넘기는 `HANDOFF`의 응답 대기(`broker_direct.cpp` `channel_request`)가 상수 5초 대신 `cubrid.conf`의 `connection_timeout`이다(공통 섹션의 값, 브로커 시작 때 읽음). 음수는 제한 없음, 0은 이미 와 있는 응답만 받는다(develop도 0이면 모든 접속이 -677이다). `CANCEL`·`STATUS`·`SESSION_CONFIG`·`YIELD_TRY`는 develop의 CAS가 서버에 묻지 않던 요청이라 5초 그대로다. 시간이 지난 뒤의 동작은 바꾸지 않았다: 브로커는 채널을 끊고, 이미 서버로 넘어간 접속에는 아무것도 쓰지 않는다(서버의 세션과 같은 소켓에 쓰게 되므로 -677을 보내는 안은 기각). develop과의 대응(실측, 서버 `SIGSTOP`, JDBC `connectTimeout=30`): 서버 접속이 없던 CAS는 `connection_timeout` 뒤 -677로 끝나고(2 → 2.4초, 5 → 6.1초), 채널이 없던 폴드 브로커는 같은 시간 뒤 헤더 ack 자리에서 -10017로 거절한다(2 → 2.7초, 5 → 5.7초; 오류 코드는 ADR 0078의 "listen 중인 서버가 없음"과 같다). 이미 서버에 붙어 있던 CAS는 제한 없이 기다려 드라이버가 자기 `connectTimeout`에 -21141을 받고, 채널이 있는 폴드 브로커의 드라이버도 같다. 대가(스펙 변화, 사용자 2026-12-09: 유지): 서버가 `connection_timeout`보다 오래 멈췄다가 드라이버의 `connectTimeout` 전에 깨어나면 develop의 붙어 있던 CAS는 접속에 성공하고 폴드는 그 접속을 닫는다 — `HANDOFF` 대기에 제한이 없으면 브로커의 dispatch 스레드가 멈춘 DB 하나에 묶여 그 브로커의 새 접속이 모두 막힌다. `connection_timeout=-1`이면 채널이 없던 브로커의 수신 스레드가 `HELLO` 응답을 제한 없이 기다려 드라이버는 헤더 ack를 기다리다 -21024로 끝난다(실측 6.6초; develop은 `connectTimeout`에 -21141).

## U3 구현에서 정한 것 (2026-12-08, [U3 HA 데몬](https://github.com/xmilex-git/workspace/issues/669))

작업 세션이 결정 31–42와 모델 위에서 정한 것이다. 구현 스펙 `HaGroupImpl`이 설계 스펙 `HaGroup`을 정제하고, 계측 빌드의 기록 실행을 `HaGroupImpl`·`ApplySlots`·`ApplyOwner`·`CopyLogFd`가 받아들인다(`docs/tla/CBRD-27430-U3/MAP.md`).

49. **master–서버 사이의 요청과 통지는 그 묶음의 인자 문자열만 싣는다.** `cub_master` 항목의 인자(`cub_admin copylogdb -L <경로> -m <모드> <db>@<host>`)가 묶음의 이름이고, 서버는 그 안의 종류와 사본 로그 경로로 "한 peer에 한 종류 하나"를 지킨다. 통지는 묶음 스레드가 큐에 넣고 서버의 master 연결 스레드가 요청과 요청 사이에 보낸다.
50. **멈추는 서버는 통지를 보내지 않는다.** HA 서버는 `cub_master`를 잃으면 스스로 끝나고(다시 등록하지 않는다), 그때와 정상 종료 때 묶음을 모두 멈춘 뒤 내려간다. `cub_master`는 연결이 닫힌 것으로 그 서버의 수신기·적용기 항목을 dead로 만든다. 멈추는 중에 통지를 보내면 `cub_master`가 곧 사라질 서버에 다시 시작을 요청한다(`HaGroupImpl.mutant-notice-while-stopping`).
51. **다시 시작해도 같은 에러를 만나는 묶음은 "영영 끝남"을 알리고 `cub_master`는 그 항목을 지운다.** 옮기기 전 프로세스가 스스로 deregister하고 끝나던 세 경우다: 사용자가 시작 페이지를 준 한 번짜리 복사, 형식이 틀린 `ha_replica_time_bound`, peer가 그 로그 페이지를 더는 줄 수 없는 수신기(`ER_HA_LW_FAILED_GET_LOG_PAGE`). 설계 스펙에 통지 종류와 C7 `QuitRemoves`를 더했다(`HaGroup.mutant-quit-as-ended`).
52. **중지 요청은 항목을 deregister하는 구간 안에서 나간다.** 뒤의 job이 보내면 그 사이에 온 "끝남" 통지가 항목을 다시 시작시킨다(`HaGroupImpl.mutant-stop-from-job`).
53. **중지가 인터럽트한 트랜잭션 뒤에는 아무것도 커밋하지 않는다.** 중지 요청은 적용기 세션 트랜잭션의 인터럽트라 적용 중이던 트랜잭션이 적용 목록에서 빠진다. 그 뒤에 시간 주기 커밋이 반영 위치를 저장하면 재시작한 적용기가 그 트랜잭션을 건너뛴다(락 대기 중 중지에서 `ALTER TABLE` 하나가 slave에 빠지는 것을 재현했다). 중지를 본 적용기는 반영 위치를 저장하지 않고 끝난다. 옮기기 전에는 SIGTERM이 트랜잭션을 끊지 않아 없던 경로다.
54. **손으로 실행한 도구는 `cub_commdb`로 `cub_master`와 말한다.** 시작 요청 뒤 1초마다 항목이 있는지 묻고, SIGTERM·SIGINT를 받으면 deregister를 요청한다. 종료 코드는 옮기기 전처럼 중지된 뒤 1이다. 출력되던 "signal을 받아 스스로 종료" 메시지는 묶음 스레드의 에러 로그 파일로만 간다.
55. **`applyinfo`의 로컬 부분은 이 노드의 서버가 떠 있어야 한다.** 옮기기 전에는 서버 없이 사본 로그 파일을 읽었다(`-L`만 준 경우). 결정 31과 같은 대가다.
56. **`LOG_COPIER`는 서버의 HA 상태와 무관하게 받는다.** 옮기기 전 빌드에서 maintenance 모드 서버의 로그를 `copylogdb`가 받는 것을 실측했다(2노드 컨테이너, `logwr_get_log_pages` 응답). 폴드 세션의 HA 상태 판정에 그 예외를 둔다.
57. **락 파일의 `fcntl` 락은 서버 프로세스가 쥔다.** 한 서버의 두 적용기는 결정 40의 뮤텍스가 막고, 락 파일은 옮기기 전 버전의 프로세스와 겹쳐 도는 것을 막는 데만 남는다.

스펙 변화 목록에 더하는 것: `applyinfo`가 서버를 요구하는 것(55), 손 실행 도구의 종료 메시지가 표준 출력에 없는 것(54).

테스트에 미치는 것: HA 셸 TC 27개가 `ps`·`kill`로 `copylogdb`·`applylogdb` 프로세스를 직접 찾거나 죽인다. 프로세스가 없어지므로(결정 12) TC PR에서 바꾼다.

## conf 다시 읽기에서 정한 것 (2026-12-13, [#713](https://github.com/xmilex-git/workspace/issues/713))

develop의 `applylogdb`·`copylogdb`·`applyinfo`는 새 프로세스라 시작할 때마다 `cubrid.conf`, `cubrid_ha.conf`, 환경을 다시 읽었다(`sysprm_load_and_init`, `db_restart` 뒤 한 번 더). 서버 스레드가 된 뒤에는 서버가 boot 때 읽은 값을 보아, "conf를 고치고 applylogdb를 재시작하면 재개"가 서버 재시작을 요구했다. 사용자(오케스트레이터 경유 2026-12-13, 원칙 "fold는 develop 동작 그대로"): develop과 맞춘다.

67. **HA 스레드 묶음과 `applyinfo`의 서버 쪽 출력은 develop 프로세스가 읽던 파라미터를 시작할 때마다 파일과 환경에서 다시 읽는다.** 순서와 구역은 CS 프로세스의 로드와 같다: 기본값, `cubrid.conf`의 `[common]`과 `[@db]`, HA 설정 파일의 `[common]`·`[%host|*]`·`[%host|user]`(HA 파라미터만), `CUBRID_<이름>` 환경 변수. 서버 전용 파라미터(`remove_log_archive_interval_in_secs`, `log_sweep_clean`)는 CS 프로세스처럼 파일 값을 무시하고 기본값과 환경만 본다. 파라미터 표는 #713 본문에 있다. 묶음 시작과 묶음 안의 재접속 재시도마다 읽는다(develop은 재시도의 `db_restart` 뒤에 다시 읽었다).
68. **읽은 값은 그 스레드에만 걸린다.** 스레드별 값 묶음(thread_local, initial-exec)을 두고, 대상 파라미터에는 정의 플래그 `PRM_HA_PROCESS`를 붙인다. 폴드 서버의 inline getter는 세션 파라미터만 `prm_get_value`로 보내고 나머지는 전역 값을 바로 읽으므로, 플래그가 있고 그 스레드에 묶음이 있을 때만 `prm_get_value`로 가서 묶음 값을 받는다. 서버 전역 값과 다른 세션은 그대로다. 호출부(적용기, SQL 로그, 에러 목록)를 하나씩 바꾸는 안은 기각: 바꾸지 못한 호출부가 서버 값을 조용히 읽는다. 대가: 플래그 파라미터를 읽을 때마다 플래그 비트 검사와 TLS 로드 하나(`monitor_waiting_thread`처럼 lock 경로에서 읽히는 것도 묶음이 없는 스레드에서는 함수 호출로 가지 않는다). 실측은 [최종 게이트](https://github.com/xmilex-git/workspace/issues/662)의 성능 단계.
69. **`ha_mode`는 적용기 자신의 판단에만 conf 값을 쓴다.** develop 적용기는 두 번째 로드로 conf의 `ha_mode`를 썼다(서버와 다르면 conf). 적용기 코드의 replica 판단(`la_check_time_commit`, `la_delay_replica`, 묶음 시작 검사)은 conf 값을 보고, 그 스레드가 in-process로 부르는 서버 코드(commit 경로의 HA 검사 등)는 서버 값을 본다. 그래서 `ha_mode`는 결정 68의 묶음에 넣지 않고 적용기 run의 사본으로 둔다. 스펙 변화 목록에 넣지 않는다.
70. **conf에 값이 아닌 값이 있으면 묶음은 실패로 끝나고 `cub_master`가 다시 시작한다.** develop 프로세스는 `cub_master`에 등록하기 전 로드에서 실패해 죽었고 `cub_master`가 같은 항목을 다시 띄웠다(conf를 고치면 다음 시작에 붙는다). 결정 51의 "영영 끝남"이 아니다: 그것은 develop 프로세스가 스스로 deregister하던 세 경우뿐이다.
71. **다시 읽는 것은 HA client 파라미터와, 서버 전용이라 develop 프로세스가 기본값과 환경을 쓰던 파라미터 중 그 프로세스의 일을 하는 코드가 읽는 것이다.** 사용자(오케스트레이터 경유 2026-12-13, grill 2라운드 Q7). 프로세스의 일을 하는 코드는 수신기에서는 스레드 전체(서버 절반이 없다), 적용기와 `applyinfo`에서는 client 절반(`db_on_server == 0`)이다. 같은 스레드의 서버 절반은 서버 값을 본다(결정 69와 같은 선). 양쪽 일반 파라미터는 같은 파일을 읽으므로 다시 읽지 않는다(서버 boot 뒤 파일을 고친 경우만 다르다). 목록은 임시 계측 빌드로 HA 항목 21개를 돌려 스레드, 절반, 값 출처를 기록해 정했다(#713 본문 표). 서버 코드가 읽는 서버 전용 파라미터(`css_free_conn`의 `connection_logging`)는 client 절반에서 불려도 서버 값이다.
72. **`applyinfo -i`의 반복은 반복마다 실행 시점의 파일 값을 쓴다.** 도구가 반복마다 새로 접속하므로(`applyinfo_thin`) 첫 값을 세션에 둘 수 없다. develop은 시작 때 한 번 읽었다. 새 프레임 필드로 첫 값을 실어 보내는 안은 기각(사용자, Q8). 스펙 변화 목록에 넣는다.

## 고려한 선택지

- **PR 7837 머지 뒤 새 지도에서 정리** — 기각(사용자). 이 작업이 머지의 전제다.
- **유틸리티만 옮기고 HA 데몬은 `libcubridcs`로 남김** — 기각(사용자: "전부 옮겨야 해"). `libcubridcs`와 `CS_MODE`를 지울 수 없다.
- **사본 로그 없이 받은 로그를 바로 적용** — 기각. 복제 설계 자체의 변경이라 이 PR의 범위를 넘고, restoreslave·applyinfo·장애 뒤 재개가 사본 로그에 기대고 있다.
- **`db_*`를 CCI 위에 옮긴 호환 라이브러리** — 기각. `db_*`는 MOP과 워크스페이스를 밖으로 내보이는 API라 wire 위로 옮길 수 없다.

## 귀결

- 설계안(2026-11-23) 18장의 "applylogdb와 관리 유틸리티의 접속 경로는 당분간 지금의 내부 인터페이스를 유지한다"와 어긋난다. [설계안 검토 티켓 #657](https://github.com/xmilex-git/workspace/issues/657)의 피드백으로 넘긴다.
- 스펙 변화 목록(QA test.md·매뉴얼)에 들어가는 것: `db_*` CS 접속 단절, 다른 OS 계정의 유틸리티 실행 거절(결정 10), heartbeat status의 pid 칸과 HA 데몬 프로세스의 소멸(결정 12), `paramdump` client 구역의 6줄(결정 17).
- 스펙 변화 목록에 U3가 더하는 것: 서버가 내려가 있는 동안의 로그 수신 중단(결정 31), `ha_apply_max_mem_size`가 재는 대상(결정 32), 멈추지 않는 수신기·적용기를 중지하면 60초 뒤 서버가 재기동되는 것(결정 33).
- 스펙 변화 목록에 원격 지정이 더하는 것: 원격 관리 명령·thin csql의 비밀번호가 SSL 없이는 평문으로 가는 것(결정 45), 접속 프레임 제한 시간(결정 46).
- 스펙 변화 목록에 원격 파일 처리가 더하는 것: 원격 지정 `unloaddb`의 해시 파일이 명령을 실행한 호스트가 아니라 서버의 임시 영역에 생기는 것(결정 63).
- 스펙 변화 목록에 접속 제한 시간이 더하는 것: `cub_master`가 응답하지 않아도 같은 호스트의 csql·명령 도구는 접속한다(결정 65).
- 스펙 변화 목록에 conf 다시 읽기가 더하는 것: 실행 중인 `applyinfo -i`는 conf를 고친 다음 반복부터 새 값을 보인다(결정 72).
- `applylogdb`를 서버 안으로 옮기는 U3이 가장 큰 조각이고 동시성에 닿는 변경이다(ADR 0082): 결정 11·12 위에서 TLA+ 모델로 시작한다.
- 작성자의 추정(사용자의 이유가 아님): 폴드가 client 소스를 서버 라이브러리에도 넣어 같은 코드가 server·sa·cs로 세 번 컴파일되는 상태가 이 결정으로 두 번(server·sa)이 된다.
