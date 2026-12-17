# PR-9191 post-ready comments (3차, TC 증분)

## CUBRID/cubrid-testcases#5015 (TC)

- event: APPROVE
- commit_id: 7598099b40838af047284541813a5aeb792ab41c

### top-level

7598099b40 에서 Case 17 앞에 넣은 `drop index i28839_a_v on t28839_a;` 와 답지의 `0` 블록은 지난 리뷰에서 adhoc 트리로 돌려 본 수정과 같습니다. 주석과 빈 줄을 빼면 sql 문장 차이는 0 줄이고, 답지는 그때 만든 것과 바이트까지 같습니다.
그 트리로 `just ctp sql _36_guava/cbrd_28839` 를 돌렸을 때 엔진 PR(7f6e99a405 + develop c05ce4c) debug 빌드는 통과했고, f29cb75024 debug 빌드는 Case 17 첫 문장의 id 2, 3, 5 행이 297, 297, null 대신 197, 197, 195 로 나와 실패했습니다. 인덱스를 지운 뒤 블록이 다시 ORDER BY 정렬을 거쳐서, 이제 Case 17 이 Hamkua 님 재현의 결과 캐시 결함을 잡습니다.

## CUBRID/cubrid#9191 (engine)

head 7f6e99a405 그대로, r2 APPROVE 6385477969 유효. 새 리뷰 없음.

## CUBRID/cubrid-testcases-private-ex#5765

변경 파일 0 개의 draft 라 리뷰를 남기지 않는다.
