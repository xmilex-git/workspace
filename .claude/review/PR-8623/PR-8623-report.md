# PR #8623 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8623](https://github.com/CUBRID/cubrid/pull/8623)
**제목:** [CBRD-28120] Compute a compiled generic step over host variables and literals once per execution
**작성자:** soheejung-cs
**HEAD SHA:** `ab85c1240` (develop merge-base `5f5a345cf`)
**JIRA:** CBRD-28120 (Correct Error, Confirmed, CBRD-27215 회귀) / 연관: CBRD-28249, CBRD-28250 (후속)
**TC PR:** CUBRID/cubrid-testcases#4314 (빈 draft) / cubrid-testcases-private-ex#5003 (`tc/pr-8623` `9b19341d6`)
**리뷰 일시:** 2026-11-20
**리뷰 결정:** 엔진 PR #8623 Comment (greptile 스레드 답글) / private-ex #5003 Approve / #4314 리뷰 없음(빈 draft)

> **TL;DR** (작성자 확인 필요): 새 결함을 찾지 못했다. 상수·호스트 변수만 읽는 generic step 이 실행마다 한 번 계산되고, 재바인드·재실행·상관 부질의·병렬 스캔에서 결과가 리터럴과 같다. greptile 이 짚은 `pr_clone_value ()` 실패 무시(메모리 부족 때 슬롯이 NULL 인 채로 실행 내내 쓰임)에 작성자 답이 없다.

## Summary

- **변경 요약**: `expr_compile_generic ()` 이 인터프리터가 FETCH_ALL_CONST 로 캐시하는 경우에만 generic step 에 슬롯을 주고, `expr_k_generic ()` 이 실행의 첫 계산 값을 슬롯에 복제해 같은 실행의 이후 행에서 바로 돌아온다(+121 -49).
- **주요 이슈**: greptile 코멘트(Existing Comments 1)
- **확인 필요 사항**: 없음

---

## Findings

새 항목 없음. 차단 사유가 될 수 있는 것은 이미 달린 greptile 코멘트(Existing Comments 1)이고, 코드에서 확인했다: `pr_clone_value ()` 는 `setval` 의 반환을 버리고 항상 `NO_ERROR` 를 돌려준다. 그래서 문자열 복제가 메모리 부족으로 실패하면 슬롯은 NULL 이고 `once_exec` 가 기록되어, 그 실행의 나머지 행이 NULL 경계로 비교된다(`col >= NULL` 로 모든 행이 걸러짐). 같은 파일 밖의 `query_executor.c` 는 `type->setval (dst, src, true)` 의 반환을 검사하는 꼴을 쓴다.

## JIRA -> Engine PR

기준: JIRA Expected Result 가 재현 조건에서 성립하는가. `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected: 호스트 변수 LIKE 가 경계를 실행마다 한 번 계산(리터럴과 같은 시간대) | PR 미시 벤치(400,000행, 직렬 230.9 -> 63.6 ms, 리터럴 70.4 ms, 병렬 59.9 -> 16.8 ms). 리뷰 trace: 실행마다 `Once` 1건, 이후 행은 `Hit` | 충족 |
| 결과·오류 불변 | TC #5003 c2~c5(CS·SA), 리뷰 CS smoke(병렬 `parallel(4)`, 300,000행, 바인드 세 번 재실행): 리터럴과 같은 행 수 | 충족 |
| 남은 차이(중간 일치 `'%report%'`, 범위 비교의 배치 leaf, 커널 step 사이) | 후속 CBRD-28249·28250 으로 PR 본문에 명시 | 해당 없음(범위 밖) |

판정: 충족.

## TC PRs

기준: PR 본문의 확인 항목이 TC 에 있는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 경계 step 둘이 `(slot, once per execution)` | #5003 c1a | 통과 |
| `LIKE CONCAT (?, '%')` 의 CONCAT·경계 step | #5003 c1b | 통과 |
| 재바인드·재실행, ESCAPE, NULL -> 값 | #5003 c2·c3 | 통과 |
| 상관 부질의, COALESCE(행마다) | #5003 c4·c5 | 통과 |
| SA 모드 | #5003 c2~c5 SA | 통과 |
| 병렬 스캔 | TC 없음(2,000행 표). 리뷰 CS smoke 로 확인 | 해당 없음 |

#5003 은 판정 22개가 모두 `write_ok`/`write_nok` 로 끝나고, 서버 정지·DB 삭제까지 정리한다. merge-base 에서 표시 판정 2개만 NOK 인 것은 PR 본문과 같다(로그 표시가 수정의 증거라는 한계는 있다). #4314 는 변경 없는 draft 다. 판정: 승인 가능.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8623/tla/once-per-exec/`
- 속성: C1 equivalence(모든 행이 인터프리터 값과 같은 값을 읽음, PR Remarks) TLC 통과 / C2 safety(식별자가 있는 실행에서 once step 은 실행당 한 번만 계산, JIRA Expected, ghost 카운터) TLC 통과 / C3 safety(다른 행·실행이 남긴 skip 표시를 읽지 않음, PR Implementation) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음(OOM 결함 주입은 witness `witness-clone-oom` 으로 C1 위반을 보임 = greptile 코멘트, 런타임 미재현)
- mutant: 4개 모두 위반 검출(merge-base 행마다 계산, 행 피연산자도 once, 실행 비교 제거, hit 경로의 표시 미정리). 살아남은 mutant 없음.
- 경계: 실행 2 x 행 2(scale 3 x 3), 피연산자 고정·행, 캐시 연산자 여부, try step 여부, 실행 식별자 유무, NULL 왼쪽 피연산자의 실행.
- trace validation: 수용 5건(LIKE 세 번 실행 147, CONCAT NULL -> 값 212, ESCAPE, COALESCE, 상관 부질의), 거부 3건. `ab85c1240` + TLATRACE, optdebug, SA 모드.
- 반례: 없음
- `RESULT: OK` (17 cfg, 2026-11-20)

## Runtime Verification

- CI (run 44450955238, head `ab85c1240` optdebug·release): build, sql, medium, shell(`tc/pr-8623` `9b19341d6`, shard 26 `cbrd_28120.sh` 통과), sql_by_cci 통과.
- fail-before: merge-base `5f5a345cf` optdebug CI 타볼, `just ctp shell _06_issues/_26_2h/cbrd_28120`(PR=8623): NOK 2(c1a·c1b 표시 없음), OK 20.
- 리뷰 CS smoke(review-only SQL, CTP 컨테이너, head optdebug, 300,000행): `parallel(4)` 의 `LIKE ?` 를 `payreport%`·`payother1%`·`payreport%` 로 세 번, `LIKE CONCAT (?, '%')` 를 NULL·값·값으로, `note LIKE ?` 중간 일치: 300 / 111000 / 300, 0 / 111000 / 300, 600 으로 리터럴과 같음. trace 에 `parallel workers` 줄이 있다(값은 CTP 가 가림).
- trace 기록 run: 계측 빌드(`libcubridsa.so` `f6e6749678c2ba04`, id 편집 뒤 incr 재빌드).

## Existing Comments

| # | 코멘트 | 상태 |
|---|---|---|
| 1 | greptile (`expr_compile.c:1612`): `pr_clone_value ()` 가 복제 실패를 성공으로 돌려줘 `once_exec` 가 NULL 슬롯을 실행 내내 쓰게 함 | 작성자 답 없음. 코드로 확인(Findings), TLA+ witness 로 영향 확인, 런타임 미재현(결함 주입 없음) |
