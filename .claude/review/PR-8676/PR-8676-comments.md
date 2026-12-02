# PR #8676 리뷰 코멘트 (게시 대기 초안)

## 1. Engine PR: CUBRID/cubrid#8676

- **Event:** `APPROVE`
- **Commit ID:** `3c1f47820a3944a01cede264f19d48c442c57792`
- **Inline comments:** 없음

### Top-level body

`qexec_merge_list_outer` 에서 during-join 조건이 있는 RIGHT OUTER merge join이 키 그룹별 `inner_matched` 플래그로 매칭 여부를 기록하고, 그룹 종료 4곳과 `exit_on_end` 에서 미매칭 inner 행만 정산하는 흐름을 확인했습니다. `exit_on_error` 에서는 `pending_group_cnt` 를 0으로 지워 정산을 건너뛰고 `db_private_free_and_init` 으로 버퍼를 해제합니다. optdebug CS 빌드(`use_system_malloc=yes` 포함)에서 Jira Q1·Q2·g1/g2, 다중 컬럼 키, 멀티페이지 그룹, 그룹 도중 0으로 나누기 오류 경로까지 `USE_NL` 과 결과가 같고 누수·assert가 없음을 확인했습니다.

---

## 2. Public TC PR: CUBRID/cubrid-testcases#4375

- **Event:** `APPROVE`
- **Commit ID:** `d3b5447a35e6501aaff0e3489bd72425ca10094c`
- **Inline comments:** 없음

### Top-level body

`sql/_36_guava/cbrd_28206/cases/cbrd_28206.sql` 이 Jira Q1·Q2·g1/g2, 4개 정산 지점(M1 k=6·7·11, J1, J3, B1), LEFT 대칭 가드(L1), 20x200 멀티페이지 그룹(B1)을 모두 덮는 것을 확인했습니다. 로컬 optdebug CTP 실행에서 merge-base(`baf3db020`) 빌드는 13줄 차이로 NOK(J1~J3·M1 중복 NULL 행, M2·O1·B1 FAIL, L1 PASS), PR 헤드(`3c1f47820`) 빌드는 0줄 차이로 OK가 나옵니다.

---

## 3. Private TC PR: CUBRID/cubrid-testcases-private-ex#5072

- **Event:** 리뷰 생략 (변경 파일 0건, 빈 Draft)
