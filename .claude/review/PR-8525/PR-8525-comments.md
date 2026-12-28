# PR #8525 리뷰 코멘트 (5차, 증분)

4차 코멘트는 `PR-8525-comments-r4.md`에 있다.

## 1. CUBRID/cubrid#8525

- **Target PR:** `CUBRID/cubrid#8525`
- **Review Event:** 게시하지 않음. 4차 Approve(review `6201290346`, commit `dc8165cb13`)가 살아 있고, 그 뒤 커밋은 develop 병합 3개뿐이며 PR 고유 패치는 내용 차이 0줄이다.

---

## 2. CUBRID/cubrid-testcases-private-ex#4897

- **Target PR:** `CUBRID/cubrid-testcases-private-ex#4897`
- **Commit ID:** `f2b5c7aef4bdcb1d7a9d7c3ea6ac9983ca30b0e6`
- **Review Event:** `APPROVE` (4차 Request changes `6201290415`를 푼다)
- **Inline:** 없음

### Top-level body

`_05_cubrid_dblink_ddl.answer` 수정 확인했습니다. 38626e41f 이 들어간 CI run 47708751402 에서 `cbrd_24501_cubrid` 가 통과했습니다.

그 뒤 커밋은 엔진 6ce3caf56 CI debug 빌드와 이 브랜치 f2b5c7aef 로 이 PR 이 바꾼 shell 디렉터리 23 개를 cubridci 컨테이너에서 돌렸고 모두 OK 였습니다. b264ebac8 의 `±3.5E+38` 두 줄은 행을 넣지 않아 `_05` 의 id 5..11 이 그대로였고, develop 병합에서 합치신 `bug_bts_11093` 답지 두 개(`bug_bts_11093`, `partition_tbls`)도 실행 결과와 같았습니다.

trailing_space 의 대조군은 develop d4aef363c debug 빌드에서 `_03` Case 1, 2, 4, 5 와 `_05` Case 1~5, 8, 9 가 모두 FAIL 을 내서, 주석에 적으신 대로 develop 에서는 해시 결과와 짝 질의 결과가 다릅니다.

말씀하신 t1 16, 17 `upd3` 행은 제 환경에서는 나오지 않았습니다. develop d4aef363c 빌드에 develop TC 로 돌린 `cbrd_24501_cubrid` 와 6ce3caf56 빌드에 이 브랜치로 돌린 것 모두 `_03`, `_05`, `_06`, `_07` 이 답지와 같았습니다.

---

## 3. CUBRID/cubrid-testcases#4190

- **Target PR:** `CUBRID/cubrid-testcases#4190`
- **Review Event:** 게시하지 않음. 3차 Approve(review `6106451204`, commit `e966954129`)가 살아 있고, 그 뒤 증분 `02b9d872b3`(en_cs TC 4개 삭제)는 `language_support.c`에서 `utf8_en_cs`/`utf8_bin`, `iso88591_en_cs`/`iso88591_bin`이 같은 비교/해시 함수와 weight 테이블을 쓰는 것으로 확인했다.
