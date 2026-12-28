# PR #9170 post-ready comments (r2)

Trigger: author replies 4908570453 / 4908570597 (2026-12-14 05:07Z), fix commit 96a1d305e6, head 70775a2a6f (develop merge e0cedd8243, no conflict hunks).
Decision (user, via orchestrator 2026-12-14, final): "아니다 CBRD-28753 에서 한다니까 넘기자" -> rebuttal accepted, sort removal deferred to CBRD-28753. An earlier REQUEST_CHANGES instruction was withdrawn before anything was posted.

## CUBRID/cubrid#9170 (engine) - no new review; r1 APPROVE 6323480675 stands

### reply to thread 4907310693 (author reply 4908570453), stream_to_xasl.c:6255

확인했습니다. `PARTITION_SPEC_TYPE` 을 할당하는 곳은 `pruningset_to_spec_list ()` 한 곳뿐이라 이 두 줄로 모두 덮입니다. 70775a2a6f debug 빌드(SA, `MALLOC_PERTURB_=165`)에서 빈 파티션 하나를 낀 세 파티션 테이블을 읽은 결과도 맞았습니다.

### reply to thread 4907310689 (author reply 4908570597), scan_manager.c:6054

CBRD-28753 에서 다루시는 것으로 알겠습니다. 다만 지금 CBRD-28753 본문 표에는 이 항목이 없어서, 아래 수치와 함께 한 줄 올려 두시면 좋겠습니다. r1 코멘트와 같은 측정(release `csql -S`, `t_big` 의 `LIMIT 1` 질의 1,000회, `instructions:u`)이고, 단조 `t_big`(1,667섹터)은 develop `2.404G` / PR `1.877G` / `FULL_FTAB` 먼저 모으고 정렬을 뺀 빌드 `1.824G`, 재사용 `t_big`(1,687섹터)은 develop `2.348G` / PR `2.363G` / 같은 빌드 `1.829G` insns 였습니다.
