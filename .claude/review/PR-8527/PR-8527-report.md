# PR #8527 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8527](https://github.com/CUBRID/cubrid/pull/8527)
**제목:** [CBRD-28108] Concatenating a FLOAT or DOUBLE cast to CHAR writes past the result buffer and can crash the server
**작성자:** youngjinj
**HEAD SHA:** `eac51e65a` (develop merge-base `8e6c51784`)
**JIRA:** CBRD-28108 (Correct Error, Confirmed) / 연관: CBRD-24850 (11.3 회귀를 만든 group_concat 성능 개선), CBRD-27926 (`db_string_append ()`)
**TC PR:** CUBRID/cubrid-testcases#4194 (`tc/pr-8527` `1986863d2`) / cubrid-testcases-private-ex#4902 (draft, 변경 없음)
**리뷰 일시:** 2026-11-17
**리뷰 결정:** 엔진 PR #8527 Approve (본문만) / TC #4194 Approve / #4902 리뷰 없음(변경 없음) — 게시 2026-11-17 review 5939471092, #4194 5939471487

> **TL;DR** (Non-blocking): 결함을 찾지 못했다. TC `cbrd_28108` 은 merge-base optdebug 에서 Case 11 이 서버를 죽이고(`-21019`, core 1) head 에서 OK 이며, 계측 빌드의 실제 연결 27건에서 할당 바이트와 쓴 바이트가 모두 같았다.

## Summary

- **변경 요약**: FLOAT/DOUBLE -> CHAR(n) 변환이 `tp_make_char_conversion ()` 으로 n 까지 공백을 채우고, `qstr_concatenate ()` 가 고정 길이 피연산자에 빠진 공백의 바이트(`missing_pad_size`)를 할당에 더한다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준: JIRA Expected Result 가 Repro 조건에서 성립하고, JIRA "수정" 절의 두 변경과 성능 조건이 구현되었는가. `design.md`·`test.md` 첨부는 없고 본문이 수정 방향과 측정을 담고 있다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected: `cast(ca as char(10)) \|\| '\|'` = `'1.5       \|'` | 계측 head SA `'1.5       \|'`; TC Case 1 head OK, merge-base 는 DOUBLE·FLOAT 열이 `1.5 ` 로 잘려 NOK | 충족 |
| Expected: `char_length(cast(ca as char(24)) \|\| '\|')` = 25, 서버 유지 | 계측 head 25; TC Case 11(CHAR(100)) head 101, merge-base `-21019` + core | 충족 |
| 수정 1: FLOAT/DOUBLE 변환이 NUMERIC 처럼 공백을 채움, 넘침은 DOMAIN_OVERFLOW | 구현. `tp_ftoa_char`/`tp_dtoa_char` 삭제, 호출자 없음 | 충족 |
| 수정 2: `qstr_concatenate ()` 할당에 빠진 공백 바이트(EUC-KR 2바이트) | 구현. 호출자는 `db_string_concatenate ()` 하나 | 충족 |
| 성능: CBRD-24850 이 없앤 문자열 재계산을 되살리지 않음 | `missing_pad_size` 는 인자 글자 수로 계산, `intl_char_size ()` 추가 호출 없음 (TLA+ C4) | 충족 |

판정: 전 항목 충족.

## TC PRs

기준: PR 본문·JIRA 의 시나리오가 TC PR 에 있고, 바뀐 케이스마다 답지가 맞는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `\|\|`, `CONCAT`, `CONCAT_WS` 결과가 NUMERIC CAST 와 같음 | #4194 Case 1, 2 | 통과 |
| `rpad`·`repeat`·`reverse`·`replace`·`insert`·`substr` 가 공백까지 읽음 | #4194 Case 3, 4 | 통과 |
| 글자 수·바이트 수 n, EUC-KR 2바이트 공백 | #4194 Case 5, 6 | 통과 |
| 수정 전과 같아야 하는 경우(정밀도 = 길이, overflow -427, VARCHAR, CHAR 컬럼) | #4194 Case 7~10 | 통과 |
| CS 서버 종료 경로 | #4194 Case 11 (CHAR(100)) | 통과 |
| 공백이 덜 찬 CHAR 를 다른 생산자가 넘길 때의 할당 | #4194 본문이 "SQL 경로를 찾지 못함"이라 명시. TLA+ 모델(A1)로만 확인 | 통과(언급) |

`cbrd_28108.sql` 88줄, 헤더 주석에 `;` 없음(`; result = error` 는 evaluate 문자열 안), 답지는 head 에서 일치하고 merge-base 와는 36줄 다르다. sql_by_cci 도 `.answer` 로 통과한다. #4902 는 변경 파일이 없다.
판정: #4194 승인 가능. #4902 는 리뷰 없음.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8527/tla/concat-pad/`
- 속성: C1 equivalence(FLOAT/DOUBLE CAST = NUMERIC CAST, 넘침은 overflow, JIRA Expected·수정 1) TLC 통과 / C2 safety(쓴 바이트 <= 할당, 공백 덜 찬 피연산자·EUC-KR 포함, JIRA 수정 2) TLC 통과 / C3 safety(기록 크기 = 쓴 바이트, JIRA 수정 2 표) TLC 통과 / C4 safety(문자열 재계산 없음, JIRA 성능 절) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음
- mutant: 8개 모두 위반 검출(merge-base 2, 할당 수정 없음, 변환 수정 없음, 공백을 1바이트로 셈, 2바이트로 셈, overflow 검사 없음, 재계산). 살아남은 mutant 없음.
- 경계: 정밀도·글자 수 0..3, 공백 1·2바이트, 일반 글자 1·2바이트; scale 0..4. Apalache 는 MaxLen 3 에서 한 스텝. 절단(`QSTR_MAX_PRECISION`)은 `string_max_size_bytes` 검사가 먼저 막아 모델 밖.
- trace validation: 수용 1건(27 이벤트: CHAR(10)/(24)/(5)/(3), CONCAT, NUMERIC CAST, `charset euckr` 17바이트, CHAR(2) overflow, VARCHAR 갈래), 거부 4건. `eac51e65a` + TLATRACE, optdebug, SA.
- 반례: 없음
- `RESULT: OK` (20 cfg, 2026-11-17)

## Runtime Verification

- CI (run 43885070639 + rerun 43918363599, head `eac51e65a`, `tc/pr-8527` `1986863d2`): build debug·release, sql(rerun 540건 포함), medium, shell 통과. sql_by_cci NOK 7건은 다른 PR(44039774332)과 같은 7건.
- 로컬 `just ctp sql _13_issues/_26_2h/cases/cbrd_28108.sql`, `PR=8527`, CI optdebug 타볼: merge-base(`libcubrid.so` `e38dada5`) NOK, Case 11 `Error:-21019` 뒤 `-677`, core 1, 답지와 36줄 다름; head(`feea7172`) OK 1/1, core 0.
- 계측 head(`37a8b1fb`, SA): Repro 두 질의 `'1.5       |'`, 25; EUC-KR `octet_length` 18.

## Existing Comments

없음 (greptile 요약, `/run` 코멘트뿐)
