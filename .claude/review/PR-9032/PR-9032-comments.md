# PR #9032 post-ready comments (CBRD-28530)

게시 전 사용자 확인 필요. 각 PR 은 리뷰 하나로, `commit_id` 는 게시 직전 다시 받은 head SHA.

## CUBRID/cubrid#9032 (engine)

- review event: APPROVE
- commit_id: 6b9ab96bfa3c0b4550709faedd3b3c32532739f4
- inline comments: 없음

top-level body:

재계획 전에 보관한 parse tree 의 모든 spec 클래스를 CHN 으로 비교하고, 바뀌었으면 문장 텍스트를 다시 컴파일하는 방향으로 확인했습니다. CI debug tarball 로 이슈의 SA 재현을 돌려 보니 d5ae84f661 에서는 첫 실행이 Accessing deleted object 로 실패하고, 6b9ab96bfa 에서는 두 실행 모두 1 이 나왔습니다. 뷰의 기본 테이블에서 인덱스 drop, 컬럼 drop, drop 후 재생성, 스키마 변경 롤백을 차례로 한 경우도 결과가 모두 맞았고, 스키마 변화 없는 롤백 뒤에는 다시 컴파일하지 않는 것도 확인했습니다.

## CUBRID/cubrid-testcases#4832 (TC)

- review event: APPROVE
- commit_id: 76fe0e8c45f3d470d2891c4d01facf1bacd436d8
- inline comments: 없음

top-level body:

cbrd_28530.sql 을 d5ae84f661 와 6b9ab96bfa 의 debug 빌드에서 CTP sql 로 돌려 보니, d5ae84f661 은 Case 2 의 첫 실행에서 Error:-21019 로 NOK, 6b9ab96bfa 는 OK 였습니다. 본문에 적힌 결과와 같습니다.

## CUBRID/cubrid-testcases-private-ex#5562

- 변경 없는 draft, 리뷰 없음.
