# PR #8940 리뷰 코멘트 (8차, 게시용)

## 엔진 PR CUBRID/cubrid#8940 — Approve (commit_id `2a4cf4117f9308c1c9b59754b3ec7e8f9334d8ce`)

### 상위 코멘트

aa3126f3ab, 2a4cf4117f 에서 바뀐 것을 다시 봤습니다. 쓰는 쪽과 복구, HA, CDC 의 읽는 5곳이 모두 레코드의 rcvindex 와 undo 이미지로 같은 판단을 하고, 쓰는 쪽은 `log_diff` 가 거절한 레코드를 diff 로 남기지 않으니 읽는 쪽에 새로 들어간 `assert (false)` 는 같은 빌드가 쓴 로그에서는 닿지 않습니다. release 빌드 2,000행에서 vacuum 뒤 같은 길이 update 는 행당 2,274 -> 1,316바이트로 줄고, debug 빌드에서 `kill -9` 뒤 복구한 행이 같고 flashback 도 10문장 모두 나오며, #5446 도 이 head 에서 통과합니다. 앞 컬럼이 헤더 증가분만큼 줄어드는 update(`f9 = substr(f9, 1, 84)` 1,313 -> 2,130)와 헤더 길이가 같은 두 번째 update(행당 -1~+4바이트)는 develop 보다 크지만, PR 본문의 알려진 한계에 적힌 그대로입니다.

## TC PR CUBRID/cubrid-testcases-private-ex#5446 — 게시 없음

`3dacbd8ac1` 가 6차와 같고, 이 head 의 debug 빌드에서 `_40_guava/cbrd_28349` PASSED 1/1 입니다. 6차 Approve(6292397610)가 그대로 유효합니다.

## TC PR CUBRID/cubrid-testcases#4716 — 게시 없음

파일 변경 없는 draft 입니다.
