# PR #8765 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8765](https://github.com/CUBRID/cubrid/pull/8765)
**제목:** [CBRD-27539] Fix module AGENTS.md and agent docs against live code
**작성자:** vimkim
**HEAD SHA:** `aa6ca40ccd` (develop merge-base `7ac243883e`, 이후 develop 37 커밋)
**JIRA:** CBRD-27539 (Sub-task, Develop) / 연관: 상위 CBRD-27537, 분리 이슈 CBRD-28388 / 28409 / 28410 / 28411
**TC PR:** CUBRID/cubrid-testcases#4487 (`tc/pr-8765` 31d9f94b, 빈 draft) / CUBRID/cubrid-testcases-private-ex#5179 (d78546a3, 빈 draft)
**리뷰 일시:** 2026-11-30
**리뷰 결정:** 엔진 PR Approve (본문만, kangmin5505의 `src/sp/AGENTS.md:17` 2건 반영 요청, 2026-11-30 게시 review 6106434406) / TC PR 2건 리뷰 없음 (빈 draft)

> **TL;DR** (Non-blocking): 문서 31개와 코드 주석 2곳만 바꾸는 PR이다. 백틱으로 인용한 파일·심볼, 상대 링크·앵커, 절차 문서의 주요 주장을 head 트리와 대조했고 새 결함은 찾지 못했다. kangmin5505의 마지막 리뷰(aa6ca40 기준, `src/sp/AGENTS.md:17` 2건)는 코드로 확인하니 둘 다 맞고, 아직 작성자 답과 수정 커밋이 없다.

## Summary

- **변경 요약**: 루트 `AGENTS.md`를 다시 줄여 작업별 안내는 `docs/build.md`, `docs/pull-requests.md`로 옮기고, 에러 코드·recovery index·XASL 변경 절차를 각 모듈 `AGENTS.md`로 옮기고, 모듈 문서 21개의 틀린 파일·심볼·절차를 코드에 맞췄다.
- **주요 이슈**: 새로 찾은 것은 없음. 남은 것은 kangmin5505가 지적한 `src/sp/AGENTS.md:17`의 두 문장이다.
- **확인 필요 사항**: 작성자가 kangmin5505의 마지막 리뷰(issuecomment-7238022625)를 반영해야 한다.

---

## Findings

없음

## JIRA -> Engine PR

기준: JIRA "2차 작업 범위 (PR(2))"의 항목과 "완료 조건 제안"을 head와 대조했다. design.md / test.md 첨부는 없다 (`cubrid-jira attachment`: no attachments).

| 항목 | PR 상태 | 판정 |
|------|---------|------|
| 문서 계층 우선순위 | 루트 `AGENTS.md` "Precedence and Scope" (코드·빌드 파일 > 문서, 하위 문서는 스스로 좁힌다고 적은 곳만 우선) | 충족 |
| `ER_LAST_ERROR` sentinel 절차 | `src/base/AGENTS.md` "Adding a New Error Code": `er_set ()`의 `err_id <= ER_LAST_ERROR` 거부(`error_manager.c:1508`), `cubrid.msg` 두 곳 `$set 5`의 `1423 Last Error` 줄 이동과 일치 | 충족 |
| recovery index 체크리스트 (TDE 분류 포함) | `src/transaction/AGENTS.md` "Adding a Recovery Index": `RV_LAST_LOGID` alias, `rv_check_rvfuns ()` (`!NDEBUG`에서 `log_initialize_internal ()`가 호출), `LOG_IS_PAGELESS_RCVINDEX`, `LOG_IS_MVCC_*`, TDE `pgbuf_get_tde_algorithm (addr->pgptr)` 경로 모두 코드와 일치 | 충족 |
| 하위 모듈 `AGENTS.md` 정비 | 저장소 `AGENTS.md` 23개 전부 변경. 확인한 주장은 모두 코드와 맞으나 `src/sp/AGENTS.md:17` 2건이 미반영 (Existing Comments) | 부분 |
| 코드 주석 2건 정정 (동작 변경 없음) | `error_code.h`의 `dbi_compat.h` 안내 삭제(`dbi_compat.h`에 `ER_*` 정의 없음), `execute_statement.c` serial 최솟값 주석을 `negative_e38 (DB_SERIAL_MIN)`로 (`do_create_serial ()`이 `negative_e38`을 clone) | 충족 |
| 코드 수정 항목 분리 | CBRD-28388 / 28409 / 28410 / 28411 링크, 문서가 현재 동작과 이슈 번호를 함께 적음 | 충족 |
| 링크·diff 검사 (완료 조건) | 상대 링크와 `#anchor` 0건 불일치, `git diff --check` 깨끗 (아래 Runtime Verification) | 충족 |

