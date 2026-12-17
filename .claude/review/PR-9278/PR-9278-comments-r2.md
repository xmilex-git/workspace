# PR #9278 리뷰 코멘트 (2차, 2026-12-17 게시 완료)

1차 게시본은 `PR-9278-comments.md`(리뷰 6371378137).

## 1. Engine PR: `CUBRID/cubrid#9278`
- **Target commit_id:** `31a8e91c623b87e13c52a9090c14809daf93f36a`
- **Review event:** `REQUEST_CHANGES` (리뷰 6386287152, 인라인 4958220379, 답글 4958220946)
- 리뷰 본문 1개 + 인라인 1개(`src/transaction/boot_sr.c:2111`, RIGHT) + 기존 스레드 4946009984 답글 1개.

### Top-level comment body
`3b778ec8c`와 `31a8e91c6`을 확인했습니다. 1차에 남긴 네 건이 모두 반영됐습니다. optdebug 빌드(`31a8e91c6`)를 CS 모드로 띄워 값 0으로 기동한 뒤 `SET SYSTEM PARAMETERS`로 10으로 바꾸면 47초 뒤 첫 trim이 돌고, `public` 사용자와 `-1`은 거부되며, `MALLOC_CHECK_=3`에서도 assert와 core 없이 1초 만에 정지했습니다.

그런데 1차에 제가 제안한 RSS 증가 조건에 구멍이 있었습니다. 부하 도중에 trim이 한 번 돌면 기준 RSS가 정점으로 잡혀서, 부하가 끝나고 해제된 메모리를 RSS가 다시 64 MB 늘 때까지 돌려주지 않습니다. 본문의 "부하가 지나간 뒤 서버 RSS 가 내려옵니다"가 이 경우 성립하지 않아, 인라인에 수치와 고치는 방법을 적었습니다.

그리고 JIRA CBRD-28844가 다시 열린 뒤에도 Resolution이 `Duplicate`로 남아 있어 정리해 주시면 좋겠습니다.

### Inline 1: `src/transaction/boot_sr.c:2111` (RIGHT)
마지막 trim 직후 RSS를 기준으로 삼으면, 부하가 한 주기보다 길 때 부하 도중 돈 trim이 메모리가 아직 쓰이는 정점에서 기준을 잡습니다. 부하가 끝나 `free ()`된 페이지는 아레나에 남아 RSS가 줄지 않으니, 그 뒤 라운드는 모두 64 MB 미만으로 건너뛰고 최솟값으로 내리는 처리도 움직이지 않습니다.

optdebug CS 서버(`use_system_malloc=yes`, 주기 2초)에서 `upper ()`/`lower ()`를 13겹으로 섞어 서로 다른 8-branch `UNION ALL` 질의 2,000개로 XASL 캐시를 채우고, 주기를 넘긴 뒤 `cubrid plandump -d`로 비워 봤습니다. `3b778ec8c`는 다음 라운드 trim으로 `952,076 -> 711,292 KB`(기동 직후 `710,188 KB`)로 내려오는데, `31a8e91c6`은 채우는 도중 trim이 기준을 `1,211,820 KB`로 잡아 20초(10라운드) 동안 `929,468 KB`에 머뭅니다(기동 직후 `694,700 KB`).

`boot_Memory_trim_skip_count`가 상한(예: 10, 기본 주기면 10분)에 닿으면 RSS와 상관없이 trim하는 것은 어떨까요? 같은 데모에서 상한 3을 넣은 빌드는 세 라운드를 건너뛴 뒤 `939,248 -> 704,676 KB`로 내려왔고, 그 뒤 상한마다 도는 trim은 0.58 ms였습니다.

### Reply: 스레드 4946009984 (`boot_sr.c:2005`, 1차 RSS 조건 제안)
반영해 주셔서 감사합니다. 그런데 제가 제안한 기준(마지막 trim 직후 RSS)은 부하 도중 trim이 돌면 그 뒤 해제분을 돌려주지 못하는 구멍이 있었습니다. `boot_sr.c:2111` 인라인에 데모 수치와 건너뛰기 상한 방법을 적었습니다.

## 2. TC PR: `CUBRID/cubrid-testcases-private-ex#5886`
- 리뷰 없음. `cbrd_26111` 답지 5개에 새 파라미터 줄을 더한 변경이 엔진 출력과 맞는다(보고서 TC PRs).

## 3. TC PR: `CUBRID/cubrid-testcases#5136`
- 리뷰 없음(변경 0건).
