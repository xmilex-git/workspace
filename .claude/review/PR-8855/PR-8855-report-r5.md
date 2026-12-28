# PR #8855 코드 리뷰 보고서 (라운드 5, 증분 c151de6791)

**PR:** [CUBRID/cubrid#8855](https://github.com/CUBRID/cubrid/pull/8855)
**제목:** [CBRD-28449] Keep the comparison type and collation when an equality with a constant fixes a column or expression
**작성자:** HyunukLee
**HEAD SHA:** `c151de6791` (라운드 3/4 `1508a43ba2` + 1커밋, develop merge-base `03d0e4e6f7` 그대로)
**JIRA:** CBRD-28449 (본문에 Q9 추가), CBRD-28443 (Resolved, Duplicate of CBRD-28449)
**TC PR:** CUBRID/cubrid-testcases#4594 (`a7c331eb45`, 라운드 3 `558b313319` + 1커밋, Case 20~27) / cubrid-testcases-private-ex#5302 (draft, 변경 파일 0)
**리뷰 일시:** 2026-12-11
**계기:** 작성자 요청 7606331799 (승인 뒤 CBRD-28443 수정 추가, 한 번 더 봐 달라)
**리뷰 결정:** (grill 전)

> **TL;DR** (Non-blocking): `utf8_en_ci` 같은 ci 콜레이션 컬럼은 이제 다른 항에서 상수로 바뀌지 않고, JIRA Q9는 develop 0행에서 이 PR 1행(id 2)으로 맞게 나옵니다. 결과가 틀린 경우는 찾지 못했습니다. 다만 ci 콜레이션 CHAR 컬럼을 바인드와 비교하면 develop이 건너뛰던 ORDER BY 정렬을 다시 합니다. 결과는 같지만 본문 동작 변경 표의 "ORDER BY 생략 유지"와 맞지 않습니다.

## Summary

- **변경 요약**: `qo_attr_equality_fixes_value ()` 추가. 컬럼 콜레이션의 `allow_index_opt`(인덱스 최적화 허용 속성, ci 콜레이션은 거짓)가 거짓이면 `qo_can_substitute_compare_const ()` 가 치환을 거부하고, 기존 `eq_only` 경로(같은 타입 컬럼 등호에만 상수를 넣고 select list에 상수 표시)를 탐. 그 경로에서 CHAR 컬럼 = 바인드(`pad_domain != NULL`)는 축약하지 않음
- **주요 이슈**: 없음
- **확인 필요 사항**: 본문 표의 문자열 컬럼 행이 CHAR + 바인드의 정렬 유지를 적지 않음 (Non-blocking 1)

---

## Findings

### Non-blocking (should consider)
1. `src/optimizer/rewriter/query_rewrite_term.c:2801` — `pad_domain != NULL` 이면 등식을 축약하지 않으므로, select list의 상수 표시도 붙지 않음 -> ci CHAR 컬럼 = 바인드 + `ORDER BY` 그 컬럼에서 develop은 정렬을 건너뛰고(`iscan pk_t_ch_id (desc_index)`, `skip ORDER BY`) 이 PR은 `temp(order by)` 정렬을 함. 결과 3행은 두 빌드 같음. 본문 표 "문자열 컬럼 | 문자열 리터럴·바인드 | ... ORDER BY 생략 유지" 와 Remarks의 "ORDER BY 생략은 유지됩니다" 가 이 경우와 맞지 않음. 같은 본문의 Implementation 5번 셋째 항목이 "축약하지 않는다"고 적지만 정렬 유지는 적지 않음.
   ```c
   if (arg1->node_type != PT_NAME || is_prior || pad_domain != NULL)
     {
       continue;
     }
   ```

## JIRA -> Engine PR

라운드 3 표(`PR-8855-report-r3.md`)의 Q1~Q8 행은 그대로이고, 이번 라운드에는 아래 행만 추가함.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Q9 `sci = 'abc' and hex(sci) = hex('ABC')` 기대 1행 (id 2) | develop optdebug 0행, 이 PR optdebug 1행 `'ABC' 2` (SA 실측); TC Case 20 CI ok | 충족 |
| 설계: `allow_index_opt` 거짓이면 치환하지 않음, `eq_only` 경로 | `qo_attr_equality_fixes_value ()` + `qo_can_substitute_compare_const ()` 첫 검사 | 충족 |
| 설계: ORDER BY 생략, 같은 타입 컬럼 전파 유지 | VARCHAR ci 리터럴·바인드, CHAR ci 리터럴: develop과 같은 플랜. CHAR ci 바인드는 정렬함 (Non-blocking 1) | 부분 |
| 설계: CHAR 컬럼 = 사용자 바인드는 축약하지 않음 | `pad_domain != NULL` 조건 | 충족 |
| 설계: bin·cs 콜레이션은 지금처럼 치환 | utf8_bin CHAR 바인드 3문장 플랜·결과 develop과 같음; Case 26 | 충족 |

같은 결함의 연결 이슈: CBRD-28443(Duplicate, 이 PR이 해결).

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Q9 ci 컬럼 + 바이트 식 (hex, md5, ascii, IN, utf8_bin 부분 문자열) | #4594 Case 20, 21 | 충족 |
| ENUM ci, iso88591_en_ci, 바인드 | Case 22 | 충족 |
| 뷰, 상관 부질의, ON 절 / UPDATE | Case 23 / 24 | 충족 |
| ci 컬럼 ORDER BY 생략 유지 | Case 25 (trace) | 충족 |
| 같은 타입 ci 컬럼 전파, bin·cs 치환 유지 | Case 26 (queryplan) | 충족 |
| ci CHAR 컬럼 = 바인드 | Case 27 | 충족 |

- #4594 `a7c331eb45`: 케이스 +105줄, `.answer`·`.answer_cci` 각 +318줄. 헤더 주석에 `;` 없음.
- 실행: gha-ci 48559788013 (head `c151de6791` debug, tc `a7c331eb45`) sql에서 `cbrd_28449` ok, sql_by_cci 실패 0. develop merge-base에서는 Case 20 이후 44줄이 답안과 다름 (fail-before).
- #5302: 변경 파일 0, 리뷰 없음.

## TLA+ Verification

해당 없음. 증분은 `query_rewrite_term.c` 의 질의 재작성(컴파일 단계, 한 스레드)에서 콜레이션 속성을 읽는 검사 하나이고, 스레드 간 공유 상태를 건드리지 않음.

## Runtime Verification

빌드: gha-ci head `c151de6791` optdebug tarball (libcubrid sha256 `27a2318c…`), develop merge-base `03d0e4e6f7` optdebug tarball (`d314aeb9…`, 라운드 4와 같음). SA `csql -S`, 결과는 `.git_ignored_dir/scratch/pr8855/r5/sa/*.out`.

| SQL | develop | 이 PR |
|---|---|---|
| P1 `sci = 'abc' and hex(sci) = hex('ABC')` (JIRA Q9) | 0행 | 1행 (id 2) |
| P6 파생 테이블 `(... where sci = 'abc') d where hex(d.sci) = hex('ABC')` | 0행 | 1행 (id 2) |
| P2 bin 컬럼 `sb = 'abc' collate utf8_en_ci and hex(sb) = hex('ABC')` / P7 `sci = 'abc' collate utf8_bin and hex(sci) = hex('abc')` | 1행 / 1행 | 같음 |
| P4 `a.sci = 'abc' and a.sci = b.sb` (ci = bin 컬럼), P5 파생 테이블 판, P8 같은 콜레이션 조인 | 6행 (짝 `sci \|\| ''` 와 같음) | 같음 |
| ci CHAR(4) `c4 = ? order by c4, id desc` (`'abc'`) | 3행, `skip ORDER BY` | 3행, `temp(order by)` |
| utf8_bin CHAR `c4 = ? order by ...`, `c4 = ? and c4b = c4`, `c4 = ? and c8 = c4`; ci VARCHAR 리터럴·바인드, ci CHAR 리터럴 `order by` | 플랜·결과 | 같음 (차이 0줄) |

- CTP: 로컬 `just ctp sql _13_issues/_26_2h/cases/cbrd_28449.sql` (merge-base 빌드, tc/pr-8855 `a7c331eb45`, run `sql-20261211T014721Z-2939812`) NOK, 답안과 258줄 다름(Case 20 앞 214줄은 라운드 3과 같은 수치 부분, Case 20 이후 44줄). head는 gha-ci 48559788013에서 ok.
- gha-ci 48559788013의 sql NOK 97건 중 96건은 같은 시기 다른 PR(9105, run 48509635315)의 실패 157건 안에 있음(tc 브랜치에 CUBRIDQA-1704 답안 bfe6a0dcd 없음, 동기화 불일치). `cbrd_28239` 는 알려진 flake(TC #4755). shell `bug_bts_14565` 는 CBRD-28653. 판정 근거로 쓰지 않음(P40).
- 확인하지 않음: 로케일 라이브러리 콜레이션(`make_locale`)에서 `allow_index_opt` 가 참인데 서로 다른 바이트를 같다고 보는 경우.

## Existing Comments

- 작성자 답글 4872092417 (12-10): 바인드도 리터럴 규칙을 유지하고 본문 표에 다른 타입 바인드를 적음. 라운드 4 요청이 반영되어 더 답할 것 없음.
- 라운드 4 답글 4837447808 (`i = '1.5'` 문자열 비교 스펙, develop 동작): 작성자 답 없음. 이 PR 결함이 아니므로 다시 올리지 않음.
