# PR #8968 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid#8968](https://github.com/CUBRID/cubrid/pull/8968)
**제목:** [CBRD-28602] Parallel workers take the XASL their main thread executes, not one found again through the main thread's unpack info or the XASL_ID
**작성자:** soheejung-cs
**HEAD SHA:** `b98ecba26e` (develop merge-base `ce34603339`; r1 은 `4cdc9ff553`, merge-base `cad1c980b0`)
**JIRA:** CBRD-28602 / CBRD-28655 (r1 과 같음)
**TC PR:** CUBRID/cubrid-testcases#4746, CUBRID/cubrid-testcases-private-ex#5475 (변경 없는 draft, r1 과 같음)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** r1 Approve 6237444962 유지 (새 review 없음). r1 인라인 두 스레드에 답글 게시: 4838921662 (`xasl_cache.c:1451`, 측정), 4838921974 (`xasl_cache.c:329`, 확인).

> **TL;DR** (Non-blocking): r1 NIT 2건이 39549f351d 에 반영됐다. 새 head optdebug 빌드에서 캐시된 병렬 실행의 `cubrid plandump` Fix/Unfix 가 +8 / +8 로 짝이 맞는다. 새 발견 없음.

## Summary

- **변경 요약 (r1 -> r2)**: `xcache_clone_fixed_entry ()` 의 CAS 뒤에 `XCACHE_STAT_INC (thread_p, fix)` 2줄(주석 포함), `xcache_get_clone ()` 선언을 `xcache_entry_mark_deleted ()` 선언 위로 이동. 그 뒤 develop merge.
- **주요 이슈**: 없음.
- **확인 필요 사항**: r1 top-level 에서 부탁한 CBRD-28602 본문 원인 수정은 아직 안 됨(JIRA Updated 2026-12-07). 다시 묻지 않음.

---

## Findings

없음.

- range-diff: PR 자체 diff(merge-base..head)를 r1 과 비교하면 다른 줄은 위 두 변경과 그 문맥 이동뿐이다(비교 출력 6줄).
- develop merge 로 들어온 11 커밋(`cad1c980b0..ce34603339`)은 PR 이 바꾼 7개 파일, `src/query/parallel/`, `stx_map_stream_to_func_pred ()` 경로를 건드리지 않는다. partition.c 두 커밋(CBRD-28569, CBRD-28561)은 프루닝 판정만 바꾼다.
- `XCACHE_STAT_INC` 는 `xcache_own_stats (thread_p)` (스레드별 통계 칸)에 relaxed store 로 더한다. 워커의 `xcache_unfix ()` 가 이미 같은 방식으로 `unfix` 를 세므로 새 경합은 없다. fix/unfix 순서도 바뀌지 않는다.
- 선언 순서: 옮긴 두 선언이 정의 순서(1345, 1582)를 따른다. 블록의 나머지 순서 어긋남은 develop 부터 있던 것이다.

## JIRA -> Engine PR

r1 표와 같다(두 Expected Result 충족, 28602 본문 원인 서술 `부분`). r2 증분은 통계 카운터만 바꾸므로 판정이 바뀌지 않는다.

## TC PRs

r1 표와 같다. 두 TC PR 은 여전히 변경 없는 draft 다.

## TLA+ Verification

r1 결과(`.claude/review/PR-8968/tla/px-clone-source`, RESULT: OK)를 그대로 쓴다. r2 증분은 스레드별 통계 카운터 1줄과 선언 이동뿐이라 모델의 상태(fix count, 항목 수명, info 해제 순서)를 바꾸지 않는다. 재실행 없음.

## Runtime Verification

빌드: optdebug, head `b98ecba26e`, `~/optdebug/CUBRID-pr8968-r2`, libcubrid sha256 `dca0ac1f...`. CS 서버(포트 1700), `parallelism=4`, `parallel_scan_page_threshold=16`, `data_buffer_size=512M`. r1 과 같은 데이터(u 180000 행, t 60000 행, p 200 행 해시 분할 4개). 계측 없음.

| 실행 | 결과 |
|---|---|
| `SELECT COUNT(*) FROM u WHERE k = ? AND pad LIKE '%x%'` (bind 1), 캐시된 계획, 워커 4 (x4) | Lookups +4, Inserts 0, Fix +8, Unfix +8, 162000 |
| 같은 질의, `cubrid plandump -d` 직후 (항목 새로 넣음) | Lookups +6, Inserts +3, Fix +7, Unfix +10, 162000 |
| 같은 질의, DB 적재 뒤 첫 측정 (r1 `stats.sh` 모양, Inserts 미기록) | Lookups +5, Hits +3, Fix +7, Unfix +8, 162000 |
| 병렬 해시 조인 `q_hj.sql` (x2) | 2160000 / 55080000 / 1 / 36000, 워커 4 (r1 과 같음) |
| `ROWNUM` 병렬 스캔 + 분할 테이블 NL 조인 `q_prune.sql`, 캐시된 계획 (x2) | 240000 / 24120000, 워커 4 (r1 과 같음) |

- 항목을 새로 넣는 실행의 Fix 부족분은 Inserts 수와 같다. `xcache_insert ()` 가 새 항목을 `cache_flag = 1` 로 시작하면서 `fix` 를 세지 않는 develop 동작이다(`xasl_cache.c:2059`). r1 의 "develop Fix +7 / Unfix +8" 도 이 몫이 섞인 수치였다.
- 서버 로그 assert 없음, 실행 뒤 새 core 0개.

CI (run 48032193860, head `b98ecba26e`): 진행 중, 기다리지 않음(P40).

## Existing Comments

- 4838757971 (작성자, `xasl_cache.c:1451` 반영 답글): 위 측정으로 답글.
- 4838758320 (작성자, `xasl_cache.c:329` 반영 답글): 확인 답글.
