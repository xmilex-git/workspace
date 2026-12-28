# PR #8904 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8904](https://github.com/CUBRID/cubrid/pull/8904)
**제목:** [CBRD-28237] A parallel scan of a partitioned table leaves the list file of an NL semi or anti join's derived table open past the query
**작성자:** shparkcubrid
**HEAD SHA:** `edb367ce8b` (develop merge-base `860ee29c7e`, 이후 develop에 같은 파일 변경 없음)
**JIRA:** CBRD-28237 (Correct Error, Develop, 첨부 없음) / 연관: CBRD-28416, CBRD-28502, CBRD-27808, CBRD-27735 (같은 assert, 다른 조건으로 JIRA에 명시)
**TC PR:** CUBRID/cubrid-testcases#4663 (`tc/pr-8904` `2136bb0fd4`) / cubrid-testcases-private-ex#5375 (변경 없는 draft)
**리뷰 일시:** 2026-12-03
**리뷰 결정:** 엔진 PR #8904 Approve (2026-12-03 게시, review 6164475182, gha-ci sql / shell / sql_by_cci 실행 중에 사용자 지시로 게시) / TC PR #4663 Approve (review 6164475424) / #5375 리뷰 없음

> **TL;DR** (Non-blocking): 수정은 맞고 결함이 없습니다. 끝난(S_ENDED) 안쪽 리스트 스캔을 되감는 대신 다시 시작해서, 리더가 다음 파티션으로 넘어가며 연 리스트 스캔을 다음 패스나 질의 끝 정리가 닫게 됩니다. fail-before / pass-after, JIRA 재현 질의, TLA+ 모델(trace validation 포함)이 모두 통과했습니다. gha-ci sql / shell / sql_by_cci는 리뷰 시점에 아직 실행 중입니다.

## Summary

- **변경 요약**: `qexec_reset_sa_inner_scan_block()`의 일반 분기에서 안쪽 스캔이 `S_ENDED`면 `scan_reset_scan_block()` 대신 `scan_start_scan()`을 호출 (9줄 추가)
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

검토 범위: 바뀐 함수 전체와 호출자 8곳(`qexec_next_scan_block_iterations` 2곳, `qexec_execute_scan_row_body`, `qexec_intprt_fnc`, `qexec_execute_sa_anti_survive`, `qexec_execute_nljoin_with_memoize`, `qexec_nl_batch_open_row`, `parallel_scan::task::row_body`). 그리고 `scan_start_scan` / `scan_end_scan` / `scan_reset_scan_block`의 `S_LIST_SCAN` 분기와 `qfile_close_scan`(`S_CLOSED`면 아무것도 하지 않음)을 읽었습니다.
- 코드에서 `curr_spec`을 그대로 둔 채 안쪽 스캔을 `S_ENDED`로 만드는 곳은 `parallel_scan::manager::next()`의 TARGET_LIST 종료뿐입니다. 다른 `scan_end_scan` 호출은 모두 `curr_spec`을 다음 spec이나 NULL로 옮깁니다. 그래서 새 분기는 다른 스캔 타입이나 직렬 경로의 동작을 바꾸지 않습니다.
- `scan_end_scan`은 해시 리스트 스캔의 해시 테이블을 지우지 않습니다(`scan_close_scan`에서 지움). 따라서 다시 시작한 스캔도 해시 테이블을 그대로 씁니다.
- 새 분기에 닿는 것은 파티션을 옮길 때의 블록 반복기 reset뿐입니다. 행마다 하는 reset과 워커 clone의 reset은 이 분기를 타지 않습니다(TLA+ dead expression과 trace 4건에서 leader / worker 행 reset이 모두 `rewind`). 따라서 코드 주석의 설명이 맞습니다.
- Sanity scan(주석의 file:line, 라이선스, include, magic number, 주석 처리된 코드): 해당 없음.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 재현 두 질의 모두 102, 질의 뒤 결과 리스트만 남음 | 로컬 CTP (`parallel_scan_page_threshold=8`): base debug는 병렬 질의에서 `m_qlist_count` assert로 종료(-21019), head debug는 102 / 102 | 충족 |
| design.md / 미정 항목 | 첨부 없음 (Correct Error, PR 본문에 원인과 수정 기술) | 해당 없음 |

연관 이슈 4건은 JIRA에 다른 조건으로 명시되어 있고, 이 PR이 해결하는 대상이 아닙니다. 판정: 충족.

## TC PRs

