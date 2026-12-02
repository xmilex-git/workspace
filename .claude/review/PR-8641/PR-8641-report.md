# PR #8641 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8641](https://github.com/CUBRID/cubrid/pull/8641)
**제목:** [CBRD-28203] An index NL semi/anti join that stops at its first match leaks the multi-column keys of the key ranges it has not read, and a debug server aborts on the resource tracker
**작성자:** shparkcubrid
**HEAD SHA:** `792ba31e2` (develop merge-base `3f11aeb26`)
**JIRA:** CBRD-28203 (Correct Error, Open) / 연관: CBRD-27857, CBRD-28076
**TC PR:** CUBRID/cubrid-testcases#4339 (`tc/pr-8641` `3d2e6f063`) / cubrid-testcases-private-ex#5027 (빈 draft, 닫힘)
**리뷰 일시:** 2026-11-20
**리뷰 결정:** 엔진 PR #8641 Comment (top-level 본문에 Questions 1, TLA+ 실패로 Approve 불가) / TC #4339 Approve (플랜 확인 제안은 게시 안 함)

> **TL;DR** (작성자 확인 필요): JIRA 재현과 PR 이 고친 형태(semi, anti, HASH 파티션 inner, NL + LIMIT, 상관 부질의)는 head 에서 누수 0 이다. 그런데 PR 본문이 누수 0 이라고 적은 MIN/MAX 중 인덱스가 covering 이 아닌 형태는 head 에서도 같은 midxkey 버퍼 누수로 debug 서버가 abort 한다. develop 에도 있는 결함이라 이 PR 이 만든 것은 아니다.

## Summary

- **변경 요약**: `scan_clear_index_key_vals ()` 로 키 값 정리를 공통화하고, `scan_reset_scan_block ()` 이 `curr_keyno = -1` 로 되돌리기 전에 멈춘 패스의 키를 정리한다(+31 -22).
- **주요 이슈**: `S_GO_BACKWARD` 경로(MIN/MAX 전용 스캔)도 `curr_keyno = -1` 로 되돌리며 키를 정리하지 않는다(Questions 1).
- **확인 필요 사항**: Questions 1

---

## Findings

### Questions for the author

1. `src/query/scan_manager.c` `scan_next_index_scan ()` 의 `S_GO_BACKWARD` 분기 — PR 본문 표는 MIN/MAX 를 누수 0 인 형태로 적었다. 그런데 인덱스가 covering 이 아닌 MIN/MAX 전용 스캔은 `key_limit_upper = 1` 이 걸리지 않는다. 그래서 첫 키 범위 중간에서 `S_GO_BACKWARD` 로 넘어가고, `curr_keyno = -1` 뒤의 첫 열기가 `db_make_null` 로 키를 덮는다.
   ```c
   else if (scan_id->position == S_GO_BACKWARD)
     {
       SCAN_CODE ret;
       isidp->curr_keyno = -1;
   ```
   재현(TC 의 표, CS optdebug, 새 서버): `select min(y.b), max(y.b) from k14y y where y.b in (1, 2, 3) and y.d >= 0;` 는 그 요청 끝에서 resource tracker abort 가 난다(`object_primitive.c:9798` 의 midxkey 버퍼 12건). head `792ba31e2` 와 merge-base `3f11aeb26` 가 같다. 첫 열기(`scan_get_index_oidset ()` 의 `curr_keyno == -1` 분기)에서 덮기 전에 정리하면 두 경로가 함께 막힌다(TLA+ `fix-clear-at-open` 통과). 이 PR 에서 함께 고칠지, 본문의 MIN/MAX 행을 covering 형태로 좁히고 별도 이슈로 둘지 확인이 필요하다.

## JIRA -> Engine PR

