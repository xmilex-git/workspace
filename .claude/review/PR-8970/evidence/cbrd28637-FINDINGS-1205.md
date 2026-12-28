# CBRD-28637 — 2026-12-05 확인 (d28637)

빌드 (gha-ci develop debug 아카이브, ~/optdebug/CUBRID-develop-<sha>-gha):
- pre  = af18d95ce8 (#8782 직전 develop)
- m82  = 2c48c513d8 (#8782 머지)
- new  = 7c02f03bcb (최신 develop, #8887 81da1ce21e 포함)

SA (fast-sa, out/ out2/) 와 CS (fast-cs-csql, outcs/) 결과 같음.

| 질의 | pre | m82 | new |
|---|---|---|---|
| B3 (갈래 셋, union) | 0행 | 0행 | 0행 |
| B2 (갈래 둘, union) | 0행 | -181 | -181 |
| B1 (갈래 하나, union) | 0행 | -181 | -181 |
| B1 한 블록(union 없음) | 0행 | 0행 | 0행 (컴파일 때 WHERE 접힘, plan 없음) |
| Q7 SOME 왼쪽이 열(t.c0 >= some, union) | -181 | -181 | -181 |
| Q1 빈 외부 표 e, e.c0 >= some(부질의) | -181 | -181 | -181 |
| Q3 빈 외부 표, 스칼라 부질의 비교 | -181 | -181 | -181 |
| Q4 t.c1 < 0 and t.c0 >= some(...) | -181 | -181 | -181 |
| Q9 빈 표 e 의 select 목록 스칼라 부질의 | 0행 | -181 | -181 |
| Q2 빈 외부 표, IN | 0행 | 0행 | 0행 |
| Q8 B1 꼴에서 SOME 대신 스칼라 | 0행 | 0행 | 0행 (null >= (scalar) 접힘) |

plan (pre, p3):
- Q1/Q7: x >= SOME(subq) 가 FROM 의 파생 테이블 (select distinct min(t.c0) ...) av1861 과의 조인으로 재작성됨 -> 스캔 전에 aptr 로 실행 -> -181 (#8782 이전부터).
- B1: CASE 가 t.c0 = '' 대입으로 null 로 접혀 (null >= any (select distinct ...)) 가 남음 -> MIN 재작성 안 됨 -> 술어 안 부질의.
  데이터 필터 sargs: term[0] cast('' as varchar)<>cast('' as varchar) (dummy sarg, 항상 거짓, 준비 경로에선 ?:0) AND term[1] t.c0=?:0 AND term[2] SOME.
  pre: AND 가 term[0] 에서 끊겨 부질의 미실행. m82/new: qexec_execute_mainblock_internal 사전 계산 루프(query_executor.c:26733-26748 @7c02f03bcb)가 스캔 열기 전에 실행 -> cast('a' as bigint) -181.
- B3: do_prepare_select (execute_statement.c:16923) long_string_skipped (parse_tree_cl.c:17895, 256자) -> cannot_prepare -> 실행 때 값으로 다시 타입 검사, WHERE 가 0 <> 0 으로 접혀 부질의 없음. pre/new 같음(#8782 무관).

pre-#8782 사전 계산 루프(af18d95ce8 query_executor.c:26578)는 precomp_owner_regu 가 있는 스칼라 부질의만(CBRD-26931).
#8782 가 SOME/ALL/IN 테이블 부질의와 select 목록 스칼라 부질의로 넓힘.
