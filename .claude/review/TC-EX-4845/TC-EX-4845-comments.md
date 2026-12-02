# private-ex #4845 게시용 리뷰 코멘트

- 이벤트: APPROVE
- commit_id: `6bb70ef88b65c5af7973b7f9fb67fe90f3cab676`

### Top-level

최신 develop(`406d2d87a`) debug 빌드에서 이 TC 를 돌려 8/8 OK 였습니다. `sort_check_parallelism()` 의 GROUP BY·분석 함수 분기는 CBRD-26795(`47fcc321f`)에서 들어올 때부터 `get_reserved_workers()` 로 줄이고 있어서, 검사 5~7 은 수정 전 빌드로 실패를 보일 수 없고 회귀를 막는 용도라는 본문 설명이 맞습니다.

### Inline

없음
