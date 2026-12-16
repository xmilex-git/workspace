# PR #5146 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5146](https://github.com/CUBRID/cubrid-testcases/pull/5146)
**제목:** [CBRD-27561] Extend testcase for NEXTVAL of two serials on different heap pages
**작성자:** ssihil
**HEAD SHA:** `11bd92cbce3b0d5915ac0c2375ae93f878e4ba24` (develop merge-base `a2127e4227`, 파일 2개 이동 + 수정, +113/-26)
**JIRA:** CBRD-27561 (Correct Error, Resolved) / 엔진 PR CUBRID/cubrid#8106 (2026-10-12 머지, `fd540db0c`) / 연관: CBRD-27299, CBRD-28695 (열림, 이 TC가 피해 가는 결함)
**TC PR:** 이 PR 자체 (기존 TC PR CUBRID/cubrid-testcases#3647 의 후속 확장), private-ex 변경 없음
**리뷰 일시:** 2026-12-16
**리뷰 결정:** TC PR #5146: Approve

> **TL;DR** (Non-blocking): 이슈의 재현(serial 400개를 사이에 둔 두 serial)을 Case 9 로 더하고, 파일을 `_13_issues/_26_2h` 로 옮기고, 헤더를 writing-rules 에 맞춘다. 수정 전 `dbb986faf` optdebug 에서 Case 9 가 4회 중 4회 이슈와 같은 `rmutex` assert 로 서버를 중단시키고, 최신 develop `be34c5da` optdebug 에서는 sql, sql_by_cci 둘 다 통과한다.

## Summary

- **변경 요약**: `cbrd_27561` 이동, 헤더 정리, hash join 테이블 이름 `t_h1/t_h2` -> `t_ha/t_hb`, Case 9 추가.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

없음. TC 파일 두 개만 바꾸며 엔진 코드 변경이 없다.

## TC PRs

기준: JIRA 에 첨부(`test.md`)가 없어, 시나리오는 JIRA 본문의 Repro, Additional Information 의 수정 두 곳, 엔진 PR #8106 본문의 Implementation 항목이다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| JIRA Repro: 다른 heap 페이지의 두 serial, 4000 / 4000 / 102001 | Case 9 (수정 전 4/4 중단, develop 통과) | 충족 |
| SP 와 NEXTVAL 이 한 문장에 있으면 subquery 직렬 | Case 1, 4 (대조 2, 3) | 충족 |
| hash join 조건의 PARALLEL_ENABLE 인자에 NEXTVAL 이면 직렬 hash join | Case 5 (대조 6) | 충족 |
| PARALLEL_ENABLE 이 아닌 SP 인자의 NEXTVAL, 세션 변수 | Case 7, 8 | 충족 |
| 메서드 호출 + NEXTVAL (`TARGET_METHOD` 분기) | 본문 "넣지 않은 것": 메서드를 부르는 문장은 수정 전에도 직렬이라 구분 불가 | 제외 사유 있음 |

파일 검토:
- 헤더 1~60행에 `'`, `?`, `;`, `--` 가 없다 (`/usr/bin/grep -nE "['?;]|--"` 0건). 파일은 ASCII, LF, 마지막 문장 `;` 로 끝남.
- 76~78행 threshold 주석: "221 pages" 는 develop optdebug 의 `show heap capacity of t_ha` 의 `Num_pages 221` 과 같다. test_mode 가 `parallel_hash_join_page_threshold` (기본 256 페이지)를 0 으로 내리는 것은 `system_parameter.c` 의 test_mode 분기와 같다.
- 156~157행: 하나마다 커밋하며 지우는 이유는 CBRD-28695 본문(한 트랜잭션에서 DROP SERIAL 400개 -> debug 커밋 중 assert)과 맞다. PL/CSQL 의 `COMMIT` 은 기본 설정에서 동작한다(매뉴얼 `pl_tcl.rst`, `pl_transaction_control` 은 Java SP 에만 적용).
- Case 9 기대값: `s_first` 1..2000 -> `f_pe` 2..2001, `s_last` -> 100002..102001, count = distinct = 4000, max 102001, current_val 2000. 답지와 같다.
- 정리: `p_fill (0)`, `drop procedure p_fill`, `s_first`, `s_last` 를 지우고 `hash_join_runtime_filter` 를 되돌린다.
- 옛 경로 `_36_guava/cbrd_27561` 을 가리키는 파일이 PR head 의 `sql/` 에 없다.
- 본문의 검증 표(수정 전 debug 중단, case 9 단독 3회 중단)는 아래 실행과 어긋나지 않는다.

판정: 승인.

## TLA+ Verification

해당 없음. TC 파일 두 개(`.sql`, `.answer`)만 바꾸는 PR 이며 엔진 코드 변경이 없다.

## Runtime Verification

- **develop**: CI tarball `be34c5da54` optdebug (11.5.0.3517-be34c5d, gha-ci run 49789358755), `libcubrid.so` sha256 `8c676242864c04c0…`. PR head `11bd92cbc` 의 두 파일을 adhoc 트리 `_99_review_adhoc/cbrd_27561` 에 복사, `--testcases-as-is`.
  - `just ctp sql`: PASSED 1/1, 답지와 다른 줄 0 (`/home/cubrid/ctp-run-out/workspace/sql-20261216T115742Z-3241458`).
  - `just ctp sql_by_cci`: PASSED 1/1, `summary_info` Num_success=1 (`sql_by_cci-20261216T120004Z-3307700`). `.answer_cci` 불필요.
- **수정 전**: `dbb986faf1` (`fd540db0c` 의 부모, CBRD-27299 포함) 로컬 optdebug 빌드 (11.5.0.2659-dbb986f), `libcubrid.so` sha256 `a509ffb6a639d93a…`. 아카이브 tarball 은 없음(404).
  - 전체 파일 1회: Case 9 에서 서버 중단, `critical_section.c:2234` `rmutex->owner == thread_p->get_id ()` (서버 로그의 병렬 XASL 순서상 UNION 질의 Case 1~4, 7, 8 뒤 7번째 = Case 9). 이번 실행에서 Case 5 는 중단 없이 지났다.
  - Case 9 만 남긴 파일 3회: 3회 모두 중단 (`:2175` `thread_p->get_id () != thread_id_t ()` 2회, `:2234` 1회). 이슈의 두 assert 와 같다.
- release 수정 전 빌드의 멈춤(헤더 36~37행 "can hang")은 돌리지 않았다. 작성자 본문의 3회 중 3회 기록을 따른다.
