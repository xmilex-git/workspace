<!-- Review metadata
Engine PR: CUBRID/cubrid#8961 -> 재게시 없음 (7eeb0302f42b0d2f43a1415b9f7482581939133e 새 push 없음, r4 APPROVED 6260390433 유지)
Private-ex TC PR: CUBRID/cubrid-testcases-private-ex#5468 -> APPROVE (commit 67accd8f76ad7c4b6f2e9c079d78a7a150bb6e1c, inline 0) -> posted 6324345190
Public TC PR: CUBRID/cubrid-testcases#4739 -> 재게시 없음 (1b6751eddbf3 변경 파일 0, r1 COMMENTED 6217728322 유지)
-->

# CUBRID/cubrid-testcases-private-ex#5468 리뷰 코멘트 (6라운드)

## Top-level body (`APPROVE`)

`67accd8f7`에서 `stat_start`가 `timeout -s INT 1200 cubrid statdump ...`로 띄우고 `stat_stop`과 `abort`가 `kill -INT`로 멈추도록 바뀐 것을 확인했습니다. `cbrd_27625`, `cbrd_27626`을 단독 샤드 컨테이너 CTP로 돌려 엔진 base(`45d07efdc822`, optdebug)에서는 4건 NOK, head(`7eeb0302f`)에서는 optdebug와 release 모두 5건 OK였고 코어는 없었습니다. head optdebug 실행 중 0.5초마다 이 DB의 `cub_admin statdump` 수를 528번 셌고 최대값은 1이었습니다. `timeout`은 CI 이미지(`cubridci:test_rl8.10`)에 기본 `coreutils`로 들어 있습니다.

## Inline comments

없음
