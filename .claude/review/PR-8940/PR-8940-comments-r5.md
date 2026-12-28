# PR #8940 게시용 코멘트 (5차)
게시됨 12-10: 엔진 review 6277651375 (REQUEST_CHANGES, commit cf5fdeec8e), #5446 review 6277651606 (COMMENT, commit 3dacbd8ac1). payload: `r5-evidence/review-payload-*-r5.json`.

## 엔진 PR CUBRID/cubrid#8940 (head `cf5fdeec8e`)

리뷰 이벤트: Request changes

### 상위 코멘트

`cf5fdeec8e` 로 되돌린 뒤 같은 conf로 다시 재 보았습니다(release, 2,000행, vacuum 뒤 한 문장 update, 행당 로그 바이트, `supplemental_log=0`). 같은 길이 update는 2,274 -> 1,316으로 그대로 줄고, 행 체크섬도 develop과 같았습니다. 그런데 앞 컬럼이 헤더가 늘어난 만큼(16바이트) 줄어드는 update에서는, develop의 `log_diff` 가 0번 바이트부터 XOR해 뒤쪽 컬럼을 같은 오프셋으로 맞히던 것을 이 PR이 본문 시작 기준으로 16바이트 어긋나게 XOR해서 redo가 develop보다 커집니다. 앞선 리뷰 모양 56개 중 23개가 develop보다 컸고, `c862e3677d` 에서는 youngjinj님이 받아들인 사이 컬럼 43자 한 경우(+8바이트)뿐이었습니다.

| update | develop 9506a1b8e2 | cf5fdeec8e | c862e3677d |
|---|---|---|---|
| 100자 VARCHAR 10개, 본문 맨 앞 `f9`: `set f9 = substr(f9, 1, 84)` | 1,313 | 2,130 | 1,217 |
| 같은 테이블 15자 `f9`: `set f9 = ''` | 1,161 | 2,074 | 1,161 |
| `(k, d, c, b, a)` a 20, b 200, c 30, d 200자: `set a = substr(a, 1, 4), c = <30자 새 값>` | 681 | 1,065 | 681 |
| BIGINT 40개, `z` 250자, `a` 20자: `set a = substr(a, 1, 4)` | 776 | 865 | 617 |
| `(k, c, b, a)` a 20, b 200, c 30자: `set a = substr(a, 1, 4), c = <37자 새 값>` | 471 | 656 | 471 |
| 63자 컬럼 넷 `(k, t, m2, m1, h)`: `set h = substr(h, 17), m1 = <63자>, t = <63자>` | 585 | 682 | 585 |

컬럼 길이가 바뀐 뒤쪽을 XOR이 못 맞히는 것은 develop에도 있는 한계가 맞지만, 위 모양들은 develop이 맞히던 것을 이 PR이 새로 어긋나게 만드는 경우라 JIRA AC2("가변 길이 컬럼의 길이가 바뀌는 update에서 행당 로그가 늘지 않음")에 걸립니다. `c862e3677d` 는 이 모양들을 모두 develop 이하로 두었으니, 그 커밋으로 돌아가는 것은 어떨까요? 이 한계를 그대로 두는 쪽으로 가신다면, JIRA AC2를 그 범위에 맞게 고치고 바뀐 컬럼만 로깅하는 후속 이슈를 링크해 주셔야 이 PR이 이슈의 완료 조건과 맞습니다.

## TC PR CUBRID/cubrid-testcases-private-ex#5446 (head `3dacbd8ac1`)

리뷰 이벤트: Comment

### 상위 코멘트

`just ctp shell _40_guava/cbrd_28349` 로 develop 9506a1b8e2 optdebug 빌드에서는 판정 1만 NOK(행당 2,274바이트)이고, 엔진 PR `cf5fdeec8e` optdebug 빌드에서는 5개 모두 OK였습니다.
엔진 PR에 남긴 대로 `c862e3677d` 로 돌아가게 되면, `a270078dd2` 에 있던 판정 2~7(16자 축소, 가운데 컬럼 50자 늘림, 두 컬럼 16자씩 축소, 짧은 첫 컬럼, BIGINT 40개, 마지막 컬럼 늘림)을 되살리는 것은 어떨까요? `c862e3677d` optdebug 빌드에서 그 11개 판정은 모두 OK였고, develop에서는 판정 1·3·6이 NOK였습니다.

## TC PR CUBRID/cubrid-testcases#4716

리뷰 없음: 변경 없는 draft, 머지 때 닫음.

## 기존 스레드

- 작성자가 1~4차 스레드(4821258518, 4840175278, 4843761403, 4851170998)와 hornetmj·youngjinj 스레드에 남긴 답글(4870132505~4870135226)에는 따로 답하지 않고, 상위 코멘트 하나로 답합니다.