판정: `src/sp/AGENTS.md:17`의 기존 지적 2건이 반영되면 충족. 그 밖의 항목은 모두 충족.

## TC PRs

기준: 문서·주석 전용 PR이라 엔진 동작 시나리오가 없다. PR 본문 Test Plan도 문서 검사만 적고, JIRA `test.md`는 없다.

| 시나리오 | 근거 | 판정 |
|----------|------|------|
| (해당 없음: 실행 코드 변경 0줄) | `git diff 7ac243883e aa6ca40ccd -- '*.c' '*.h' '*.cpp' '*.hpp'`가 주석 줄 3개만 바꿈 | 해당 없음 |

두 TC PR 모두 develop 대비 ahead 1 커밋에 파일 변경 0건인 bot 생성 빈 draft다. 리뷰할 내용이 없고, TC Merge Gate 안내대로 엔진 PR 머지 직전에 함께 닫으면 된다.

판정: TC 리뷰 불필요.

## TLA+ Verification

판정: 면제. 사용자가 "tla없이"로 요청했고, Step 3d 면제 조건(실행 문장 변경 없음)에도 해당한다. 엔진 소스 diff는 `src/base/error_code.h` 주석 1줄 삭제와 `src/query/execute_statement.c` 주석 2줄 변경뿐이다.

## Runtime Verification

- 빌드·CTP: 실행하지 않음. 주석·문서만 바뀌어 빌드 대상이 없다 (`cubrid-build` P7).
- CI (head `aa6ca40ccd`): `code-style`, `cppcheck`, `license`, `memory-monitor-check`, `pr-style` 통과. `Check TC PRs` 실패는 빈 TC draft가 열려 있어서 나는 정상 상태다.
- 심볼·파일 대조: 바뀐 Markdown 31개에서 백틱 안의 파일명과 식별자를 뽑아 `git ls-files` / `git grep -w`로 대조했다. 걸린 33건은 `.c/.h` 쌍 표기, 예시 이름(`xfoo`, `NET_SERVER_FOO`), 접두사(`qexec_`), 외부 저장소 경로(`CTP/common/script/util_common.sh`, `src/cci/base_error_code.h`), 생성 파일(`load_lexer.cpp`)뿐이고 실제 없는 이름은 0건.
- 링크: 상대 링크와 `#anchor`(GitHub slug) 불일치 0건. `git diff --check` 출력 없음.
- 절차·표 주장 표본 대조 (코드 읽기): `build.sh` 기본 `all` = `clean build dist`와 `rm -rf $prefix_dir/* $build_dir/*`, `-Werror`가 `Release|RelWithDebInfo`에만 붙음, gha-ci `/run` 문법과 `develop|feature/*` 제한, tc-merge-gate의 draft 차단, communication 빌드 표 12행(`cubrid/cs/sa CMakeLists.txt`), `unit_tests` 모듈 표(`add_test` 유무·Catch2 여부), CAS 함수 코드의 `static_assert`와 `proxy_*_fn_table[func_code - 1]`, `fetch_arith_op ()`의 `default: return NULL`, `util_get_library_name ()`의 `VACUUMDB`/`TDE` 기본값, `create_daemon ()`의 SA `assert (false)`, 카탈로그 상수 7개 값. 모두 문서와 일치.

## Existing Comments

| 코멘트 | 위치 | 내용 | 상태 |
|--------|------|------|------|
| kangmin5505 issuecomment-7238022625 (aa6ca40 기준) | `src/sp/AGENTS.md:17` | (1) `SERVER_MODE`에서 fork 실패는 계속 retry하지 않는다: `m_failure_count > 10`이면 `FAILED_TO_INITIALIZE`로 가서 boot가 실패한다 (`pl_sr.cpp` `do_check_state ()`). (2) `SA_MODE`는 normal client가 아니면 `stored_procedure`가 켜져 있어도 `cub_pl`을 띄우지 않고 (`pl_server_init ()`의 `BOOT_NORMAL_CLIENT_TYPE` 검사), SP 호출은 `ER_SP_NOT_RUNNING_PL_SERVER`로 실패한다 | 코드로 확인: 두 건 모두 맞음. 작성자 답 없음, 수정 커밋 없음 |
