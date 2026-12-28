# PR #8904 post-ready review comments

게시 조건: gha-ci test_sql / test_shell / test_sql_by_cci 통과, 게시 직전 head sha 재확인 (엔진 edb367ce8b1bcfac545d35f8337bd3516493f9e4, TC 2136bb0fd406625a16822a64fcbf6e48bd9026b2). inline 코멘트 없음.

## CUBRID/cubrid#8904

event: APPROVE
commit_id: edb367ce8b1bcfac545d35f8337bd3516493f9e4

끝난 안쪽 리스트 스캔을 되감지 않고 다시 시작하는 방향이 맞다고 봅니다. develop 860ee29c7e debug 빌드에서는 cbrd_28237의 첫 병렬 케이스와 이슈의 재현 질의(parallel_scan_page_threshold=8)가 m_qlist_count assert로 종료했고, 이 PR 헤드의 debug 빌드에서는 같은 질의들이 직렬과 같은 값(102, 501, 420)으로 끝났습니다. 일부 파티션만 병렬인 일반 NL inner join과 left outer join은 develop에서도 다음 파티션으로 넘어갈 때 블록 반복기가 안쪽을 다시 열어 두어 남는 리스트가 없었고, 이 PR에서도 결과가 같았습니다.

## CUBRID/cubrid-testcases#4663

event: APPROVE
commit_id: 2136bb0fd406625a16822a64fcbf6e48bd9026b2

develop 860ee29c7e debug 빌드에서는 첫 병렬 케이스에서 서버가 종료해 NOK, 엔진 PR 헤드 debug 빌드에서는 OK인 것을 확인했습니다.

## CUBRID/cubrid-testcases-private-ex#5375

리뷰 없음 (bot init 커밋뿐, 변경 파일 없음).

## Existing threads

Greptile의 TC 헤더 작은따옴표(P1) 지적: 답글 없음. 로컬 head 실행에서 첫 drop table은 정상 종료(0), 케이스 PASS.
