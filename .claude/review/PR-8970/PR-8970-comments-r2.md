# PR #8970 post-ready comments (라운드 2)

## CUBRID/cubrid#8970 (engine)

새 리뷰를 게시하지 않습니다. r1 Approve 6234561005 가 유지되고(reviewDecision APPROVED), 인라인 4836151213 의 지적은 `679e3775ee` 주석과 PR Remarks 로 반영됐고 작성자 답글 4836430999 가 그것을 설명합니다.

## CUBRID/cubrid-testcases#4748 (TC)

- review event: APPROVE
- commit_id: `4554a3ecc0c4fa7b3d41a71a138dc41af52f5cdd`

### top-level

6526807e6 의 `cbrd_28019` 를 debug 빌드 두 개에서 돌려 봤습니다. CBRD-28019 직전 develop `85d4b5876a` 에 CUBRID/cubrid#8970 diff 를 얹은 빌드에서는 Case 1·3·5·20·31 이 `-10012` 로 어긋나고, 같은 빌드에서 고치기 전 파일(`247cc16e3b`)은 이 다섯 케이스가 답지와 같습니다. CUBRID/cubrid#8970 head `4d1b8c5858` 빌드에서는 `cbrd_28019`, `cbrd_28637` 모두 답지 그대로 OK 입니다. 엔진 PR 이후에도 이 케이스들이 CBRD-28019 경로를 지나는 것을 확인했습니다.

## CUBRID/cubrid-testcases-private-ex#5477

변경 파일이 없는 draft 라 리뷰를 남기지 않습니다.
