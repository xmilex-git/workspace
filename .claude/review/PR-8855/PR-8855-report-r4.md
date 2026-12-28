# PR #8855 코드 리뷰 보고서 (라운드 4, 스레드 응답)

**PR:** [CUBRID/cubrid#8855](https://github.com/CUBRID/cubrid/pull/8855)
**제목:** [CBRD-28449] Keep the comparison type when an equality with a constant fixes a numeric column or expression
**작성자:** HyunukLee
**HEAD SHA:** `1508a43ba2` (라운드 3과 같음, develop merge-base `03d0e4e6f7`)
**JIRA:** CBRD-28449 (변경 없음, 이번 라운드에서 쓰지 않음)
**TC PR:** CUBRID/cubrid-testcases#4594 (`558b313319`, 라운드 3 Approve 그대로) / cubrid-testcases-private-ex#5302 (draft `0677d5fcfa`, 변경 파일 0)
**리뷰 일시:** 2026-12-08
**계기:** 작성자 답글 4837166188 (12-08, 라운드 3 인라인 4820576645 에 대한 답). 본문 동작 변경 표에 정수 열 행 추가.
**리뷰 결정:** 엔진 Approve 6215270422 유지(새 review event 없음). 스레드 4820576645 에 답글 2건 게시 2026-12-08: 4837447488 (확인 결과 + 바인드 overflow 변경 재고 요청, 요구 아님), 4837447808 (develop 에도 있는 `i = '1.5'` -> id 2 동작의 스펙 결정 요청, 이 PR 결함 아님). 사용자 결정 12-08: Q1 Blocking 아님, Q3 새 CBRD 이슈 없음

> **TL;DR** (Non-blocking): 작성자 설명이 실측과 맞습니다. 정수 열 산술을 열 타입으로 계산하는 것은 쓴 그대로의 의미이고, develop 에서 행이 나오던 것은 다른 타입 상수를 그대로 넣은 부작용입니다. 같은 부작용이 develop 에서 정수 나눗셈을 틀리게 하고(0행), 바인드에서는 결과가 Java 바인드 타입에 따라 갈립니다(`setInt` 는 develop 에서도 overflow 에러). 이 PR 은 바인드 타입과 상관없이 열 타입 하나로 정합니다.

## Summary

- **변경 요약**: 코드 변경 없음. PR 본문 표에 "정수 컬럼 = 값은 같고 타입이 다른 리터럴" 행 추가
- **주요 이슈**: 없음. 라운드 3 Non-blocking 1(표에 적기)은 반영됨. 정수 리터럴 치환 제안은 철회
- **확인 필요 사항**: 표의 그 행이 리터럴만 적고 바인드(JDBC, csql `EXECUTE USING`, PL/CSQL 변수)는 적지 않음

---

## Findings

### Non-blocking (should consider)
- PR 본문 동작 변경 표의 정수 컬럼 행 — 리터럴(`i = 2000000000.0`)만 적혀 있음. 다른 타입 바인드도 같은 변경을 받음: JDBC `i = ? and i * i > 0` 에 2000000000 을 `setBigDecimal`·`setDouble`·`setString` 으로 넣으면 develop 1행, 이 PR overflow 에러. 표에 바인드를 함께 적으면 JDBC 사용자가 찾을 수 있음.

## JIRA -> Engine PR

라운드 3 표 그대로(`PR-8855-report-r3.md`). 헤드가 바뀌지 않음.

## TC PRs

라운드 3 표 그대로. #4594 헤드 `558b313319` 변경 없음, #5302 변경 파일 0.

## TLA+ Verification

해당 없음. 변경은 `query_rewrite_term.c` 의 질의 재작성(컴파일 단계, 한 스레드)뿐이고 스레드 간 공유 상태를 건드리지 않음(라운드 3과 같음).

## Runtime Verification

빌드: gha-ci 47735179755 head `1508a43ba2` optdebug (libcubrid sha256 `42265b66…`), develop merge-base `03d0e4e6f7` optdebug (gha-ci 47721987940, `d314aeb9…`). 데이터 `ta(id int, i int)` = (3, 2000000000), (35, 35); `tb(b bigint)` = 4000000000000000000; `ts(s smallint)` = 20000; `te` 빈 테이블. SA(`csql -S`), CS + 브로커(JDBC, PL/CSQL). 결과 `.git_ignored_dir/scratch/pr8855/r4/*.out`.

| SQL (bind) | develop | 이 PR |
|---|---|---|
| `i = 2000000000.0 and i * i > 0` | 1행 | overflow |
| `i + 0 = 2000000000.0 and i * i > 0` / `i = cast(2000000000 as int) and i * i > 0` / `select i * i` | overflow | overflow |
| `b = 4000000000000000000.0 and b * 3 > 0`, `s = 20000.0 and s * s > 0` | 1행 | overflow |
| `i = 2000000000.0 and i / 3 = 666666666` | 0행 (틀림) | 1행 |
| `i = 35.0 and i / 10 = 3` | 0행 (틀림) | 1행 |
| 빈 `te`: `b = 4000000000000000000 and b * 3 > 0`, `i = 2000000000 and i * i * i > 0` | 컴파일 에러 bigint | 같음 |
| 빈 `te`: `b = 4000000000000000000.0 and b * 3 > 0` | 0행 | 0행 |
| JDBC `i = ? and i * i > 0` (2000000000): BigDecimal / Double / String | 1행 | overflow |
| 같은 문장 `setInt` | overflow | overflow |
| 같은 문장 `setLong` | 1행 | 1행 |
| JDBC `i + 0 = ? and i * i > 0` (BigDecimal) | overflow | overflow |
| JDBC `i = ? and i / 3 = 666666666`: BigDecimal / Double / String | 0행 (틀림) | 1행 |
| JDBC `i = ? and i / 10 = 3` (35): BigDecimal / Double / String | 0행 (틀림) | 1행 |
| 같은 두 문장 `setInt` | 1행 | 1행 |
| csql `EXECUTE USING` 2000000000.0 / 2000000000e0 / '2000000000' (곱셈) | 1행 | overflow |
| PL/CSQL `i = v and i * i > 0`: NUMERIC v / INT v | 1행 / overflow | overflow / overflow |
| PL/CSQL `i = v and i / 10 = 3` (35): NUMERIC v / VARCHAR v | 0행 / 0행 | 1행 / 1행 |

- 작성자 주장 6개(`i / 3` develop 0행·PR 1행, `i + 0`·CAST·select list 두 빌드 에러, 빈 테이블 bigint 컴파일 에러, `.0` 꼴 두 빌드 0행) 모두 재현.
- 정수 리터럴 치환 제안: 같은 타입 리터럴로 쓴 문장이 빈 테이블에서 컴파일 에러이므로, `b = 4000000000000000000.0 and b * 3 > 0`(develop 0행)에 정수 리터럴을 넣으면 같은 트리가 되어 에러로 바뀜. 바인드에는 적용되지도 않음. 철회.
- `setLong`·INT 리터럴(`i = 2000000000`)이 1행인 것은 정수 계열 치환과 컴파일 때 BIGINT 접기에서 오는 develop 동작으로, 이 PR 이 바꾸지 않음(pre-existing, 게시 안 함).

### 비정수 상수 (사용자 질문 12-08: 1.5 를 열 타입으로 바꿔 행을 잃거나 더하나)

코드: 상수를 열 타입으로 바꾸는 곳은 `qo_reduce_equality_terms ()` 의 `qo_cast_compare_const ()` 하나. `col = K`(또는 `col in (K)`) 가 있을 때 *다른* 항의 `col` 자리에 `cast(K as <열 타입>)` 을 넣고, 등식 `col = K` 자체는 그대로 다시 붙임(`*orgp = parser_append_node (accumulator, *orgp)`). 범위 술어만 있는 문장(`i > 1.5`)과 그 key range 는 건드리지 않음. 1.5 는 `qo_can_cast_compare_const ()` (`tp_value_coerce` = DOMAIN_COMPATIBLE) 를 통과해 반올림된 2 로 들어감. 이 값은 남은 등식 `i = 1.5`(NUMERIC/DOUBLE 로 비교, 어떤 INT 와도 같지 않음)를 통과한 행에서만 쓰이므로 행을 더하지도 빼지도 않음.

t(i int, idx_i) = 1, 2; u 같음. 결과 줄 diff: csql 리터럴 probe3 0줄, probe4 0줄, JDBC 45 케이스(setDouble·setBigDecimal·setString × 1.5/2.0) 0줄.

| SQL | 기대 | develop 행 / key range | 이 PR 행 / key range |
|---|---|---|---|
| `i = 1.5` | 0 | 0 / `i= ?:0` | 0 / 같음 |
| `i = 1.5 and i * 1 > 0` | 0 | 0 / `i= ?:0` | 0 / 같음 |
| `i > 1.5`, `i < 1.5`, `i <= 1.5` | 2 / 1 / 1 | 맞음 / `i> ?:0` 등 | 같음 |
| `i >= 1.5 and i / 1 = 2` | 2 | 2 / `i>= ?:0`, filter `i/1=2` | 같음 |
| `i = 1.5 and i < 2` | 0 | 0 / `i= ?:0` | 0 / 스캔 없음(`cast(1.5 as int) < 2` = 거짓으로 접힘) |
| `i = 1.5 and i / 1 = 2` | 0 | 0 / 스캔 없음(`1.5/1=2` 접힘) | 0 / `i= ?:0` |
| `t.i = 1.5 and u.i > t.i` | 0 | 0 / 안쪽 `u.i> ?:0` | 0 / 안쪽 `u.i>(cast(?:0 as integer))` |
| `t.i = 2.0 and u.i < t.i` | (2,1) | 맞음 / 안쪽 `u.i< ?:0` | 맞음 / 안쪽 `u.i<(cast(?:0 as integer))` |
| 파생 `(select i from u where i = 1.5) dt`, `t.i > dt.i` | 0 | 0 / 안쪽 `t.i> ?:0` | 0 / 안쪽 `t.i>(cast(?:0 as integer))` |
| JDBC `i = ?` setDouble/setBigDecimal 1.5 | 0 | 0 | 0 |
| JDBC `i = ? and i / 1 = 2` setDouble 1.5 (`/*+ recompile */`) | 0 | 0 / 스캔 없음 | 0 / term `i=1.5e0` + sarg `cast(1.5 as integer)/1=2` |

pre-existing (게시 안 함): `i = '1.5'` 리터럴과 JDBC `i = ?` setString("1.5") 는 두 빌드 모두 2 를 돌려줌(JDBC plan term `[dba.t].i=2`). 매뉴얼(`en/sql/datatype.rst` Comparison Operation)은 수치 vs 문자열 비교에서 문자열을 DOUBLE 로 바꾼다고 하므로 develop 결함. `i > '1.5'` 는 맞음. 이 PR 은 바꾸지 않음.

## Existing Comments

- 4837166188 (HyunukLee, 4820576645 에 대한 답): 답글 초안은 `PR-8855-comments-r4.md`.
