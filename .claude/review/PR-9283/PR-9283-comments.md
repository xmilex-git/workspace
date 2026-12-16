# PR #9283 post-ready comments

## CUBRID/cubrid#9283

- event: APPROVE
- commit_id: 49d1ad99ea91abd9beee09f3a038f5c4e76194a9
- inline: 없음

본문:

옵션과 no-redo build 경로, backup 상호 배제, restore 거부 판정까지 CBRD-27071 뒤에 붙은 코드가 남김없이 빠진 것을 확인했습니다. `logpb_backup ()`의 대기 루프는 CBRD-27071 이전 모양으로 돌아왔고, page_buffer.c에서 빠진 코드는 CBRD-28265가 넣은 코드와 줄 단위로 같습니다. 옵션 없는 `loaddb -i`와 `CREATE INDEX`는 develop과 같은 경로(`BT_LOAD_LOG_INLINE`, `index_build_parallel_leaf`)를 탑니다.

이 PR 빌드(optdebug, release)에서 `--no-logging-index`는 SA, CS 모두 `unrecognized option`으로 rc=1이고, develop(`5ec2446b1c`)에서는 같은 명령이 rc=0으로 끝납니다. CUBRID/cubrid-testcases-private-ex#5891의 바뀐 shell TC와 `cbrd_28021_shard_put`은 이 PR 빌드(optdebug)에서 CTP로 돌려 8개 모두 통과했습니다(NOK 0).

## CUBRID/cubrid-testcases-private-ex#5891

- event: APPROVE
- commit_id: 52a51ebd5b0203cc759df1787737d7ae420f2e86
- inline: 없음

본문:

CUBRID/cubrid#9283 빌드(optdebug)에서 바뀐 7개 TC와 `cbrd_28021_shard_put`을 CTP로 돌려 8개 모두 통과했고, 각 TC의 OK 수는 본문 표와 같습니다. `tc/pr-9283`에는 지운 8개 TC나 `--no-logging-index`를 가리키는 곳이 남아 있지 않습니다.

## CUBRID/cubrid-testcases#5141

변경 없는 draft라 리뷰하지 않는다.
