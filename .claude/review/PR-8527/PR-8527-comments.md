# PR #8527 게시용 리뷰 코멘트

게시 전 확인용. 사용자 승인 뒤에만 GitHub 에 올린다.

## 1. CUBRID/cubrid#8527 (엔진)

- 이벤트: APPROVE
- commit_id: `eac51e65ac497fa2407546b2c4fe3acf4e44f88d`

### Top-level

FLOAT/DOUBLE -> CHAR(n) 변환과 `qstr_concatenate ()` 의 할당을 head(`eac51e65a`) 기준으로 읽고 돌려 봤습니다. `cbrd_28108` 은 merge-base(`8e6c51784`) debug 빌드에서 Case 11 이 서버를 내리고(`-21019`, core 1개) 이 PR 의 debug 빌드에서 OK 입니다. `qstr_concatenate ()` 두 갈래에서 할당한 바이트와 쓴 바이트를 찍어 본 빌드에서는 CHAR(10)·(24)·(5)·(3), `CONCAT`, NUMERIC CAST, `charset euckr`(17바이트), VARCHAR 갈래까지 두 값이 모두 같았고, `missing_pad_size` 는 인자 글자 수로만 계산되어 CBRD-24850 이 없앤 재계산도 들어가지 않습니다.

### Inline

없음

## 2. CUBRID/cubrid-testcases#4194 (TC)

- 이벤트: APPROVE
- commit_id: `1986863d2ee20be26f2bffcadee12ea1eb22e321`

### Top-level

`cbrd_28108` 을 merge-base(`8e6c51784`) debug 빌드와 엔진 PR(`eac51e65a`) debug 빌드에서 돌려 봤습니다. merge-base 는 답지와 36줄이 다르고 Case 11 에서 서버가 내려가며, 엔진 PR 빌드는 OK 입니다. 엔진 PR CI 에서 sql_by_cci 도 이 케이스는 통과했습니다.

## 3. CUBRID/cubrid-testcases-private-ex#4902

리뷰 없음 (변경 파일 없음).