기준: JIRA Expected Result 가 재현 조건에서 성립하는가. `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected: 둘째 질의가 `1324, 1983238` 을 돌려주고 해제되지 않은 메모리가 남지 않음 | TC #4339 Case 1: head optdebug CI ok. merge-base optdebug 는 같은 TC 에서 `amount = 5244`(전부 `scan_manager.c:1635`) 로 abort | 충족 |
| 원인 수정: 멈춘 패스의 키를 `scan_reset_scan_block ()` 에서 정리 | 구현. 끝까지 읽은 패스(`curr_keyno > key_cnt`)는 아무것도 하지 않고, 중복 제거로 빠진 키는 `eliminate_duplicated_keys ()` 가 정리하고 꼬리를 null 로 둔다(코드 확인) | 충족 |
| PR 본문의 "MIN/MAX 누수 0" | covering 형태는 0. covering 이 아닌 형태는 head 에서도 누수·abort | 부분 (Questions 1) |

판정: 충족(JIRA 범위). 같은 원인의 MIN/MAX 경로는 develop 에도 있는 결함이다.

## TC PRs

기준: PR 본문 검증 표의 시나리오가 TC 에 있는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 이슈 재현 q1 -> q2 | #4339 Case 1 | 통과 |
| EXISTS semi / NOT EXISTS anti | #4339 Case 2·3 | 통과 |
| 범위 + IN 키 목록 | #4339 Case 4 | 통과 |
| HASH 파티션 inner | #4339 Case 5 | 통과 |
| covering, NL + LIMIT, 상관 부질의, MIN/MAX | TC 없음(PR 본문 측정만). 리뷰 CS smoke 에서 head 누수 0, covering 이 아닌 MIN/MAX 만 누수 | 해당 없음 |

#4339 는 케이스·답안 짝, 머리 주석에 `;` 없음, 마지막에 `select 'done'` 을 두어 마지막 케이스의 누수도 다음 요청에서 잡는다. 플랜 줄이 없어 inner 가 다중 키 범위 인덱스 스캔인지는 답안이 보여 주지 않는다(옵티마이저가 플랜을 바꾸면 조용히 공허해짐). 판정: 승인 가능, 플랜 확인 줄은 제안.

## TLA+ Verification

TLA+ 검증: 실패 — `.claude/review/PR-8641/tla/scan-key-vals/`
- 속성: C1 safety(어떤 패스도 다음 패스가 덮을 키 버퍼를 남기지 않음, JIRA Expected) TLC 통과 / C2 safety(스캔이 끝나면 모든 키 버퍼 해제, JIRA Expected) TLC 통과 / C3 safety(정리가 스캔이 만들지 않은 슬롯을 해제하지 않음, PR Implementation) TLC 통과 / C4 safety(PR 본문 표의 형태 모두 누수 0) TLC 실패(H1). IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: H1 코드 cfg `minmax-noncovered` 실패, 런타임 재현(head optdebug `792ba31e2`, merge-base `3f11aeb26` 모두 abort, `object_primitive.c:9798` 12건), 후보 수정 cfg `fix-clear-at-open` 통과.
- mutant: 5개 모두 위반 검출(merge-base, 현재 키만 정리, 하한 검사 제거, 중복 제거 키 미정리, `scan_end_scan` 미정리). 살아남은 mutant 없음.
- 경계: 키 범위 3, 패스 4(scale 4, 5), 소유 부분집합 전부, 중복 제거 뒤 key_cnt 1..K.
- trace validation: 수용 8건(semi·EXISTS·NOT EXISTS·HASH 파티션·LIMIT·covering MIN/MAX 의 inner 스캔, 바깥 pk 스캔 2), 거부 3건. `792ba31e2` + TLATRACE, optdebug, SA 모드.
- 반례: H1(구멍, 런타임 재현, develop 에도 있음). 모델 오류 2건(`End` 뒤 재시작, MIN/MAX 역방향 읽기)은 trace divergence 로 찾아 고침.
- `RESULT: FAILED (1)` (24 cfg 중 H1 코드 cfg 1개, 2026-11-20)

## Runtime Verification

- CI (run 44664225458, head `792ba31e2`): build, sql(`tc/pr-8641` `3d2e6f063`), medium, sql_by_cci 통과. shell 은 `cbrd_28166`·`cbrd_27863` 2 NOK 인데, 최근 다른 PR run 11개에서 같은 두 케이스가 실패한다(flake 또는 develop 결함, PR 무관).
- fail-before: merge-base `3f11aeb26` optdebug CI 타볼, `just ctp sql _36_guava/cbrd_28203`(PR=8641): resource tracker abort, `amount = 5244`, `first_caller=scan_manager.c:1635`.
- 리뷰 CS smoke(review-only SQL, CTP 컨테이너, 새 서버): head optdebug 에서 covering MIN/MAX, `limit 1` 상관 부질의, NL + LIMIT, EXISTS, IN semi 모두 누수 0. covering 이 아닌 MIN/MAX(`y.d >= 0` 필터)는 head·merge-base 모두 abort(Questions 1).
- trace 기록 run: 계측 빌드(`libcubridsa.so` `7d9149b2`, SA).
