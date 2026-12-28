<!-- Review metadata
Engine PR: CUBRID/cubrid#8961 -> 재게시 없음 (7eeb0302f42b0d2f43a1415b9f7482581939133e 새 push 없음, r4 APPROVED 6260390433 유지)
Private-ex TC PR: CUBRID/cubrid-testcases-private-ex#5468 -> APPROVE (commit 36aa4bbe67ef46bad57e9bf584f503260fb1ed76, inline 1)
Public TC PR: CUBRID/cubrid-testcases#4739 -> 재게시 없음 (1b6751eddbf3553285dda242dff992e7dbc3d4c1 변경 파일 0, r1 COMMENTED 6217728322 유지)
-->

# CUBRID/cubrid-testcases-private-ex#5468 리뷰 코멘트 (5라운드)

## Top-level body (`APPROVE`)

`36aa4bbe6`에서 `cbrd_27626.sh`의 `strace` 의존과 타 TC `cases/` 경로 참조를 제거하고 `cubrid statdump` 지표로 판정하도록 바꾼 것을 확인했습니다. `cbrd_27626` 단독 샤드로 컨테이너 CTP를 돌려 엔진 base(`45d07efdc822`, optdebug)에서 3건 모두 NOK(check1 `writes=17120`, `sync_all=85`; check2 `A=8`, `B=32`; check3 `B=420`, `A=423` / `B1=140 A1=141 B2=140 A2=141 B3=140 A3=141`)로 분리되고, PR head(`7eeb0302f42b`)에서는 optdebug(기본 volatile 2회 + 비휘발 `cbrd_27625`·`cbrd_27626` 동시 1회)와 release(volatile 1회 + 비휘발 1회) 모두 3/3 OK, 코어 0건, 종료 후 임시 파일 잔류 없음과 `cubrid.conf` 복구를 확인했습니다. 아래 `stat_stop`의 프로세스 종료 방식만 참고용으로 한 건 남깁니다.

## Inline comments

### 1. `shell/_40_guava/cbrd_27626/cases/cbrd_27626.sh:88` (`side: "RIGHT"`, Non-blocking)

`stat_stop`이 `xkill_pid $sd_pid`로 백그라운드 `statdump`를 멈추려 하지만, CTP `init test`가 `$init_path/cubrid` 래퍼를 `PATH` 앞에 두므로 `$sd_pid`는 bash 래퍼이고 그 아래 `$CUBRID/bin/cubrid`와 `cub_admin`이 자식·손자로 뜹니다. `xkill_pid`는 `$sd_pid`만 `kill -9`로 종료해 `cub_admin`이 살아 남으며, 실제로 check3의 `tdb27626_*.access`에서 6회분의 `statdump`(Tran 1~6)가 모두 연결된 채 유지되다 `teardown_db`의 `cubrid server stop` 시점에 한꺼번에 끊어졌습니다. 각 `stat_start`가 `statdump.log`를 지우고 새로 열며 서버 종료 시 `cub_admin`도 빠져나가 결과에 영향은 없지만, `timeout -s INT 600 cubrid statdump ...`으로 프로세스 그룹을 묶어 `kill -INT`로 창마다 정리하는 편은 어떨까요?
