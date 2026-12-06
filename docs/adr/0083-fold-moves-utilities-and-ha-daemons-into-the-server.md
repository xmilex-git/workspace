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

## 고려한 선택지

- **PR 7837 머지 뒤 새 지도에서 정리** — 기각(사용자). 이 작업이 머지의 전제다.
- **유틸리티만 옮기고 HA 데몬은 `libcubridcs`로 남김** — 기각(사용자: "전부 옮겨야 해"). `libcubridcs`와 `CS_MODE`를 지울 수 없다.
- **`db_*`를 CCI 위에 옮긴 호환 라이브러리** — 기각. `db_*`는 MOP과 워크스페이스를 밖으로 내보이는 API라 wire 위로 옮길 수 없다.

## 귀결

- 설계안(2026-11-23) 18장의 "applylogdb와 관리 유틸리티의 접속 경로는 당분간 지금의 내부 인터페이스를 유지한다"와 어긋난다. [설계안 검토 티켓 #657](https://github.com/xmilex-git/workspace/issues/657)의 피드백으로 넘긴다.
- `db_*` CS 접속 단절은 QA test.md와 매뉴얼의 스펙 변화 목록에 들어간다.
- `applylogdb`를 서버 안으로 옮기는 U3이 가장 큰 조각이다. 그 형태는 #656의 다음 라운드에서 정한다.
- 작성자의 추정(사용자의 이유가 아님): 폴드가 client 소스를 서버 라이브러리에도 넣어 같은 코드가 server·sa·cs로 세 번 컴파일되는 상태가 이 결정으로 두 번(server·sa)이 된다.
