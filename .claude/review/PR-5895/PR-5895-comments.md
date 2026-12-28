# PR #5895 게시용 코멘트

## CUBRID/cubrid-testcases-private-ex#5895

리뷰 이벤트: APPROVE, commit_id `83013cd07cc68232b3c8a0b034be5378dd8c7e95`, 인라인 없음

**top-level**

develop `5ec2446b1c`의 CI 빌드에서 이 TC를 CTP shell 컨테이너로 돌렸고, debug 3회와 release 1회 모두 11개 검사가 OK였습니다. 수정 직전 커밋 `bc34094368`을 optdebug로 빌드해 돌리면 case 1, 4, 5는 OK이고 case 2, 3, 6~11은 워커 수가 달라 NOK입니다. 본문 검증표의 2671 결과와 같은 목록입니다.

답지의 행 값(100000 / 49950000, 재귀 CTE 175000 / 275000)은 손으로 계산한 값과 같고, 워커 수 2, 3, 4도 `compute_parallel_degree`의 자동 경로(930페이지 -> 3, `parallelism` 기본값 4로 자름)와 힌트 경로(코어 수로만 자름)로 계산한 값과 같습니다. 코어 수 검사도 서버의 `effective()`처럼 affinity와 cgroup quota 중 작은 쪽을 내림으로 셉니다.

앞서 남겨진 코멘트 3건이 `83013cd07`에서 반영된 것도 확인했습니다.
