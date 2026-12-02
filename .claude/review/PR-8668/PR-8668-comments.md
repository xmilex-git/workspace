# PR #8668 post-ready review comments

## CUBRID/cubrid#8668 (engine)

- review event: Approve, commit_id 342186c9ca
- inline: 없음 (Finding 1 은 PR 본문 대상이라 top-level)

### top-level

재사용 버퍼를 새로 할당하는 경로와 회차를 끝내는 경로를 확인했습니다. merge-base debug 빌드에서는 두 TC 가 각각 `scan_open_index_scan ()` 과 `BTS_SAVE_OID_IN_BUFFER` 의 assert 로 죽고, 이 PR 빌드에서는 release·debug 모두 같은 결과가 나옵니다.

본문 Implementation 의 "기본 파라미터 이상에서는 soft 한도와 용량이 같아 이 분기에 닿지 않습니다" 는 파라미터를 키웠다 줄인 뒤에는 맞지 않습니다. `256k` 에서 쓴 32768 OID 버퍼가 목록으로 돌아가면, 기본값으로 내린 뒤에도 `capacity >= capacity_needed` 라 그대로 쓰이고 `max_oid_cnt` 만 8192 가 됩니다. 계측한 빌드로 `256k` -> `default` 순서로 같은 범위를 스캔해 보니 기본값에서 이 분기가 탔습니다(`n_oids_read_last_iteration` 14000, `max_oid_cnt` 8192). 코드 주석에는 이 경우가 적혀 있으니, 본문도 "기본값 이상으로 새로 할당한 버퍼에서는" 으로 고치고, develop 이 기본값에서도 이 경로에 들어갈 수 있었다는 점을 JIRA 에 남기면 어떨까요? 지금 TC 는 이 순서를 돌리지 않습니다.

## CUBRID/cubrid-testcases#4365 (TC)

- review event: Approve, commit_id 9f9dbacd1b, 본문 없음

## CUBRID/cubrid-testcases-private-ex#5061

- 리뷰 없음 (변경 없는 draft)
