# PR #8630 2차 게시용 코멘트

## cubrid #8630 — event: COMMENT (head `42111a6b782f536ba6560adc32d4553d3ea3f683`, 상위 본문 없음)

### 답글: HyunukLee 4672875270 스레드 (`src/query/scan_manager.c:9928`, replies API)

정책 주석과 Remarks 는 꼬리가 batch 커버리지가 바뀔 때 바뀐다고 적는데, 이번 develop merge 에서는 커버리지가 아니라 재작성이 꼬리를 바꿨습니다. CBRD-28076(#8517)이 `cbrd_25447` 29번 쿼리의 `cola like ?` 를 `cola between ? ge_lt ?` 로 바꾸자, `eb_build_filter_interpreted ()` 가 OR 안의 RANGE 잎을 받지 않아 병렬 스캔 줄이 `batch pages: ?..? (row path: ?..?)` 에서 `batch skipped: interpreted data filter` 로 바뀌었습니다(run 45370178617, debug 빌드, sql·sql_by_cci 둘 다 NOK). 같은 run 의 `cbrd_27748` 은 develop 에서 새로 들어온 TC 라 꼬리 없이 NOK 입니다.
그래서 batch 를 건드리지 않는 옵티마이저 PR 과 trace 를 담은 새 TC 도 이 꼬리를 맞추게 됩니다. 주석과 Remarks 에 이 경우도 적어 두는 건 어떨까요?

### 인라인: `src/query/xasl.h:1186` (RIGHT)

NIT: 주석 두 줄이 이어 붙어 190자가 됐습니다. `(qexec_batch_gby_consume ()):` 뒤에서 끊는 건 어떨까요?

## cubrid-testcases #4323 — event: COMMENT (head `ea23795f1ebd4cd3caf06aa027aa54a3bf0a30ce`)

### 본문

develop merge 뒤 새 엔진 head(`42111a6b78`) CI 에서 sql·sql_by_cci 가 두 케이스로 NOK 입니다(run 45370178617). `sql/_36_guava/cbrd_27748` 은 develop 에서 새로 들어온 TC 라 150행 `SCAN (table: dba.tc_s)` 줄에 `(batch skipped: no vectorizable filter term)` 이 빠져 있습니다. 이 파일은 이 PR diff 밖이라 여기 적습니다.

### 인라인: `sql/_36_guava/cbrd_25447/answers/cbrd_25447.answer:1132` (RIGHT)

CBRD-28076 이 이 쿼리의 `like` 를 `between ... ge_lt` 로 바꾼 뒤 엔진은 batch 를 건너뛰고 `(batch skipped: interpreted data filter)` 를 찍습니다. `answer_cci` 의 같은 1132행도 같은 꼬리로 바꿔야 sql_by_cci 가 통과합니다.

## cubrid-testcases-private-ex #5012 — event: APPROVE (head `d49dc24be9f3dd5b068f0307bbf657aa8b884c99`, 본문 없음)
