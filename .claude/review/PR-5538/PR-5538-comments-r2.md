# PR-5538 post-ready comments (round 2)

## CUBRID/cubrid-testcases-private-ex#5538

- review event: Approve
- commit_id: 9108cd2f76114f3744c69d8204b47ed2fdd06f81
- inline: 없음 (1라운드 두 스레드는 작성자가 반영 답을 달았고, 새 지적 없음)

### top-level body

9108cd2f7 에서 1라운드에 적은 세 가지가 반영된 것을 확인했습니다.

최신 develop 14f848cdf4 optdebug 에서 `shell/_40_guava/cbrd_27299` 를 CTP 로 돌려 4개 TC 의 38개 판정이 모두 OK, core 는 0 이었습니다. func_stats 는 Case 2 가 병렬과 직렬 모두 536, Case 5 가 모두 66073 이었고, cancel Case 8 에서 killtran 이 돌아온 때 B 의 합계는 10개 중 2개였습니다.

Case 10 의 C 는 같은 빌드에서 kill 까지만 떼어 5번 돌려 봤는데, 매번 killtran 뒤 3~5초 더 돌다가 "Your transaction has been aborted by the system" 으로 끝났습니다. 승인합니다.

## CUBRID/cubrid-testcases#4803

- 새 게시 없음: head `bbd832a555` 가 1라운드와 같고, Approve 6218557787 이 그대로다.
