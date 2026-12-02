# PR #8414 게시용 리뷰 코멘트 (2차)

게시 전 확인용. 사용자 승인 뒤에만 GitHub 에 올린다. 1차(2026-11-17 13:25 KST 게시)는 `PR-8414-comments.r1.md`.

## 1. CUBRID/cubrid#8414 (엔진)

- 이벤트: APPROVE
- commit_id: `6929e64d0021273ab297c78e9cde47b367ecef7d`

### Top-level

반영 확인했습니다. 1차 리뷰 이후 엔진은 주석 커밋(`da462e8ba`)과 develop merge 만 더해졌고 나머지 6개 커밋은 그대로입니다. head(`6929e64d0`) debug 빌드와 `tc/pr-8414`(`d9cd48ce9`)로 `cbrd_27798`, `cbrd_27505` 를 돌려 보니 sql, sql_by_cci 모두 OK 였습니다. 지금 돌고 있는 gha-ci(run 44037636106)는 TC `3e40054b3` 로 시작해서, sql_by_cci 의 `cbrd_27798` 은 `d9cd48ce9` 로 다시 돌려야 할 수 있습니다.

### Inline

없음 (1차 NIT 스레드는 작성자 답글로 정리됨, 재게시하지 않음)

## 2. CUBRID/cubrid-testcases#4043 (TC)

- 이벤트: APPROVE
- commit_id: `d9cd48ce92f157441d71e16e036dfae8a38f463e`

### Top-level

`cbrd_27505` Case 23 의 두 trace 와 제목, `c5_gby` 의 문자열 출력 반영 확인했습니다. 엔진 PR(`6929e64d0`) debug 빌드에서 `cbrd_27798`, `cbrd_27505` 가 sql 과 sql_by_cci 모두 OK 입니다.

## 3. CUBRID/cubrid-testcases-private-ex#4750

리뷰 없음 (변경 파일 없음).
