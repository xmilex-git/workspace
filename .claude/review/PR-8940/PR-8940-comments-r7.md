# PR #8940 리뷰 코멘트 (7차, 게시용)

이력: 12-11 혼합 버전 로그 근거의 REQUEST_CHANGES 6294112225 와 인라인 4884070907 을 올렸다가, 혼합 조합은 검토 대상이 아니라는 결정(lockstep 업그레이드, 릴리즈 전 변경)으로 인라인을 지우고 리뷰를 dismiss 한 뒤 본문을 철회 문장으로 바꿨습니다. 아래가 그 뒤의 게시본입니다.

## 엔진 PR CUBRID/cubrid#8940 — Approve (commit_id `aa3126f3ab4e20fc79f5d99311ebf272ee7e182b`)

### 상위 코멘트

aa3126f3ab 에서 길이 표시 비트를 없애고, undo 가 홈 레코드인 heap update 를 헤더 길이와 관계없이 본문끼리 XOR 하도록 바뀐 것을 다시 봤습니다. 쓰는 쪽과 복구, HA, CDC 의 읽는 5곳이 모두 레코드의 rcvindex 와 undo 이미지로 같은 판단을 하고, redo 가 홈 레코드가 아니면 `log_diff` 가 거절해 diff 없이 남는 것도 맞습니다. release 빌드 2,000행에서 vacuum 뒤 같은 길이 update 는 행당 2,274 -> 1,316바이트로 줄고, debug 빌드에서 `kill -9` 뒤 복구한 행이 같고 flashback 도 10문장 모두 나오며, #5446 도 이 head 에서 통과합니다. 앞 컬럼이 헤더 증가분만큼 줄어드는 update(`f9 = substr(f9, 1, 84)` 1,313 -> 2,130)와 헤더 길이가 같은 두 번째 update(행당 -1~+4바이트)는 develop 보다 크지만, PR 본문의 알려진 한계에 적힌 그대로입니다.

## TC PR CUBRID/cubrid-testcases-private-ex#5446 — 게시 없음

`3dacbd8ac1` 가 6차와 같고, 이 head 의 debug 빌드에서 `_40_guava/cbrd_28349` PASSED 1/1 입니다. 6차 Approve(6292397610)가 그대로 유효합니다.

## TC PR CUBRID/cubrid-testcases#4716 — 게시 없음

파일 변경 없는 draft 입니다.
