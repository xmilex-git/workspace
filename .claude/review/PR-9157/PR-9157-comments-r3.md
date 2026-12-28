# PR #9157 post-ready comments (r3)

## CUBRID/cubrid#9157 (engine) - no new post; r1 APPROVE 6294604431 stands

## CUBRID/cubrid-testcases#4977 - event: APPROVE, commit_id 5e71f06c08b9a0fcb744c03e4b683fca68bc4eb1

### top-level body

Case 11 확인했습니다. b965baeaee debug 빌드에서 `cbrd_28837` 이 `sql`, `sql_by_cci` 모두 OK 였습니다. 같은 head 에서 최종 정리의 리셋 두 곳(`qexec_clear_access_spec_list ()` 의 probe 통계 `memset`, `qexec_clear_xasl ()` 의 `hjoin_build_stats_reset ()`)만 뺀 빌드에서는 NOK 였고, answer 와 다른 줄은 prepared 병렬 2회차, prepared 직렬 2회차, delete 뒤 병렬 재실행에 남은 `RUNTIME FILTER` 줄 3줄뿐이라 본문에 적어 주신 세 곳과 같았습니다.

## CUBRID/cubrid-testcases-private-ex#5726 - no review (변경 파일 없음)
