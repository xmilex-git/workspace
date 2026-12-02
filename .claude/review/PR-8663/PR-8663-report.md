# PR #8663 코드 리뷰 보고서 (spill 방식 중심)

**PR:** [CUBRID/cubrid#8663](https://github.com/CUBRID/cubrid/pull/8663)
**제목:** [CBRD-28181] Fold a hash GROUP BY's evicted groups by partition instead of sorting them, skip the group sort where its order cannot reach the result, and count a sort GROUP BY's DISTINCT values in memory
**작성자:** shparkcubrid
**HEAD SHA:** `1d41976a2f` (develop merge-base `030b650ff7`)
**JIRA:** CBRD-28181 (Improve Function/Performance, Develop) / 연관: CBRD-28183
**TC PR:** CUBRID/cubrid-testcases#4359 (`tc/pr-8663` `e34eebaac`) / CUBRID/cubrid-testcases-private-ex#5053 (`8d3807cb2`)
**리뷰 일시:** 2026-11-23
**리뷰 범위:** 사용자 요청에 따라 넘침(spill) 방식만 깊게 봄. g_order_free, COUNT(DISTINCT) 메모리 경로, 병렬 merge collapse는 CI와 기존 리뷰(beyondykk9 Approve, greptile P1 2건 반영 확인)에 기댐.
**리뷰 결정:** 엔진 PR COMMENT (top-level 하나, inline 없음; TLA+ 미완이라 Approve 안 함). 2026-11-23 사용자 결정: #8627/PG식 재구현 요청은 하지 않음 -- PG식 프로토타입이 키 순서 +93%, 거의 고유 +11%였고, 파티션 수를 정할 그룹 추정이 서버에 없으며 조인이 끼면 옵티마이저 추정이 부정확함. Findings 1~6은 게시하지 않고 측정 결과만 top-level로 전달. TC PR은 리뷰 이벤트 없음.

> **TL;DR** (작성자 확인 필요): PR의 넘침 처리는 develop의 LRU 퇴출(그룹 하나씩 내보내기)을 그대로 두고, 퇴출분만 64개 파티션 목록에 나눠 씁니다. 그래서 develop의 고유 비율 포기가 걸리지 않는 좁은 구간(측정 7개 형태 중 1만 그룹 1개, -29.5%)에서만 켜집니다. 포기를 끄고 같은 방식을 쓰면 키가 섞인 형태에서 develop보다 40~70% 나빠졌습니다(LRU 반복 생성/퇴출). 그 형태들은 메모리 하한보다 25~42% 위에 남아 있습니다. JIRA S1이 정한 파티션 단위 넘침을 #8627의 비트맵 spill 형태(첫 넘침에 한 번 전환, 파티션 수를 그때 고정, 메모리 배치에서 연속 같은 키를 합친 뒤 temp 파일 하나의 파티션별 페이지 체인에 기록, 직렬은 워커 하나)로 구현하라고 요청할지가 핵심 결정입니다.

## Summary

- **변경 요약**: 해시 GROUP BY 퇴출분을 조건부로 키 해시 파티션에 쓰고 파티션별로 접음, 그룹 순서가 결과에 남지 않는 블록 표시(g_order_free), 정렬 GROUP BY의 COUNT(DISTINCT)를 64개까지 메모리에서 셈.
- **주요 이슈**: JIRA S1(파티션 단위 넘침, LRU/포기 미사용)과 다른 구조. 이 구조는 넘침 처리의 일반 경로가 될 수 없음(측정).
- **확인 필요 사항**: 설계를 바꾼 근거(Q18 원본 행 재기록 2배)가 #8627의 배치 합치기로 사라지는지, 병렬 워커 테이블과 고유 키 포기를 어떻게 할지.

---

## Findings

### Non-blocking (should consider)

1. **LRU 퇴출에 파티션을 붙인 구조는 develop의 포기 검사에 기대야만 이득** (`query_executor.c` `qexec_hash_gby_agg_tuple`, `qexec_gby_spill_check`)
   - 해시 테이블은 예산을 넘으면 가장 오래 안 쓴 그룹을 하나 내보내고, 그 키의 다음 행이 오면 그룹을 새로 만든다. 키가 섞이면 같은 키가 수십 번 만들어졌다가 나간다.
   - 측정(아래 Runtime 표): 1.7만 그룹 300만 행에서 그룹 168만 1,497번 생성, 퇴출 162만 9,976건이 부분 집계로 파티션에 기록됨. 포기를 끄면 develop 대비 1.7만 +40%, 4만 +70%, 20만 +63%, 75만(흩어진 4행) +47%.
   - PR이 이 형태들에서 develop과 같은 것은 `qexec_hash_gby_selectivity_abandons`가 4,000행 시점(그룹/행 0.89 > 컷오프 0.888)에 해싱을 포기하기 때문이다. 이 포기는 넘침 방식과 무관하게 300만 행 전부를 목록에 쓴다. 메모리 128M/포기 끔 하한과의 차이는 1.7만 37%, 4만 36%, 20만 42%, 75만(흩어짐) 25%.
   - JIRA S1은 "이 경로에서는 LRU 내보내기, 예산 초과 포기, 고유 비율 포기를 쓰지 않는다"였다. 이 구간이 JIRA가 노린 이득인데 PR 구조로는 가져올 수 없다.
2. **작성자가 S1을 버린 근거는 #8627 형태에서는 성립하지 않음**
   - 작성자 근거: "넘친 파티션의 이후 행을 원본 그대로 쓰면 Q18처럼 키 순서 입력에서 600만 행을 다시 써 2배 느림".
   - #8627은 넘친 기록을 바로 쓰지 않는다. 워커의 메모리 배치(`SCAN_BITMAP_BATCH` 4,096개, 64 KB)에 모으고, 직전 기록과 같은 키면 합친다(`scan_manager.h:1092` `wr.batch.back ().page == page && ... word == word` -> `bits |=`). GROUP BY로 옮기면 직전 항목과 같은 키의 행은 그 부분 집계에 더해지므로, 키 순서 입력은 그룹당 한 항목만 쓴다. develop LRU가 쓰는 양과 같다.
   - 측정: 완전히 키 순서인 75만 그룹(키 변화 749,999번)은 develop 10.37G, PR 10.34G, 메모리 하한 10.21G로 차이 1.5%. 키 순서 입력은 넘침 방식으로 얻거나 잃을 것이 없다.
3. **파티션 수 64 고정은 파티션마다 QFILE 목록을 여는 저장 형태 때문** (`QEXEC_GBY_SPILL_PARTS`, `qexec_gby_spill_open`)
   - 파티션당 목록 2개(행, 부분 집계)가 각자 마지막 페이지를 잡는다. 작성자 측정에서 128~512개가 7~10% 느렸던 이유다.
   - #8627 MAP E31: 배치가 차면 counting pass 한 번으로 파티션별로 나눠, 워커당 temp 파일 하나의 파티션별 페이지 체인 끝에 붙인다. 잡는 페이지가 파티션 수와 무관하다. 파티션 수는 E30처럼 첫 넘침 때 크기 추정으로 한 번 정한다.
   - 64 고정의 비용: 20만 그룹에서 64개 파티션이 모두 2단 분할되어 300만 항목을 한 번 더 썼다(`split2_entries=3000000`, develop의 merge 경로도 동일).
4. **병렬 스캔 워커의 테이블은 파티션 넘침이 없음** (`qexec_gby_spill_init` 호출처는 `qexec_execute_mainblock_internal` 하나, 워커는 `px_scan_result_handler.cpp:1047` -> `qexec_hash_gby_agg_tuple_public`)
   - 병렬 기본값에서 큰 테이블은 워커 테이블이 공용 목록에 퇴출하고 px merge가 다시 나눈다. #8627은 직렬 스캔을 워커 하나로 보고 같은 표, temp 체인, 파티션을 쓴다(MAP E34). 같은 구조면 워커별 체인을 파티션 단위로 읽어 px merge의 재분할이 필요 없다.

### Questions for the author

5. 활성화 전 퇴출분(1만 그룹 2만 2,528건, 20만 그룹/포기 끔 57만 2,416건)을 공용 목록에 썼다가 merge에서 읽고 해시를 다시 붙여 다시 쓰는 단계(`qexec_gby_spill_hash_partials`)와 입력 끝의 테이블 전체 덤프(`qexec_gby_spill_table`, 7,489그룹)는 #8627 형태(첫 넘침에 바로 전환, 메모리 파티션은 끝에 그대로 출력)에서는 생기지 않습니다. 활성화를 퇴출 1024번마다 다시 판정하는 대신 첫 넘침에 한 번 정하면 어떤 경우가 깨지나요?
6. 거의 고유한 키(130만 그룹)는 메모리 해시(30.9G)가 정렬(23.95G)보다 느렸습니다. #8627 형태로 가도 이 출구는 필요해 보이는데, 2,000행마다 다시 보는 검사가 아니라 첫 넘침의 키 스케치로 한 번 정하는 쪽은 어떨까요?

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC: Q18 서브쿼리 `sort: false` | 접힘 없음(그룹당 1번 퇴출) -> develop 경로, 작성자 코멘트에서 미충족 명시 | 미충족 |
| AC: Q16/Q18 명령어 develop보다 적음 | Q16 -9.7%(정렬 GROUP BY 유지), Q18 0.0% / +0.3% | 부분 |
| AC: 1만/20만/150만 그룹/고유 키 무회귀 | 본 측정 7개 형태 +0.2% 이내, 1만 -29.5% | 충족 |
| S1 파티션 단위 넘침(LRU/포기 미사용) | LRU 유지 + 조건부 파티션 기록, 근거 제시(Q18 2배) | 부분 (Finding 1, 2) |
| S1 미정: n_parts | 64 고정 | 부분 (Finding 3) |
| S1 미정: 환경 변수 게이트 기본 OFF | 게이트 없음, 기본 ON | 부분 (작성자 확인) |
| S2 g_order_free | 구현, CAST 예외 추가 | 충족 |
| S3 COUNT(DISTINCT) 2단 재작성 | 측정 후 제외(Q16 +36%), 메모리 64개 경로로 대체 | 부분 (근거 있음) |

판정: 부분. 설계 이탈은 모두 근거가 적혀 있으나, 그 근거 중 Q18은 #8627 형태로는 해당하지 않는다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 넘친 해시 GROUP BY = 정렬 GROUP BY 결과 | private-ex `shell/_40_guava/cbrd_28181`(32K), CI test_shell 통과 | 충족 |
| 순서 무관 블록 `sort: false` | 같은 shell TC trace grep, sql `_36_guava/cbrd_28181` | 충족 |
| CAST 키 ORDER BY 동순위 | sql Case 13 | 충족 |
| COUNT(DISTINCT) 재작성 | 재작성 제외로 해당 없음 | 해당 없음 |

TC 파일 내용(헤더 `;`, answer 짝)은 이번 범위에서 읽지 않음. 판정: CI 통과 근거로 충족, 파일 검토 미완.

## TLA+ Verification

판정: 미완. 이번 요청이 spill 방식 비교라 Step 3d를 돌리지 않았다. 모델 후보: 활성화 전/후 퇴출이 한 키의 항목을 공용 목록과 파티션에 나눠 둘 때 merge가 모두 한 그룹으로 접는지(정확성), 해싱 포기 시 파티션 되돌리기(`qexec_gby_spill_unload`).

## Runtime Verification

- CI(gha-ci run 45098571573, head `1d41976a2f`): build debug/release, test_sql, test_medium, test_shell, test_sql_by_cci 모두 pass.
- 로컬 측정: release, SA(`csql -S`, 직렬), `max_agg_hash_size=2M`, 300만 행 `(k int, v int)`, `select count(*), sum(c), sum(s) from (select k, count(*) c, sum(v) s from T group by k) x`, `perf stat -e instructions:u`(csql 전체에서 `select 1` 실행분을 뺀 값, 반복 2~3회 편차 0.2% 이하). develop = merge-base `030b650ff7` release. PR = head + 리뷰 전용 카운터(`GBY_SPILL_STATS`)와 포기 끄기 스위치(`GBY_NO_ABANDON`), libcubrid `d09369b1`(카운터 + 스위치 빌드; 카운터만 넣은 첫 빌드 `dc80b864`로 develop A/B), develop libcubrid `8072ed05`. 하한 = PR, 128M, 포기 끔(메모리 안에서 끝남). 결과 행은 모든 실행에서 develop과 같음(9개 질의, 차이 0줄).

| 키 분포 (그룹 수) | develop | PR | PR 포기 끔 | 메모리 하한 |
|---|---|---|---|---|
| 무작위 1만 | 13.36G | 9.44G | 9.42G | 6.08G |
| 무작위 1.7만 | 9.71G | 9.71G | 13.59G | 6.16G |
| 앞 10% 4천, 나머지 4만 | 10.04G | 10.03G | 17.10G | 6.42G |
| 무작위 20만 | 14.25G | 14.26G | 23.29G | 8.28G |
| 무작위 130만 | 23.95G | 23.95G | 40.11G | 30.91G |
| 키당 4행, 테이블 전체에 흩어짐 75만 | 22.39G | 22.39G | 32.88G | 16.74G |
| 키 순서 75만 (Q18 형태) | 10.37G | 10.34G | 10.32G | 10.21G |

- PR spill 카운터(1만, 기본): 활성화 전 공용 목록 퇴출 22,528, 파티션 퇴출 726,618, 끝 덤프 7,489, 접은 항목 756,635(키당 75).
- 측정 스크립트와 로그: `.git_ignored_dir/scratch/pr8663/m/`(`run2.sh`, `ab.log`, `noab.log`, `clust.log`), 카운터 패치 `pr8663/instr.py`.
- 미검증: CS 모드 서버, 병렬 기본값, TPC-H SF1(작성자 측정 형태), #8627 형태 GROUP BY의 실제 수치(구현하지 않았으므로 하한만 제시).

## Prototype Measurements (grill 근거)

PG HashAgg식(퇴출 없음, 새 키 행은 원본 기록, 넘칠 때 파티션 수 한 번 결정) 프로토타입, libcubrid `4826d116`, `GBY_PG`. develop 대비: 1만 -47.6%, 1.7만 -5.9%, IN 1.7만 -17.7%, 4만 +5.6% (실제 그룹 수를 주면 -10.9%), 20만 -6.4%, 흩어진 75만 -10.4%, 키 순서 75만 +93%, 130만 +11.5%. 서버 그룹 추정이 없어(`xasl->cardinality`는 클라이언트 필드) 넘친 시점 스케치로 정하면 파티션 4개. 로그 `.git_ignored_dir/scratch/pr8663/m/pg.log`.
