# PR #8940 게시용 코멘트 (6차)
게시됨 12-11: 엔진 review 6292397497 (APPROVE, commit cf5fdeec8e), #5446 review 6292397610 (APPROVE, commit 3dacbd8ac1). payload: `r6-evidence/review-payload-*-r6.json`.

## 엔진 PR CUBRID/cubrid#8940 (head `cf5fdeec8e`)

리뷰 이벤트: Approve

### 상위 코멘트

고쳐 주신 JIRA AC2 문구와 PR 본문의 알려진 한계를 확인했습니다. 코드는 지난번 리뷰 때와 같아서 그때 잰 숫자가 그대로이고(release, 2,000행, vacuum 뒤 같은 길이 update 행당 2,274 -> 1,316바이트), 앞 컬럼이 헤더 증가분만큼 줄어드는 update가 develop보다 커지는 것은 이제 AC2에 범위 밖으로 적혀 있어 이 PR에서 더 요청드릴 것은 없습니다. 계측한 optdebug 빌드로 vacuum 뒤 update, flashback, `kill -9` 뒤 복구를 다시 돌려 보았고, flashback은 update 10문장을 모두 보여 주었고 복구 뒤 행은 crash 전에 커밋된 행과 같았습니다. 바뀐 컬럼만 로깅하는 후속을 PR 본문에 남겨 두신 것에 동의합니다.

## TC PR CUBRID/cubrid-testcases-private-ex#5446 (head `3dacbd8ac1`)

리뷰 이벤트: Approve

### 상위 코멘트

엔진이 지금 방식으로 가기로 해서, 지난번에 말씀드린 판정 2~7 복원은 필요 없겠습니다. `just ctp shell _40_guava/cbrd_28349` 결과는 지난번과 같이 develop 9506a1b8e2 optdebug 빌드에서 판정 1만 NOK(행당 2,274바이트), 엔진 PR `cf5fdeec8e` optdebug 빌드에서 5개 모두 OK입니다.

## TC PR CUBRID/cubrid-testcases#4716

리뷰 없음: 파일 변경 없는 draft, 머지 때 닫음.

## 기존 스레드

- 작성자 답글 7607185212(xmilex-git 앞)에는 따로 답하지 않고 엔진 상위 코멘트 하나로 답합니다.
- 1~4차 인라인 스레드의 작성자 답글에도 따로 답하지 않습니다.
