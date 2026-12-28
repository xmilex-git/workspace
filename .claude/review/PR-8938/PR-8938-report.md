# PR #8938 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8938](https://github.com/CUBRID/cubrid/pull/8938)
**제목:** [CBRD-28629] [Regression][domain-pin] An analytic function over a string + bound non-string value fails with the internal error -1383
**작성자:** xmilex-git
**HEAD SHA:** `3c2aeeb1c0321b64121a47aa0a5d604e24d4587f` (develop merge-base `eb4b7a676a39345d71c8f18ecfd7179520506b68`)
**JIRA:** CBRD-28629 (Correct Error, Analysis) / 연관: CBRD-27510 (Regress), CBRD-28134 (Relates, Fixed)
**TC PR:** CUBRID/cubrid-testcases#4714 (`tc/pr-8938` `3bb3a8d1c`, draft) / CUBRID/cubrid-testcases-private-ex#5444 (`tc/pr-8938` `168bb698a`, 빈 draft)
**리뷰 일시:** 2026-12-06
**리뷰 결정:** 미확정 (로컬 리뷰 전용, 게시 금지; 권고: 엔진 PR Blocking 1건 수정 후 재확인, TC PR #4714 TEMP 커밋 되돌린 뒤 Approve, #5444 close)

> **TL;DR** (Blocking): `pt_is_string_argument`가 선택 인자가 없는 오버로드의 `PT_TYPE_NONE`을 건너뛰지 않아 `LTRIM`/`RTRIM`/`TRIM`/`FROM_UNIXTIME`의 두 번째 인자가 문자열로 변환되지 않는다. TC PR #4714에는 머지 전 되돌려야 할 `cbrd_28239` TEMP 커밋이 남아 있다.

## Summary

- **변경 요약**: 문자열 열 + 비문자열 바인드(`t.s + ?`)에서 (1) 분석 함수 읽기 도메인(`pt_function_reader_domain`, `pt_extreme_operand_retyped`), (2) 문자열 함수/NVL 계열의 선언 문자열 변환(`pt_is_string_argument`, `pt_read_retyped_strings`, `pt_decide_node_domain`), (3) semi/anti join으로 풀린 IN 부질의의 WHERE 우선 평가(`pt_set_pred_order`)를 고친다.
- **주요 이슈**: `pt_is_string_argument`의 선택적 문자열 인자 누락(Blocking), TC PR #4714의 TEMP 커밋 잔존(Blocking), 상관 IN 부질의가 해시 키를 먼저 계산하는 경로에서 `pred_order`가 우회됨(Non-blocking).
- **확인 필요 사항**: 없음 (모두 코드와 CS optdebug 실행으로 확인함).

---

## Findings

### Blocking (must fix)

1. `src/parser/type_checking.c:6687-6699` (`pt_is_string_argument`) -- 이 함수는 모든 오버로드의 `arg_index` 자리가 문자열인지 검사할 때 `arg->val.type == PT_TYPE_NONE`(해당 자리가 없는 짧은 오버로드)을 건너뛰지 않고 `false`를 돌려준다. 그래서 `PT_LTRIM`, `PT_RTRIM`, `PT_TRIM`, `PT_FROM_UNIXTIME`의 2번째 인자가 `pt_read_retyped_strings`의 변환 대상에서 빠진다. CS optdebug HEAD(`3c2aeeb1c`)에서 `? = 1`을 묶으면 `ltrim('303', max(t.s + ?))`, `rtrim('303', max(t.s + ?))`, `trim(both max(t.s + ?) from '303')`은 `ERROR: Invalid data type.`(직접 `t.s + ?`는 `'03'`, `'30'`, `'0'`), `from_unixtime(0, max(t.s + ?))`는 `ERROR: Conversion error in timestamp format.`(직접 `t.s + ?`는 `'3'`)를 낸다. `arg->type == pt_arg_type::NORMAL && arg->val.type == PT_TYPE_NONE` 인 오버로드를 건너뛰고 문자열 인자를 받는 오버로드가 1개 이상인지 확인해야 한다.
```c
if (arg->type == pt_arg_type::NORMAL && arg->val.type == PT_TYPE_NONE)
  continue;
```

2. `CUBRID/cubrid-testcases#4714` (`3bb3a8d1c`, `sql/_13_issues/_26_2h/answers/cbrd_28239.answer`) -- `[TEMP, revert before merge]` 커밋이 무관한 `cbrd_28239.answer`를 수정한 채 남아 있다(`CUBRID/cubrid-testcases#4755` 미병합). 이 커밋을 되돌리지 않고 TC PR을 머지하면 `CBRD-28629` TC 변경에 타 이슈 정답이 섞인다.

### Non-blocking (should consider)

3. `src/optimizer/rewriter/query_rewrite_subquery.c:862-867` (`qo_rewrite_exists_semi_anti`) -- `pt_set_pred_order`로 부질의 WHERE에 부여한 `pred_order`(스캔 필터 안에서 평가 우선순위를 높이는 파스 트리 필드)는 `make_pred_from_bitset` 필터 목록에만 적용되고 해시 키 빌드에는 적용되지 않는다. 그래서 상관 WHERE가 있는 IN 부질의에서 옵티마이저가 합성 등식(`lhs = item`)을 해시 키로 쓰면, WHERE가 버리는 행에서도 `item`을 먼저 계산해 오류가 난다. CS optdebug HEAD(`3c2aeeb1c`)에서 다중 테이블 상관 IN(`select t2.id from t_str t2 where t2.id in (select 1 / (t.id - 1) from t_str t join t_str t3 on t.id = t3.id where t.id > t2.id)`)은 힌트 없는 기본 플랜(`EXPLAIN`: `nl-join (semi join)`, `SHOW TRACE`: `SCAN (hash temp(m))`)에서 `Attempt to divide by zero.`를 내고, 단일 테이블 상관 IN도 `/*+ USE_HASH */`에서 같은 오류를 낸다(기대: `id = 1`, develop에서도 동일 오류). `design.md`의 "여러 테이블 부질의(`qo_rewrite_inner_as_derived`)는 같은 WHERE 노드를 나누므로 상관 조건도 등식보다 먼저다" 문구와 PR 설명의 적용 범위를 비상관 WHERE 및 NL 스캔 필터로 좁히거나 해시 키 경로를 함께 막아야 한다.

4. `CUBRID/cubrid-testcases#4714` (`sql/_13_issues/_26_2h/cases/cbrd_28629.sql:15,193`) -- 주석 안에 세미콜론(`;`)이 2곳 들어 있다(15줄 헤더 주석 `drops; the`, 193줄 `--` 주석 `join; its`). 이번 gha-ci `sql`/`sql_by_cci`는 통과했으나 CTP 문장 분할 규칙상 헤더 주석의 `;`는 제거하는 편이 안전하다.

## JIRA -> Engine PR

CBRD-28629 기대 결과 및 첨부 `design.md` 대조(연관 `CBRD-27510` 회귀, `CBRD-28134`는 EXISTS/STR_TO_DATE의 -1383을 이미 수정한 별건):

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 기대 1: 분석 함수 7종 + BIT/정수/실수/날짜/컬렉션에서 -1383 없음, 0행/타입/행 오류/LAG 기본값 일치 | `pt_function_reader_domain` / `pt_extreme_operand_retyped` 구현; CI `cbrd_28629.sql` Case 1-11 및 메모리 체크 통과 | 충족 |
| 기대 2: 문자열 함수와 NVL/IFNULL/COALESCE/NVL2가 `t.s + ?` 직접 식과 같은 결과 | `pt_read_retyped_strings` / `pt_decide_node_domain` 구현; 1인자/필수 인자 통과, `LTRIM`/`RTRIM`/`TRIM`/`FROM_UNIXTIME` 2번째 인자 누락 | 부분 (Blocking 1) |
| 기대 3: IN/= ANY/NOT IN 부질의가 WHERE가 남긴 행에서만 select 목록 계산 | `pt_set_pred_order(..., 1)` 구현; 비상관 WHERE(NL/Hash)와 단일 테이블 상관 NL 통과, 상관 WHERE + 해시 빌드/해시 temp 미적용 | 부분 (Non-blocking 3) |
| 기대 4: TYPEOF/CAST/산술/GREATEST/LEAST/CASE/DECODE 및 기존 문장 불변 | Case 11 및 전체 `sql`/`sql_by_cci`/`medium`/`shell` CI 통과 | 충족 |
| `design.md` 변경 1-2: 분석 함수 읽기 도메인(`TP_DOMAIN_COLL_LEAVE`, 콜레이션 결정을 값에 맡긴 플래그) 및 `REGU_VARIABLE`(XASL 피연산자 노드) 변환 | 구현 일치; `pt_is_string_argument`에 `PT_TYPE_NONE` 처리 누락 | 부분 (Blocking 1) |
| `design.md` 변경 3: 다중 테이블 부질의(`qo_rewrite_inner_as_derived`) 상관 조건도 등식보다 먼저 | `SCAN (hash temp(m))` 경로에서 `Attempt to divide by zero.` 재현 | 부분 (Non-blocking 3) |
| `design.md` 미정 항목 | 미정 항목 없음 | 충족 |

판정: 부분 충족 (Blocking 1 수정 및 `design.md`/PR 설명 범위 정합화 필요).

## TC PRs

JIRA `test.md` 시나리오 T1-T9와 TC PR #4714 (`cbrd_28629.sql` Case 1-15) 대조:

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1 행 없는 분석 함수 + BIT/정수 바인드 | `test.md` T1, #4714 Case 1 | 통과 |
| T2 FIRST_VALUE + 정수/실수/날짜/문자열/BIT | `test.md` T2, #4714 Case 3 | 통과 |
| T3 LAG 기본값 `'x'` + 정수/문자열 | `test.md` T3, #4714 Case 5 | 통과 |
| T4 문자열 함수 + 집계 MAX | `test.md` T4, #4714 Case 12 (`q_str_agg`) | 통과 |
| T5 문자열 함수 + 분석 함수 | `test.md` T5, #4714 Case 12 (`q_str_win`) | 통과 |
| T6 NVL 계열 + 집계 MAX | `test.md` T6, #4714 Case 13 | 통과 |
| T7 파생 테이블 열 | `test.md` T7, #4714 Case 14 (`q_derived_str`) | 통과 |
| T8 빈 IN + BIT, WHERE가 버리는 행의 0으로 나누기 | `test.md` T8, #4714 Case 15 | 통과 |
| T9 대조: 집계 MAX 타입 | `test.md` T9, #4714 Case 11 | 통과 |

- `CUBRID/cubrid-testcases#4714`: `cbrd_28629.sql`과 `cbrd_28629.answer` 쌍 일치, DOUBLE 자릿수 차이를 `typeof` + `cast(... as varchar(40))`로 회피해 `test_sql`(optdebug)과 `test_sql_by_cci`(release) 모두 `.answer_cci` 없이 통과(run `47507050695`). 단 `[TEMP, revert before merge]` 커밋 `3bb3a8d1c`(`cbrd_28239.answer`) 제거가 필수(Blocking 2)이며 주석 `;` 2곳 정리 권장(Non-blocking 4). PR 본문 엔진 커밋 표기(`a5b758a1a`)는 스타일 커밋 `3c2aeeb1c` 이전 SHA다.
- `CUBRID/cubrid-testcases-private-ex#5444`: 변경 파일 없는 빈 draft PR(`168bb698a`). 엔진 PR 머지 시 병합 없이 close 대상.

판정: #4714 Blocking 2(TEMP 커밋 제거) 해소 후 Approve 가능 / #5444 변경 없음(close).

## TLA+ Verification

해당 없음 -- 변경 4개 파일(`src/optimizer/rewriter/query_rewrite_subquery.c`, `src/parser/parser.h`, `src/parser/type_checking.c`, `src/parser/xasl_generation.c`)이 모두 단일 스레드 클라이언트 컴파일/재작성/XASL(실행 계획) 생성 경로이며, 스레드/트랜잭션 공유 상태, 래치, 락, MVCC/vacuum, 병렬 워커, WAL/복구 경로에 닿지 않음(P39, ADR 0082).

## Runtime Verification

- **gha-ci (재사용)**: HEAD `3c2aeeb1c0321b64121a47aa0a5d604e24d4587f`, `tc/pr-8938` (`3bb3a8d1c` / `168bb698a`):
  - `build (debug)` / `build (release)` pass, `code-style` / `cppcheck` / `license` / `memory-monitor-check` / `pr-style` pass.
  - run `47347651626` (전체) -> `47496842610` (`shell` 15건 재실행 pass) -> `47507050695` (`sql` optdebug 2,017건 pass, `sql_by_cci` release 2,017건 pass, `medium` optdebug 975건 pass, `shell` optdebug pass). `cbrd_28629.sql`은 `sql` (`111ms ok`)과 `sql_by_cci` (shard 00 포함, `verdict: pass`, `failed.list` 비어 있음) 모두 통과.
- **develop drift (P1)**: `eb4b7a676..origin/develop(7ccb5bc86)` 사이 `src/parser/` 커밋 2건(`7c02f03bcb` `view_transform.c`, `8af5558c64` CAS statement cache)은 이 PR의 수정 경로와 겹치지 않음.
- **로컬 CS optdebug 차분 프로브 (신규 실행)**:
  - 빌드: HEAD `3c2aeeb1c` CI debug tarball (`libcubrid.so` sha256 `e46ead3f49a294ea...`) vs merge-base `eb4b7a676` CI debug tarball (`libcubrid.so` sha256 `b101bc0d68c91127...`), 각 독립 포트 CS 서버.
  - 선택 문자열 인자 프로브: HEAD에서 `ltrim`/`rtrim`/`trim` 2번째 인자 `Invalid data type.`, `from_unixtime` 2번째 인자 `Conversion error in timestamp format.` 확인(Blocking 1). `lpad`/`replace`/`instr`/`locate`/`position` 2-3번째 인자는 base에서 오류, HEAD에서 정상(`'333a'`, `'1x2'`/`'132'`, `2`) 확인.
  - 상관 IN 프로브: HEAD에서 다중 테이블 상관 IN 기본 플랜(`SHOW TRACE`: `SCAN (hash temp(m))`)과 단일 테이블 상관 IN `/*+ USE_HASH */` 모두 `Attempt to divide by zero.` 확인(Non-blocking 3). 비상관 IN(NL/Hash)과 단일 테이블 상관 IN(NL)은 `id = 1` 정상.
  - 회귀 배제 확인(P9): `COALESCE(MAX(t.s + ?), ?)` (`X'80', 0`)의 `pt_check_nvl_null_domain` assert와 `collation(concat(max(t.s + ?), 'x'))`의 `'utf8_bin'`은 merge-base `eb4b7a676`에서도 동일하게 발생하므로 pre-existing으로 제외.
- **로컬 CS optdebug 메모리 체크 (신규 실행)**: HEAD `3c2aeeb1c` optdebug 서버(`use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`)에서 `cbrd_28629.sql` 전체(208줄, 15개 케이스) 실행: `csql rc=0`, 예상 오류 14건 일치, 서버 정상 유지(assert/abort/크래시 없음).
