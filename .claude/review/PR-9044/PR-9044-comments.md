# PR #9044 게시용 리뷰 코멘트 (게시 전, 확인 대기)

## CUBRID/cubrid#9044

- 이벤트: APPROVE
- commit_id: `63c882ad6e232bff65716f3872676cf18667d23a`
- inline: 없음

본문:

NL ANTI JOIN 에서 살아남은 바깥 행에 `fptr_list` 를 실행하도록 바꾼 부분 확인했습니다. merge-base(4026122271) debug 빌드에서는 JIRA 재현 Q1, Q2 가 (1,NULL),(5,NULL), Q3 가 2행이고, 이 PR(63c882ad6e) debug 빌드에서는 (1,1),(5,2) 와 0행입니다.
경로 값을 컬럼으로 펼친 테이블과 맞춰 본 추가 질의도 이 PR 빌드에서 모두 같습니다. 경로에 상관된 select list 부질의, 경로 IN 부질의, ANTI 뒤 inner join, ANTI 두 번, LIMIT, 바깥 200000행에 인덱스 inner 를 쓴 NL ANTI 를 돌려 봤습니다. merge-base 빌드에서는 이 중 다섯 가지가 틀립니다.
경로가 든 NOT EXISTS 와 NOT IN 은 unnest 되지 않아 두 빌드 결과가 같습니다. `fptr_list` 가 있는 경로식 질의는 `parallel(4)` 힌트를 줘도 직렬로 돕니다.

## CUBRID/cubrid-testcases#4845

- 이벤트: APPROVE
- commit_id: `976a0f96f487b1a27c3c2e07ef1c14af714a43d7`
- inline: 없음

본문:

merge-base(4026122271) debug 빌드에서 `cbrd_28435` 는 Case 2~8, 10, 11, 14 가 answer 와 다르고, 엔진 PR(63c882ad6e) debug 빌드에서는 `_13_issues/_26_2h` 239건이 모두 통과합니다. `pwx` 쌍둥이 질의가 있어서 answer 를 손으로 검산하지 않고 행 단위로 맞춰 볼 수 있었습니다.

## CUBRID/cubrid-testcases-private-ex#5574

- 리뷰 없음 (변경 파일 0개인 빈 draft)
