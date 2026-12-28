# PR #8968 post-ready comments (r2)

## CUBRID/cubrid#8968 (engine)

- review event: 없음 (r1 Approve 6237444962 유지)
- 답글 두 개 (in_reply_to)

### reply to 4838757971 (src/query/xasl_cache.c:1451)

확인했습니다. `b98ecba26e` optdebug 빌드에서 같은 질의(워커 4개, 캐시된 계획)를 네 번 다시 재 보니 매번 `cubrid plandump` 의 Fix +8 / Unfix +8 로 짝이 맞았습니다.
`cubrid plandump -d` 직후처럼 항목을 새로 넣는 실행은 Fix 가 Inserts 수만큼 적게 세어지는데(Inserts +3, Fix +7, Unfix +10), `xcache_insert ()` 가 새 항목을 fix 1 로 시작하면서 세지 않는 원래 동작이라 이 PR 과는 관계없습니다. 지난번 develop 수치(Fix +7 / Unfix +8)에도 이 몫이 섞여 있었습니다.

### reply to 4838758320 (src/query/xasl_cache.c:329)

확인했습니다.

## CUBRID/cubrid-testcases#4746, CUBRID/cubrid-testcases-private-ex#5475

- review event: 없음 (둘 다 변경 없는 draft)
