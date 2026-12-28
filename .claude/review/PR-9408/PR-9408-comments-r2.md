# PR #9408 게시용 코멘트 (2차)

## CUBRID/cubrid #9408 — event: APPROVE (head `7c52e27d09`)

### top-level

`7c52e27d0` 을 develop `637375a93` 과 합친 CI 빌드로 다시 돌렸고, 남긴 세 가지가 모두 고쳐진 것을 확인했습니다.

- **39~40자리 상수**: 처음 드린 재현 SQL 의 행 경로 페이지가 0 이 되었습니다(develop 은 워커마다 0~7). 40만 행 표에서 행당 명령어 수는 `k < 9 AND n > ? * (1.0 / 3)` 이 260, `k < 9 AND n > ? / 3.0` 이 275 로, 대조인 `? * 1.5`(243)에 가깝습니다(release, 직렬).
- **결과**: 경계 값 720회가 이 PR 에서는 모두 배치로 돌았고 결과가 develop 과 같습니다. 한 준비문에 타입이 다른 값, NULL, 넘치는 값을 번갈아 준 397회와 워커 4개 병렬 스캔도 같습니다(debug, release).
- **`eb_num_leaf_constant ()`**: 두 함수를 따로 떼어 임의의 상수 40만 개를 정확한 분수 계산과 맞춰 봤고, 다른 답이 없습니다.
- **`INDEX_CARDINALITY`**: 다른 세션의 `ALTER TABLE u` 가 커밋되지 않은 동안에도 develop 처럼 기다리지 않습니다.

## CUBRID/cubrid-testcases #5293 — event: APPROVE (head `39da463e22`)

### top-level

Case 14 를 확인했습니다. 39~40자리 값의 양수와 음수, 열의 38자리를 넘는 값, 행을 대부분 걸러 내는 조건이 모두 들어 있습니다. 엔진 PR `7c52e27d0` 의 CI debug 빌드에서 csql 로 돌린 값이 답안과 같습니다.
