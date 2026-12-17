# PR #9278 리뷰 코멘트 (3차, 2026-12-17 게시 완료)

1차 `PR-9278-comments.md`(리뷰 6371378137), 2차 `PR-9278-comments-r2.md`(리뷰 6386287152).

## 1. Engine PR: `CUBRID/cubrid#9278`
- **Target commit_id:** `05d21083010e2616004e00f47fa72c97617bcca1` (리뷰 빌드 `c0af23dff`; PR 커밋 range-diff 동일, develop merge만 더해짐)
- **Review event:** `APPROVE` (리뷰 6388217030, 인라인 4959757776)
- 리뷰 본문 1개 + 인라인 1개(`src/transaction/boot_sr.c:2020`, RIGHT).

### Top-level comment body
`c0af23dff`를 확인했습니다(develop을 합친 `05d210830`에서도 이 PR의 변경은 같습니다). optdebug 빌드를 CS 모드로 띄워(`use_system_malloc=yes`, `malloc_arena_max=4`, 주기 2초) 2차와 같은 순서로 XASL 캐시를 채우고 `cubrid plandump -d`로 비워 봤습니다. 채우는 도중 돈 trim이 기준을 `1,424,256 KB`로 잡은 뒤 10라운드를 건너뛰고 11번째 라운드 trim(38.4 ms)이 `1,081,524 -> 843,888 KB`로 돌려줬습니다(기동 직후 `844,672 KB`). `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`에서도 같은 순서로 trim이 돌았고 assert와 core는 없었습니다.

develop을 합치면서 두 파라미터가 develop의 HA 파라미터 앞에 들어갔는데, enum, `prm_Def`, CUBRID/cubrid-testcases-private-ex#5886 답지가 모두 같은 순서를 따르는 것을 확인했습니다. 인라인 하나는 주석 문장에 관한 것이라 머지를 막지 않습니다.

### Inline 1: `src/transaction/boot_sr.c:2020` (RIGHT)
마지막 문장의 0.58 ms는 제가 2차에 `malloc_arena_max=4` 서버에서 XASL 캐시를 비운 뒤 잰 값입니다. 바로 위 `BOOT_MEMORY_TRIM_MIN_RSS_GROWTH` 주석은 같은 "돌려줄 것 없는 trim"을 16스레드, 빈 청크 약 192 MB에서 90~112 ms로 적고 있어서, 두 주석을 함께 읽으면 상한이 그 비용을 다시 불러오는지 알기 어렵습니다. 상한이 그 비용을 매 라운드에서 11라운드에 한 번으로 줄인다고 적는 것은 어떨까요?

```suggestion
 * back until the size grows again. A trim that finds nothing to give back still costs what the comment above
 * says, but only once in BOOT_MEMORY_TRIM_MAX_SKIPS + 1 due rounds instead of every round.
```

## 2. TC PR: `CUBRID/cubrid-testcases-private-ex#5886`
- 리뷰 없음. `be944eac0e`(develop merge)에서 새 줄이 develop의 HA 줄 앞에 들어가 엔진 `prm_Def` 순서와 맞는다. 판정 통과(정적 확인).

## 3. TC PR: `CUBRID/cubrid-testcases#5136`
- 리뷰 없음(변경 0건).
