# PR #9157 코드 리뷰 보고서 (r4, 증분: 병렬 trace 설명 수정)

**PR:** [CUBRID/cubrid#9157](https://github.com/CUBRID/cubrid/pull/9157)
**제목:** [CBRD-28837] Keep the outer scan parallel when a correlated derived table or subquery runs a hash join
**작성자:** HyunukLee
**HEAD SHA:** `b965baeaeeeb200722a6fa0de75d719bf4af0ea2` (r2, r3과 같음)
**JIRA:** CBRD-28837 (Correct Error, Analysis, 담당 hulee; jira-phase.sh: left as it is)
**TC PR:** CUBRID/cubrid-testcases#4977 (`tc/pr-9157` 5e71f06c08, r3과 같음, 본문만 수정) / CUBRID/cubrid-testcases-private-ex#5726 (변경 파일 없음, draft)
**리뷰 일시:** 2026-12-15
**리뷰 결정:** 게시 없음 (리뷰 세션 판단, P41). 엔진 r1 APPROVE 6294604431, TC #4977 APPROVE 6326664117 at 5e71f06c08 그대로.

> **TL;DR** (Non-blocking): beyondykk9 리뷰(6343499943, inline 4923527881)가 짚은 "병렬 trace 해시 통계는 직렬 쌍둥이와 숫자까지 같다"는 설명을 작성자가 PR 본문, TC PR 본문, JIRA 본문에서 "병렬은 워커 클론 중 가장 큰 값, 직렬은 마지막 실행 값, 숫자는 다를 수 있다"로 고쳤습니다. 세 문장 모두 `xasl_merge_hash_join_stats ()` 코드와 맞고, 코드와 TC 파일은 바뀌지 않았습니다. 새 지적은 없습니다.

## Summary

- **변경 요약**: 설명 글 세 곳만 수정. 엔진 head b965baeaee, TC head 5e71f06c08, private-ex ce09522ddf 모두 r3과 같음.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

- 확인한 것: 병렬 쪽은 `xasl_hash_join_stats_greater ()`가 (build rows, rtf keys, probe rows, spilled rows, rtf applied, rtf off) 순으로 큰 클론 하나를 고르고, 직렬 쪽은 실행마다 통계를 지우므로 마지막 실행 값이 남음. 두 값이 다른 실행일 수 있다는 새 설명이 코드와 같음.
- 작성자가 그대로 둔 주석(`xasl_iteration.cpp` 169-170행, "like the serial trace, show one run, and its build and probe together")은 "실행 한 번"만 말하고 직렬과 같은 숫자를 말하지 않으므로 지적하지 않음.
- 우리 r2 답글 4908797928의 "JIRA Q1~Q3 병렬 trace 가 `parallel(0)`과 값까지 같았다"는 Q1~Q3에 한정한 측정이고, 작성자도 Q1~Q3은 바깥 행마다 build/probe 양이 같아 숫자가 같다고 설명하므로 정정할 것 없음.

## JIRA -> Engine PR

엔진 head가 r2와 같아 r2 판정(충족)을 그대로 둠. JIRA 본문 125행의 trace 설명이 위 코드와 맞음.

## TC PRs

파일 변경 없음(5e71f06c08). 본문의 "부질의 안 해시 조인 통계는 ... 숫자는 다를 수 있습니다. 이 TC 의 Case 1·5 는 answer 안 직렬 쌍둥이 trace 와 글자 단위로 같습니다"는 CTP가 trace 숫자를 `?`로 가리므로 성립하고, r3에서 head `sql`/`sql_by_cci` 1/1 OK로 확인함. 판정: 통과(r3 APPROVE 유지).

## TLA+ Verification

엔진 head가 r2와 같아 r2 결과를 그대로 둠: `RESULT: OK` (30 PASS) - `.git_ignored_dir/scratch/tla/dptr-hashjoin-20261214-135435-2424046`, 모델 `.claude/review/PR-9157/tla/dptr-hashjoin/`.

## Runtime Verification

코드와 TC 파일이 바뀌지 않아 새로 돌린 것 없음. r3 증거(head optdebug `libcubrid.so` af516f63bd24bc8e, CTP `sql-20261214T080341Z-1090176` OK, `sql_by_cci-20261214T080343Z-1090717` OK, 리셋 제거 변형 NOK 3줄)를 그대로 인용. beyondykk9의 숫자 차이 예는 코드 읽기로 설명되는 설계상 동작이고 결과 값이나 CTP answer를 바꾸지 않아 따로 재현하지 않음.

## Existing Comments

- 4923527881 (beyondykk9, `xasl_iteration.cpp:169`): 작성자 답글 4923970041로 설명 수정 완료. 우리 쪽 답글 필요 없음.