| 시나리오 (엔진 PR 검증 표) | 근거 | 판정 |
|---|---|---|
| EXISTS 해시 파티션 / NOT EXISTS / IN | #4663 case 1, 2, 3 | 통과 |
| 리스트 파티션 sum·count / GROUP BY 행 출력 / ORDER BY LIMIT | #4663 case 4, 5 | 통과 |
| 세미 조인 뒤 이어지는 조인 | #4663 case 6 | 통과 |
| 일부 파티션만 병렬 (범위 파티션 100 / 49900 / 100행) | #4663 case 7 | 통과 |
| 범위 파티션 전체 병렬, 파티션 프루닝(2개만), JIRA 원본 질의(문턱 8) | TC PR 본문·파일에 없음. 같은 블록 반복기 경로를 case 1, 7이 지남 | 미포함 (기록만) |

- 답지: 질의 결과만 있고 DOUBLE / FLOAT 출력이 없어 `.answer_cci`가 필요 없습니다. 헤더에 `;`는 없습니다.
- 헤더의 작은따옴표(`table's`)는 Greptile이 이미 지적했습니다. 로컬 head 실행에서 첫 `drop table`은 정상(0)으로 끝났습니다.
- PR 본문의 "develop NOK / 수정 OK" 주장은 로컬 실행과 일치합니다. 판정: #4663 승인 가능. #5375는 init 커밋뿐이므로 엔진 PR과 함께 닫으면 됩니다.

## TLA+ Verification

```
TLA+ 검증: 통과 — .claude/review/PR-8904/tla/inner-restart/
- 속성: C1 safety (질의 끝 리스트 카운트 0, JIRA Expected Result) TLC 통과, IndInv 귀납성 Apalache
        C2 safety (열린 lsid를 다시 열지 않음, 변경의 정합 조건) TLC 통과, Apalache
        C3 safety (직렬 파티션의 행이 열린 리스트를 읽음, PR 본문 "일부 파티션만 병렬") TLC 통과, Apalache
        TLAPS 요청 없음
- 결함: 없음
- mutant: 4개 모두 위반 검출 (merge-base 되감기 -> NoLeak, 상태 검사 제거 -> NoDoubleOpen,
          상태 미갱신 -> NoLeak, 끝난 스캔 방치 -> ReadOk) / 살아남은 mutant: 없음
- 경계: 파티션 3, 직렬 패스당 행 2 (scale 4 / 3), 병렬·직렬 배치 전 조합, per-outer-row 여부 둘 다,
        reset 오류 fault; IndInv 귀납성은 Apalache로 R 전 범위(P=3 고정)
- trace validation: 수용 4건 (EXISTS 혼합, EXISTS 전체 병렬, 일반 NL inner join, NOT EXISTS; 모두 leak=0),
        거부 1건 (재시작을 rewind로 바꾼 trace). 계측 빌드 edb367ce8b optdebug, libcubrid.so 3c791ab34a4e...
- 반례: 없음. 모델 수정 1건: per-outer-row가 아닌 inner는 파티션 이동 때 블록 반복기가 다시 연다는 것을
        plain trace로 확인하고 MovePlain에 반영 (develop에서 일반 NL join이 새지 않는 이유)
RESULT: OK (run .git_ignored_dir/scratch/tla/inner-restart-20261203-140925-1686398)
```

## Runtime Verification

| 실행 | 빌드 | 테스트케이스 | 결과 |
|---|---|---|---|
| CI | gha-ci run 47036931551 @ edb367ce8b | `tc/pr-8904` 2136bb0fd4 | build debug/release, medium 통과. sql / shell / sql_by_cci 실행 중 |
| TC fail-before | develop 860ee29c7e debug CI tarball | `tc/pr-8904` 2136bb0fd4, `_36_guava/cbrd_28237` | core: `query_executor.c:27839` `m_qlist_count` assert |
| TC pass-after | edb367ce8b debug CI tarball (libcubrid.so b24a5e47...) | 같음 | PASS (1/1) |
| JIRA 재현 + 추가 케이스 | 위 두 빌드, `parallel_scan_page_threshold=8` | review-only `_99_review_adhoc/r8904` | base: 직렬 102, 병렬 assert 종료 / head: 102, 102, outer SCAN에 `parallel workers` 줄 |
| 일반 NL inner / left outer join, NOT IN (t_mix 일부 병렬) | 위 두 빌드 | `_99_review_adhoc/r8904b` | base, head 모두 420 / 12525·420 / 12105, 직렬과 같음, base도 assert 없음 (이 경로는 원래 결함 없음) |
| trace 녹화 | edb367ce8b + 계측 optdebug, CS, parallelism=4 | TC 데이터 | 4개 질의 결과 420 / 501 / 420 / 12105, `Done leak=0` |

CTP 숫자 마스킹 때문에 `parallel workers: N`의 N 값은 결과 파일에 남지 않습니다. 병렬 경로를 탔다는 근거는 base의 assert와, trace에서 리더가 아닌 워커 스레드들이 질의마다 합계 12475번(m2 파티션의 v<25 행 수) reset한 기록입니다.
