# PR #8603 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8603](https://github.com/CUBRID/cubrid/pull/8603)
**제목:** [CBRD-28157] Moving to the next partition does not reset the column caches inside a CASE or IF condition, so later partitions read the previous partition's freed values
**작성자:** shparkcubrid
**HEAD SHA:** `f5e605f98` (develop merge-base `5755e1c95`)
**JIRA:** CBRD-28157 (Correct Error, Develop) / 연관: CBRD-28158 (Duplicate, 같은 원인의 debug assert)
**TC PR:** CUBRID/cubrid-testcases#4291 (`tc/pr-8603` `78dcd002a`) / cubrid-testcases-private-ex#4982 (draft, 변경 없음)
**리뷰 일시:** 2026-11-19
**리뷰 결정:** 엔진 PR #8603 Approve / TC #4291 Approve (JIRA 11-18·11-19 두 꼴 추가 제안) — 게시 2026-11-19 review 5970898606, 5970898771

> **TL;DR** (Non-blocking): 결함을 찾지 못했다. 파티션을 옮길 때 리셋 walk 가 `arithptr->pred` 아래 열 캐시까지 비우고, head 는 JIRA 재현 7가지 꼴에서 일반 테이블과 결과가 같다. TC 에는 JIRA 코멘트로 더해진 재현 두 꼴이 빠져 있다.

## Summary

- **변경 요약**: `qexec_reset_regu_variable ()` 의 INARITH/OUTARITH 갈래가 `arithptr->pred` 도 `qexec_reset_pred_expr ()` 로 비운다(한 줄).
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음 (TC 보강 제안 1건은 TC PRs 절)

---

## Findings

없음

## JIRA -> Engine PR

기준: JIRA Expected Result 가 JIRA 재현 조건에서 성립하고, 코멘트로 더해진 재현과 CBRD-28158 이 같은 수정으로 닫히는가. `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 본문 재현: CASE(상관 NOT EXISTS) + CASE count 107 | TC Case 1, CI optdebug 통과, merge-base 는 첫 질의에서 서버 assert(`db_get_int`) | 충족 |
| 11-17 코멘트: cast 상수 OR 열, LIKE(실행 오류) | TC Case 2·3 (30·17670, 400·240600) | 충족 |
| 11-18 코멘트: `(x.a + 1 = -1) is null` 60600 | 리뷰 SQL: head 60600, merge-base 500997 | 충족 |
| 11-19 코멘트: 단순 CASE 286 | 리뷰 SQL: head 286, merge-base 29 (p0 행만) | 충족 |
| CBRD-28158: GROUP BY 파생 표 + CASE, debug assert | TC Case 6 head 0·NULL; CASE 안 IN 부질의 꼴은 merge-base 서버 종료(-21019), head 100·59300 | 충족 |

판정: 전 항목 충족. CBRD-28158 은 같은 결함이고 이 PR 로 닫힌다(이미 Duplicate 로 해결 처리됨).

## TC PRs

기준: PR 본문 검증 표 6행과 JIRA 코멘트의 재현이 TC PR 에 있는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| CASE(상관 NOT EXISTS)+CASE, 파티션 키별 | #4291 Case 1 | 충족 |
| CASE(cast 상수 OR 열) + 집계 | Case 2 | 충족 |
| CASE(LIKE) 실행 오류 | Case 3 | 충족 |
| IF 조건 | Case 4 | 충족 |
| 인덱스 키 조건 + CASE | Case 5 | 충족 |
| CBRD-28158 GROUP BY 파생 표 | Case 6 | 충족 |
| `(x.a + 1 = -1) is null` (JIRA 11-18) | 없음 | 부분 |
| 단순 `(case when b = 1 then 1 else 0 end) = 1` (JIRA 11-19, 보고자가 TC 로 요청) | 없음 | 부분 |

파일 검토: 답안이 케이스와 짝을 이루고, 머리 주석에 `;` 가 없다. 잘못 들어간 `.omc` 로그는 `78dcd002a` 에서 지워졌다. #4982 는 변경 파일이 없다.
판정: 시나리오 6/8. 빠진 두 꼴은 같은 원인의 가장 단순한 꼴이라 Case 로 더하기를 권한다(비차단).

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8603/tla/partition-cache-reset/`
- 속성: C1 safety(해제된 값 배열을 거쳐 읽지 않음, JIRA 11-18 원인) TLC 통과 / C2 equivalence(읽기는 늘 지금 파티션의 값 = 일반 테이블 결과, JIRA Expected Result) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음
- mutant: 5개 모두 위반 검출(merge-base 의 pred 건너뜀 2, 리셋 없음, 첫 파티션만 리셋, `cache_slot` 리셋 없음). 살아남은 mutant 없음.
- 경계: 열 3개(1개는 CASE 조건 안), attrinfo 2개, 호출 3회; scale 열 4개·호출 4회. 값 자체는 모델에 없고 어느 배열을 거쳐 읽었는지만 본다.
- trace validation: 수용 4건(CASE, `is null`, 상관 NOT EXISTS, IF+cast; 22~36 이벤트), 거부 3건. `f5e605f98` + TLATRACE, optdebug, CS 모드. 1·2번 파티션이 같은 배열 주소를 받은 run 도 수용된다(merge-base 가 우연히 맞던 꼴).
- 반례: 모델 오류 2건(리셋 도중의 불변식, spec 의 attrinfo 가 둘)을 고침. 남은 반례 없음.
- `RESULT: OK` (16 cfg, 2026-11-19)

## Runtime Verification

- CI (run 44228832016, head `f5e605f98`, `tc/pr-8603` `2fb0330df`): build debug·release, sql, medium, shell, sql_by_cci 통과.
- TC #4291 (`just ctp sql _36_guava/cbrd_28157`, `PR=8603`, CI optdebug 타볼): head(`libcubrid.so` `09eaf3ab`) OK 1/1, core 0. merge-base(`ca2119c2`) NOK, 첫 질의에서 `dbtype_function.i:162 db_get_int` assert 로 서버 core 1개.
- 리뷰 SQL(`TC_REF=develop` + adhoc, 같은 두 타볼, CS): head 는 단순 CASE 286, `is null` 60600, CASE 안 IN 부질의 100·59300, RLIKE 480·287520 로 일반 테이블과 같음, core 0. merge-base 는 29, 500997, 서버 종료(-21019) 뒤 -621·-677.
- trace 기록 run: 위 TLA+ 항목의 계측 빌드(`libcubrid.so` `c4cfebcc`).
