# PR #8906 코드 리뷰 보고서 (6차, 증분 b63d1de855..0cc66236aa)

**PR:** [CUBRID/cubrid#8906](https://github.com/CUBRID/cubrid/pull/8906)
**제목:** [CBRD-28360] Sort on a normalized key: a radix and three-way in-buffer sort on key bytes, a loser-tree merge on offset-value codes, NUMERIC compared on its disk bytes, and up to 8 runs per merge
**작성자:** shparkcubrid
**HEAD SHA:** `0cc66236aa1c7c0bf6facf4600e791997d90b025` (develop merge-base `9f39f237da`; 증분 커밋 e36fa3fd22, 3d5e362864, 0cc66236aa, +2,136/-282줄)
**JIRA:** CBRD-28360 / 하위 CBRD-28356, 28357, 28358, 28359 / 분리 CBRD-28697 (정렬 입력·출력 리스트 파일)
**TC PR:** CUBRID/cubrid-testcases#4667 (`dd3c2d215a`, 2차 Approve 뒤 변경 없음) / CUBRID/cubrid-testcases-private-ex#5379 (빈 draft)
**리뷰 일시:** 2026-12-09
**리뷰 범위:** 작성자가 3~5차와 hornetmj 코멘트에 답하며 올린 세 커밋. 3~5차 요청 항목의 head 실측, 새 코드(정규화 키 영역, `sort_nk_wide ()`, 표본, `nk_off`, offset-value code, loser tree, 병렬 정렬의 판정 합치기)의 정확성. hornetmj 4842409372는 중복 지적 없이 head에서 고쳐졌는지만 봤다.
**리뷰 결정:** 엔진 #8906 Request changes, 2026-12-09 게시(review 6245010952, commit `0cc66236aa`, 인라인 2건: external_sort.c:5314 = 4844198647, :2784 = 4844198661 = 아래 Blocking 1, 2; P41 판정은 리뷰 세션). TC #4667 새 리뷰 없음(변경 없음, head에서 TC PASS). grill: 사실로 정해지지 않는 질문 없음(P41).

> **TL;DR** (Blocking): 3차 Blocking 두 건(three-way 경로 span 리셋, 정렬된 입력), 3차 자연 런, 4차의 INT 정규화 키·NUMERIC cap·3컬럼 창, hornetmj 4842409372는 head에서 풀렸고 결과는 develop과 같다. 남은 것은 둘이다. loser tree 경기 한 번이 약 98 명령어로 develop INT 병합의 비교 한 번(62)보다 비싸 INT·VARCHAR 병합 단계가 develop보다 늘었고(933 -> 1,089, 2,626 -> 2,760), VARCHAR 창 다시 만들기는 `sort_nk_wide ()`로 옮겨 가 여전히 문자열 처음부터 인코딩한다(버퍼 안 정렬 4차 head 1,725 -> 2,059).

## Summary

- **변경 요약**: 런마다 64행 표본으로 정규화 키(normalized key, 키를 바이트 순서로 비교할 수 있게 만든 바이트열) 길이를 정해 한 번 만들어 두는 영역(arena), 1,024개 아래 묶음을 넓게 한 번 만드는 `sort_nk_wide ()`, 키가 거의 못 가르는 런을 비교 함수로 넘기는 `nk_off`, INT 등 고정 길이 키의 정규화, 런 레코드의 `SORT_REC.next` 자리에 offset-value code(OVC, 앞 레코드와 같은 바이트 수와 그다음 바이트)를 쓰고 병합을 loser tree로 바꿈.
- **주요 이슈**: (1) loser tree 걸음 비용이 INT·VARCHAR 병합의 비교 함수 절감보다 크다. (2) VARCHAR 창 다시 만들기가 키 처음부터 인코딩하는 자리가 `sort_nk_wide ()`로 옮겨 갔다.
- **확인 필요 사항**: PR 본문 "단계별 비용"은 잘린 콜체인 값이라 INT·VARCHAR의 이득이 크게 보인다(Non-blocking 3).

---

## Findings

### Blocking (must fix)

1. `src/storage/external_sort.c:5314` (`sort_mt_next ()`의 트리 걸음) — 비교 함수 호출은 크게 줄었지만 경기 한 번의 걸음이 비싸다. lineitem 600만 행(release SA, `sort_buffer_size=2M`), perf record 샘플 기준 행당 `sort_mt_next` 자체 INT 623, NUMERIC 628, VARCHAR 723, 3컬럼 455, `sort_ovc_rebase` 125, 217, 48, 35이고, uprobe로 센 경기(`sort_ovc_rebase` 호출)는 행당 7.64, 7.64, 7.99, 7.16번, `sort_mt_next` 호출은 3.00번(병합 3단계)이다. INT 경기 한 번이 (623 + 125) / 7.64 = 98 명령어로, develop 병합의 INT 비교 한 번(병합 비교 함수 400 / 6.43번 = 62)보다 비싸다. 그래서 병합 단계(비교 함수 + 트리 걸음 + `sort_listfile` 자체)가 INT develop 400 + 533 = 933 -> 37 + 750 + 302 = 1,089, VARCHAR 2,061 + 565 = 2,626 -> 1,715 + 772 + 273 = 2,760으로 develop보다 늘었다. NUMERIC(3,178 -> 1,263)과 3컬럼(1,451 -> 880)은 줄었다. 4차 :3274 인라인이 이 PR에서 고치라고 한 병합 비용 항목이 INT·VARCHAR에서는 풀리지 않았다.
2. `src/storage/external_sort.c:2784` (`sort_nk_wide ()`) — 묶음의 각 항목을 depth가 든 키의 시작(`key`, `pos`)부터 depth + 32바이트까지 인코딩하고, `sort_nk_wide_order ()`(:2665)도 cap 너머를 같은 키 시작부터 248바이트까지 다시 만든다. 이 경로는 영역이 depth를 덮지 못할 때만 오므로(`SORT_NK_ARENA_COVERS` 뒤) 영역에 이미 있는 바이트도 문자열 처음부터 다시 만든다. `order by l_comment` 버퍼 안 정렬의 키 만들기가 4차 head 846(`sort_nk_load`) -> 1,301(`sort_nk_wide` 500, `sort_nk_wide_order` 293, `sort_nk_arena_fill` 405, `sort_nk_load` 102)이고, 버퍼 안 정렬 전체가 1,725 -> 2,059(+334), 정렬 몫이 8,069 -> 8,168이다. 작성자 답글 4839862602가 말한 "다시 만드는 창이 이미 만든 바이트 뒤에서 이어 인코딩"은 들어가지 않았다(3d5e362864는 영역 길이를 런 크기로 늘림). 4차 :1292 항목이 남아 있다.

### Non-blocking (should consider)

3. PR 본문 "단계별 비용"의 `sort_listfile` 아래 명령어(INT 675 -> 542, VARCHAR 1,266 -> 1,073)는 잘린 콜체인 값이라 병합 걸음이 빠져 INT·VARCHAR의 감소율이 크게 나온다. `--call-graph dwarf,32768`로 잰 `sort_listfile` 안 몫은 INT 3,679 -> 3,371(-8.4%, 본문 -19.7%), VARCHAR 6,825 -> 6,482(-5.0%, 본문 -15.2%), NUMERIC 10,405 -> 4,019(-61%, 본문 -63%), 3컬럼 6,845 -> 4,481(-35%, 본문 -38%)이다. 5차가 요청한 "이 PR 기준 몫"(정렬 몫 - 정렬 모듈 밖 - 출력 튜플)으로 적으면 INT 2,533, NUMERIC 3,170, VARCHAR 5,679, 3컬럼 3,486이다.

### Resolved since round 5 (head 실측)

| 항목 | 이전 | head `0cc66236aa` | 판정 |
|---|---|---|---|
| 3차 :2100 three-way span 리셋 (100k행 행당 정렬 명령어, develop 대비) | u30 +99.3%, g30 +88.5%, g300 +141.4% (`b63d1de855`) | u30 17,029 -> 12,806 (-24.8%), g30 16,684 -> 12,896 (-22.7%), g300 12,973 -> 12,808 (-1.3%) | 풀림 |
| 3차 :2209 정렬된 입력 | ps_str +19.6%, ps_rev +19.8%, ps_num +9.3% | 3,885 -> 3,954 (+1.8%), 3,769 -> 3,838 (+1.8%), 3,946 -> 3,763 (-4.6%); 런 4개, 병합 1번으로 develop과 같음 | 풀림 (행당 +69 남음, 요청 없음) |
| 3차 :1722 자연 런 (p245) | 버퍼 안 비교 +45.2% | 정렬 몫 31,918 -> 29,227 (-8.4%), hornetmj 4842409830 해결 확인 | 풀림 |
| 3차 :76 / 4차 :3456 INT | 비교 함수 행당 22.19, 정렬 몫 5,235 | 비교 함수 0.90 (develop 20.91), 정렬 몫 4,979 (develop 5,281) | 풀림 |
| 4차 :3628 NUMERIC cap, 3컬럼 창 | NUMERIC 5,171, 3컬럼 7,199 | NUMERIC 4,667 (develop 11,193), 3컬럼 6,810 (develop 9,197), 3컬럼 키 만들기 853 -> 783 | 풀림 |
| 4차 :3274 병합 | 비교 함수 INT 523 / VARCHAR 2,651 | 비교 함수 37 / 1,715, 트리 걸음 750 / 772 | Blocking 1 |
| 4차 :1292 VARCHAR 창 | 키 만들기 846 | 1,301 | Blocking 2 |
| hornetmj 4842409372 (같은 키 255개 넘는 런의 영역 행) | e36fa3fd22 debug: `hm1000` ORDER BY에서 external_sort.c:1328 `sort_nk_load` assert (`sort_nk_arena_reload` 경유, core 확인) | head: `sort_nk_arena_fill ()`이 `SORT_NK_EQ_PREV` 항목에도 앞 항목의 행을 복사, 같은 질의 4종이 develop과 같은 결과 | head에서 고쳐짐 |

## JIRA -> Engine PR

JIRA AC가 정한 기준(줄어듦)은 head에서 모두 충족한다. 리뷰가 4~5차에 둔 목표 수준(행당 비교 5번 아래, 5차 추정 몫)은 AC가 아니라서 판정은 아래 Findings에 둔다.

| 항목 | PR 상태 (600만 행, release SA, 2M) | 판정 |
|---|---|---|
| CBRD-28358 AC: 비교 함수 호출 감소 (기준 행당 21~22) | INT 0.90, NUMERIC 0.87, VARCHAR 7.39, 3컬럼 0.21 (develop 20.91, 22.03, 22.79, 14.63) | 충족 |
| CBRD-28358 AC / CBRD-28360 AC: 정렬이 더하는 행당 명령어 감소 | INT 5,281 -> 4,979, NUMERIC 11,193 -> 4,667, VARCHAR 8,483 -> 8,168, 3컬럼 9,197 -> 6,810, wide(`order by l_extendedprice`, 열 8개) 21,646 -> 13,848 | 충족 |
| CBRD-28358 설계: 병합을 OVC loser tree로 | 구현됨, 경기 비용이 INT·VARCHAR 절감보다 큼 | 부분 (Blocking 1) |
| CBRD-28357/28358 설계: 창을 키 처음부터 다시 만들지 않음 (4차·5차 요청) | 영역은 들어감, `sort_nk_wide ()`가 처음부터 인코딩 | 부분 (Blocking 2) |
| CBRD-28356 NUMERIC 디스크 바이트 비교, CBRD-28359 fan-in 8 | 변경 없음 (이전 라운드 충족) | 충족 |

연관 이슈 CBRD-28697(리스트 파일)은 이 PR 범위 밖이다(5차 사용자 결정).

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 정규화 키 정렬 결과 동일성 (ORDER BY, DISTINCT, GROUP BY, NULL, DESC, 콜레이션) | cubrid-testcases#4667 `cbrd_28360` (2차 Approve), head optdebug `just ctp sql` PASS 1/1 | 충족 |

TC 파일은 2차 뒤 바뀌지 않았다(`dd3c2d215a`). head의 병합 방식 변경 뒤에도 답이 맞는지 P30에 따라 head optdebug로 다시 돌렸다. private-ex #5379는 빈 draft라 리뷰가 필요 없다.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8906/tla/ovc-px/`
- 대상: 0cc66236aa가 더한 리더/워커 공유 자료. 리더가 join 뒤 `px_sort_param[i].ovc_tree`·`nk_off`를 OR해 모든 슬롯에 다시 쓰고, 병합 큐 풀 컨텍스트(`px_sort_param[pool]` 재사용)와 리더의 put 병합이 그 값으로 tree 여부를 정한다(GLOSSARY "동시성에 닿는 변경").
- 속성: C1 tree 병합은 tree 없는 병합이 낡게 만든 코드를 읽지 않음 safety (PR 주석, 본문) TLC 통과, IndInv 귀납성 Apalache / C2 join 뒤 모든 병합이 같은 방식 safety (PR 주석) TLC 통과, Apalache / C3 리더는 모든 워커가 끝난 뒤에만 플래그를 읽고 씀 safety TLC 통과, Apalache / C4 코드가 있는 런은 tree로 병합 safety(비용, P83) TLC 통과, Apalache / C5 정렬이 끝남 liveness TLC 통과 / TLAPS 요청 없음.
- 결함: 없음.
- mutant: 5개(전파 빠짐 -> C1, join 전 합치기 -> C3, nk_off 빠짐 -> C2, flush가 플래그를 안 씀 -> C4, 풀 컨텍스트를 놓지 않음 -> 교착) 모두 위반 검출 / 살아남은 mutant 없음.
- 경계: 워커 3, 런 2, K 2 (scale 워커 4, 런 3, K 3, 상태 27,057,850 / 5,586,216); IndInv 귀납성은 Apalache로 MaxFlush, K, PutTarget 전 범위(워커 3, 풀 2 고정); liveness는 TLC 경계 안에서만.
- trace validation: 수용 4건(LIMIT 있는 ORDER BY 워커 5, GROUP BY 워커 2, `nk_off` ORDER BY 워커 7, 병합 큐 ORDER BY 워커 6 + 풀 병합 3번), 거부 1건(Combine을 마지막 워커 병합 앞으로 옮긴 변조 run). head optdebug tarball `libcubrid.so`에 소스 줄 uprobe(P97).
- 반례: Apalache CTI 3건은 모두 도달 불가 상태(IndInv 보강으로 해소), 모델 오류 1건(행 없는 워커가 `EndIn`에 못 들어감, 수정), 걸음이 굵은 오류 1건(풀 병합의 배정과 실행을 나눔, trace로 발견).
- `tools/tla/tla-check` 전체 실행 `RESULT: OK` (run dir `.git_ignored_dir/scratch/tla/ovc-px-20261209-013217-3393278`, cfg 20개, Apalache 393초).
- 순차 OVC 규칙(`sort_ovc_cmp`, `sort_ovc_rebase`, `sort_ovc_compose`, 스트림, 중복 제거 판정)은 한 스레드 코드라 모델 밖이다. 손으로 따진 결과 틀린 판정을 찾지 못했고, optdebug가 코드로 가른 모든 경기를 비교 함수로 다시 확인하는 상태에서 아래 차분이 0줄이다.

## Runtime Verification

- **빌드**: gha-ci tarball. head `0cc66236aa` debug `libcubrid.so` sha256 `023e8d0b5f95c585...`, release `49f22375c8bf8cd9...`; base `9f39f237da` debug `83ed91ccf0c155ba...`, release `94833578b5507d4e...`; e36fa3fd22 debug `46e53ac8181674cf...` (hornetmj fail-before만).
- **차분 (optdebug CS, 포트 1711/1712)**: 6차 프로브 33개(hornetmj 모양 같은 값 256/300/600/1,000+700행, 정렬·같은 키·역순·무작위 청크가 섞인 20만 행의 VARCHAR·INT·NUMERIC·250바이트 공통 접두·3컬럼·utf8_en_ci, 긴 레코드 60개, DISTINCT, GROUP BY, rank, UNION)를 `sort_buffer_size` 2M, 64K, 병렬(128K, `parallelism=8`, 정렬 trace `parallel workers: 4`)에서: base와 0줄 차이 x3. 3차 프로브 25개를 2M, 64K에서: 0줄 차이 x2(MEDIAN 캐스트 오류 10줄은 두 빌드 같음). assert·core 없음.
- **메모리 검사**: head optdebug, `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`: 위 다섯 실행 모두 head와 0줄 차이, core 없음.
- **fail-before**: e36fa3fd22 debug에서 `hm1000` ORDER BY가 서버를 죽임(core `sort_nk_load` external_sort.c:1328 <- `sort_nk_arena_reload` <- `sort_nk_sort`), head는 같은 질의가 develop과 같은 결과.
- **TC**: `PR=8906 BUILD=<head optdebug> just ctp sql _37_huckleberry/cbrd_28360`: PASS 1/1 (run `sql-20261208T162952Z-3384096`).
- **성능 (release SA, `sort_buffer_size=2M`, instructions:u)**: 100k 모양은 3차 스크립트(정렬 질의 5회 - 정렬 없는 질의 5회, 3회 중 최소), 600만 행은 `select count(*), max(k) from (select k from lineitem where l_orderkey <= 6000000 using index none order by k limit 100000000) t`에서 `order by`만 뺀 같은 질의를 뺀 값(2회 중 최소). 단계는 `perf record -e instructions:u -c 10000000 --call-graph dwarf,32768`, 호출 수는 uprobe(`sort_mt_next`, `sort_ovc_rebase`, `qfile_compare_all_sort_record`, `sort_run_flush`, `sort_mt_init`).
- **CI**: 작성자 `/run all` 7521826276(run 48094161802)은 기다리지 않음(P40).
- 스크립트·출력: `.git_ignored_dir/scratch/pr8906/r6/` (dbg/, e36/, pf/, trace/). perf `.data`는 읽은 뒤 지움.

## Existing Comments

| 스레드 | 상태 |
|---|---|
| hornetmj 4842409372 (external_sort.c:1560, e36fa3fd2) | 작성자 답글 없음. head에서 고쳐짐(위 Resolved 표). 중복 지적하지 않음. |
| xmilex-git 4차 :3274, :1292 | 작성자가 0cc66236aa, 3d5e362864로 답함. Blocking 1, 2로 이어 감. |
