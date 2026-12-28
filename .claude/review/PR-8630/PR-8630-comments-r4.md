# PR #8630 4차 게시용 코멘트 (게시 2026-12-22: 6455793400)

## cubrid #8630 — event: APPROVE (head `1d18d6a2a5`)

승인했던 `fd0351a45` 뒤에 더해진 커밋 4개와 develop 병합의 충돌 해결을 다시 봤습니다. 달라진 것은 trace 문구, `HASHJOIN_PROC` case 삭제, 정렬로 넘기는 분기의 hash merge 사유뿐이고, 병합에서 빠지거나 겹친 줄은 없습니다. `px_scan_task.cpp` 의 `trace_plan_detail` 대입은 develop(CBRD-28748)에 같은 줄이 들어와 이 PR 의 diff 에서만 사라졌습니다.

`HASHJOIN_PROC` 이 없어진 뒤에도 build 쪽이 plan 절에 나오는지 debug 빌드(`d918178`, 이 head 에 develop `116119d` 를 합친 CI 빌드)에서 돌려 봤습니다. 2테이블·3테이블 inner join 과 left join 모두 `HASH BUILD` 아래에 build 쪽 data filter 프로그램이 한 번씩 찍힙니다.

## TC PR #4323, #5012 — event: 게시 없음 (기존 Approve 유지)
