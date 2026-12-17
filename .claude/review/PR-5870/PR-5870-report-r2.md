# PR #5870 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid-testcases-private-ex#5870](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5870)
**제목:** [CBRD-27486] Extend testcase for lock waits after a parallel query and for the engine's temporary waits
**작성자:** ssihil
**HEAD SHA:** `336c1d013fb7` (r1 `789c7068a` 이후 커밋 1개, develop merge-base `f7577c8dc` 그대로)
**JIRA:** CBRD-27486 (Correct Error, Test) / 연관: CBRD-27183
**TC PR:** 엔진 PR CUBRID/cubrid#8034 (merged `9699a883c`)의 후속 TC PR. 이 PR 자체가 private-ex TC PR이다.
**계기:** ssihil 7795805612, 4957532323 (2026-12-17 05:06Z) -- soheejung-cs 리뷰 6366982940(:202 case 1 csql 상한 없음)을 `336c1d013`에서 반영했다는 답글. 우리 r1 스레드(4942401754, :450 gdb)에는 답글이 없다.
**리뷰 일시:** 2026-12-17
**리뷰 결정:** COMMENT, 우리 r1 :450 스레드에 답글 1건 (case 7-12 변경 없음, 요청 유지). r1 REQUEST_CHANGES 6366816944는 그대로 둔다. 리뷰 세션 판단(P41). 게시: review 6385558137 (`336c1d013`), 답글 4957625936 (:450). reviewDecision CHANGES_REQUESTED 유지

> **TL;DR** (Blocking): `336c1d013`은 적재 csql과 case 1 csql에 `timeout ${csql_timeout}`을 붙인 2줄이고, develop 3532에서 optdebug 12/12, release 11/11 OK다. r1의 gdb 지적(case 7-12)은 코드도 스레드 답글도 그대로라 Request changes가 유지된다.

## Summary

- **변경 요약**: 판정 전에 상한 없이 돌던 csql 두 곳(149행 적재, 202행 case 1 trace)을 `timeout ${csql_timeout}`(97행, 300초)으로 감쌈.
- **주요 이슈**: r1 Finding 1 (case 7-12 gdb) 미반영.
- **확인 필요 사항**: 없음 (gdb 금지 범위 논의는 #5842 :74 스레드, 우리 답글 4957521217)

---

## Findings

### Blocking (must fix)

1. `cbrd_27486.sh:111`, `:358-431`, `:449-457` -- r1 Finding 1 그대로. case 7-12는 stand-alone csql을 gdb 아래에서 띄워 `log_Gl.trantable.all_tdes[log_Tran_index].wait_msecs`와 `wait_msecs_override`를 breakpoint에서 읽는다. `789c7068a..336c1d013` diff는 149행과 202행 두 줄뿐이라 이 구간은 한 글자도 바뀌지 않았다. 사용자 12-15 결정(ptrace 도구 전면 금지, fault injection만)이 바뀌지 않아 판단 기준도 같다.

새 커밋 자체에는 지적 없음:
- `csql_timeout=300`이 97행에서 먼저 정해져 149행에서 빈 값이 되지 않는다.
- 적재가 300초를 넘겨 죽으면 `load.log`에 `200000` 줄이 없어 187행 `abort_test "dataset not loaded ..."`로 끝난다.
- case 1이 죽으면 `parallel workers` 줄이 4개가 안 되어 212행 `write_nok` -> `do_cleanup` -> `finish`로 끝난다(작성자 0.05초 실행과 같은 경로).

## develop 대비 달라지는 것

없음 -- TC 파일 하나만 바뀌고 엔진 diff가 없다.

## TC PRs

r1 시나리오 표(`PR-5870-report.md`) 그대로 유효. 이번 커밋은 case 구성과 기대값을 바꾸지 않는다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1-T3, Repro, Actual Result, (3), (4) | case 1-6 | 충족 (r1과 같음) |
| (1) release 수정 전 실패, (2) -2 구간 단독 검출 | case 7-11 (gdb) | 미충족 -- Finding 1 |

- 본문 검증 표는 `11.5.0.3515-5ec2446` release 11/11, debug 12/12로 바뀌었고 아래 실행(3532)과 맞는다.
- 판정: Request changes 유지 (Finding 1).

## TLA+ Verification

해당 없음 -- TC 셸 스크립트 하나의 2줄만 바뀌고 엔진 diff가 없다 (P39).

## Runtime Verification

| 빌드 | 종류 | TC ref | 결과 | 시간 |
|---|---|---|---|---|
| develop `ca98c9122e` (11.5.0.3532), libcubrid sha256 `63382806a64f...` | optdebug (CI debug 슬롯) | `pull/5870/head` `336c1d013fb7` | 12/12 OK, core 0 | 56.7s |
| develop `ca98c9122e` (11.5.0.3532), libcubrid sha256 `2094d400ef78...` | release | `pull/5870/head` `336c1d013fb7` | 11/11 OK, core 0 | 51.6s |

- `just ctp shell _06_issues/_26_2h/cbrd_27486`, 이미지 `cubridci@sha256:16034cb1`, `parallelism=4`. provenance `testcases=...@pull/5870/head(336c1d013fb7)` 확인. 결과: `/home/cubrid/ctp-run-out/workspace/shell-20261217T051353Z-2518699` (optdebug), `shell-20261217T051554Z-2550600` (release).
- `ca98c9122e`는 리뷰 시점 최신 develop(2026-12-17 05:00Z, CBRD-28185)이다. r1 실행(3508)과 작성자 실행(3515)보다 새 빌드에서도 결과가 같다.
- timeout 경로(상한 초과 -> NOK -> 정리)는 직접 돌리지 않고 코드로 확인했다. 작성자가 상한 0.05초로 돌린 결과를 재사용했다.

## Existing Comments

| 코멘트 | 상태 |
|---|---|
| xmilex-git 4942401754 (:450, r1 gdb) | 작성자 답 없음, 코드 그대로 -> 이번 라운드 답글로 유지 표시 |
| soheejung-cs 4942539906 (:202 case 1 상한) | `336c1d013` 반영, 작성자 답 4957532323 |
| ssihil 자기 리뷰 6건 | r1 때 모두 반영됨 |
