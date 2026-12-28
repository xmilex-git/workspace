# PR #8906 코드 리뷰 보고서 (7차, 증분 0cc66236aa..a2e51a232f)

**PR:** [CUBRID/cubrid#8906](https://github.com/CUBRID/cubrid/pull/8906)
**제목:** [CBRD-28360] Sort on a normalized key: a radix and three-way in-buffer sort on key bytes, a loser-tree merge on offset-value codes, NUMERIC compared on its disk bytes, and up to 8 runs per merge
**작성자:** shparkcubrid
**HEAD SHA:** `a2e51a232f651b573bcabeee3633a6ce28775c9b` (develop merge-base `9f39f237da`; 증분 커밋 1개, 5파일 +557/-193줄)
**JIRA:** CBRD-28360 / 하위 CBRD-28356, 28357, 28358, 28359 / 분리 CBRD-28697 (정렬 입력·출력 리스트 파일)
**TC PR:** CUBRID/cubrid-testcases#4667 (`dd3c2d215a`, 2차 Approve 뒤 변경 없음) / CUBRID/cubrid-testcases-private-ex#5379 (빈 draft)
**리뷰 일시:** 2026-12-09
**리뷰 범위:** 6차 인라인 두 건에 대한 작성자 답글 4851949394(:5314, 순위 판정 경로)와 4851949556(:2784, 이어 인코딩), 그 코드인 a2e51a232f. 6차 Non-blocking(PR 본문 단계 표)과 본문에 새로 들어간 a2e51a232f 표.
**리뷰 결정:** 엔진 #8906 Request changes, 2026-12-09 게시(review 6255140817, commit `a2e51a232f`, 인라인 없음; 답글 4852448337 = :5314 Blocking 1, 4852448511 = :2784 해결 확인; P41 판정은 리뷰 세션, 오케스트레이터 확인). TC #4667 새 리뷰 없음.

> **TL;DR** (Blocking): :2784(VARCHAR 창을 키 처음부터 다시 인코딩)는 이어 인코딩으로 풀렸고 결과는 develop과 같다. :5314는 남는다. 순위 판정으로 INT 트리 걸음이 행당 748 -> 639로 줄었지만, 실제 develop 빌드와 같은 DB에서 잰 병합 단계(비교 함수 + 트리 걸음 + `sort_listfile` 루프)는 INT 909 -> 1,082, VARCHAR 2,655 -> 2,821로 아직 develop보다 많다. 작성자가 기준으로 쓴 "트리만 끈 값 = develop 병합"은 이 PR의 fan-in 8 선형 병합이라 develop의 병합이 아니다.

## Summary

- **변경 요약**: loser tree가 머리마다 코드를 정수 하나로 바꾼 순위(`sort_mt_rank ()`)를 들고, `sort_mt_play ()`가 두 순위가 갈리면 비교 한 번으로 경기를 정한다(4096경기마다 순위 비율이 1/5 아래면 그 병합은 순위를 끔). 정규화 키 빌드는 `qfile_sort_rec_nk_from ()`·`lang_sort_key_put ()`의 resume 위치로 이미 만든 바이트 뒤에서 잇는다.
- **주요 이슈**: INT·VARCHAR 병합 단계가 develop보다 많다(Blocking 1). PR 본문과 답글의 "develop 병합" 기준이 이 PR의 fan-in 8 병합이다(Non-blocking 2).
- **확인 필요 사항**: 없음.

---

## Findings

### Blocking (must fix)

1. `src/storage/external_sort.c:5314` (6차 4844198647 스레드) — 병합 단계가 INT·VARCHAR에서 develop보다 많다. 같은 DB(r3head7, lineitem 6,001,215행), release SA, `sort_buffer_size=2M`, `perf record -e instructions:u -c 10000000 --call-graph dwarf,32768` 3회 합산, 행당:

   | 키 | 비교 함수 | 트리 걸음 (`sort_mt_next` + `sort_ovc_rebase`) | `sort_listfile` 자체 | 병합 단계 | 런 페이지 쓰기·읽기 | 합 |
   |---|---|---|---|---|---|---|
   | INT develop | 401 | - | 508 | 909 | 414 | 1,323 |
   | INT a2e51a232f | 71 | 639 | 372 | 1,082 (+19%) | 269 | 1,351 (+2%) |
   | VARCHAR develop | 2,158 | - | 497 | 2,655 | 488 | 3,143 |
   | VARCHAR a2e51a232f | 1,741 | 728 | 352 | 2,821 (+6%) | 381 | 3,202 (+2%) |

   uprobe로 센 경기는 INT 행당 7.64번(순위로 가른 비율 88.4%), VARCHAR 7.99번(순위 비율 2.8%에서 4096경기 뒤 끔, 나머지 47,769,501번은 `sort_mt_play_slow ()`)이다. INT 걸음은 경기당 0cc66236aa 98 -> 84로 줄었지만 develop INT 비교 한 번(62)보다 크고, VARCHAR는 순위를 끈 뒤에도 경기마다 91 명령어의 걸음이 비교 함수 위에 얹힌다. fan-in 8이 줄인 런 페이지 일(INT -145, VARCHAR -107)을 트리 걸음이 거의 다 쓴다. NUMERIC(3,178 -> 1,192)과 3컬럼(1,451 -> 825)은 줄었다. 작성자 답글의 "트리 병합 - develop 병합: INT -1.20G, VARCHAR -2.28G, 네 경우 모두 병합 단계가 develop보다 줄었습니다"는 "트리만 끔"이 `use_tree = false`의 이 PR 선형 병합(`SORT_MAX_HALF_FILES` 4 -> 8, 3차 :76이 잰 병합 비교 +20~27%)이라 develop 병합과의 비교가 아니다.

### Non-blocking (should consider)

2. PR 본문 a2e51a232f 표의 "(괄호는 같은 빌드에서 트리만 끈 값, 곧 develop 병합)"은 위와 같은 이유로 develop 병합이 아니다. 6차 Non-blocking 3(본문 "단계별 비용"의 `sort_listfile` 아래 명령어가 잘린 콜체인 값)은 답이 없고 본문 값(INT 675 -> 542 등)이 그대로다. a2e51a232f의 `sort_listfile` 안 몫(dwarf, 3회)은 INT 3,674 -> 3,288(-10.5%), VARCHAR 6,834 -> 6,477(-5.2%)이다.

### Resolved since round 6 (head 실측)

| 항목 | 0cc66236aa | a2e51a232f | 판정 |
|---|---|---|---|
| 6차 :2784 VARCHAR 창을 키 처음부터 인코딩 | 키 만들기 1,301, 버퍼 안 정렬 2,059, 정렬 몫 8,168 | 키 만들기 1,274, 버퍼 안 2,012 (develop 2,418), 정렬 몫 8,166 (develop 8,483); `qfile_sort_rec_nk_from` 행당 1.49번, `sort_nk_wide` 영역 이어 쓰기 3,125,182번 | 풀림 (남은 몫은 `sort_nk_arena_fill`의 acap 빌드, 작성자가 끈 값 +0.13G를 근거로 둠) |
| 그룹 꼴 (100k행, 같은 DB) | g300 12,826, u30 12,802, g30 12,901, url 12,875 | 13,019, 12,981, 13,075, 13,054 (+1.4% 안팎; develop g300 12,973, u30 17,029, g30 16,684) | 요청 없음 (g300만 develop +0.4%) |
| 600만 행 정렬 몫 | INT 4,980, NUMERIC 4,667, VARCHAR 8,168, 3컬럼 6,810 | 4,889, 4,550, 8,166, 6,785 (develop 5,281, 11,193, 8,483, 9,197) | 줄어듦 유지 |
| 비교 함수 호출 (행당, 버퍼 안 + 병합) | 0.90, 0.87, 7.39, 0.21 | 0.90, 0.87, 7.39, 0.21 | 같음 |

정적 검토: `sort_mt_play ()`의 순위 판정과 진 쪽 재부호화는 모든 kind/offset/value 경우에서 `sort_ovc_cmp ()`·`sort_ovc_rebase ()`와 같은 결과를 낸다(둘 다 EQUAL이면 a, `sort_ovc_cmp` -1과 같음). unknown은 늘 slow로 가고, `rank[]`는 `by_rank`일 때만 읽는다. resume은 글자 경계에서만 멈추고, UTF8 0 가중치 글자는 0이 아닌 글자 뒤에서만 잇고, DESC 반전은 resume 위치부터 하며, LZ4 부분 해제와 잘린 0 가중치 꼬리는 종결자가 실제 키의 0x00이나 cap 너머에만 놓여 안전하다. Step 3b 위생 검사(증분 diff): 걸린 것 없음.

## JIRA -> Engine PR

| 항목 | PR 상태 (600만 행, release SA, 2M) | 판정 |
|---|---|---|
| CBRD-28358 AC: 비교 함수 호출 감소 (기준 행당 21~22) | INT 0.90, NUMERIC 0.87, VARCHAR 7.39, 3컬럼 0.21 | 충족 |
| CBRD-28358 / CBRD-28360 AC: 정렬이 더하는 행당 명령어 감소 | INT 5,281 -> 4,889, NUMERIC 11,193 -> 4,550, VARCHAR 8,483 -> 8,166, 3컬럼 9,197 -> 6,785 | 충족 |
| CBRD-28358 설계: 병합을 OVC loser tree로 (4차 이 PR에서 병합 비용을 고치기로 함) | 순위 판정 들어감, INT·VARCHAR 병합 단계는 develop보다 많음 | 부분 (Blocking 1) |
| CBRD-28357/28358: 창을 키 처음부터 다시 만들지 않음 | 이어 인코딩 들어감 | 충족 |
| CBRD-28356 NUMERIC 디스크 바이트 비교, CBRD-28359 fan-in 8 | 변경 없음 | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 정규화 키 정렬 결과 동일성 (ORDER BY, DISTINCT, GROUP BY, NULL, DESC, 콜레이션) | cubrid-testcases#4667 `cbrd_28360` (2차 Approve), a2e51a232f optdebug `just ctp sql` PASS 1/1 | 충족 |

TC 파일은 2차 뒤 바뀌지 않았다(`dd3c2d215a`). private-ex #5379는 빈 draft라 리뷰가 필요 없다.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8906/tla/ovc-px/` (6차 모델, 변경 없음)
- 증분 판정: a2e51a232f는 리더/워커 공유 상태를 바꾸지 않는다(증분 diff에서 `px_`, `ovc_tree`, `nk_off`, `SORT_WAIT`, `pthread`, `mutex`, `atomic`이 든 변경 줄 0). 새 상태 `rank[]`, `by_rank`, `n_rank`, `n_slow`, resume 위치는 병합 트리 하나 또는 런 정렬 하나에 속한다. 그래서 claim C1~C5, mutant 5개, 경계, Apalache IndInv는 6차 그대로다(6차 run `ovc-px-20261209-013217-3393278` `RESULT: OK`).
- trace validation 재기록: a2e51a232f optdebug tarball `libcubrid.so`에 6차와 같은 함수 기준 줄 uprobe(소스 줄이 두 커밋에서 같음을 확인), 수용 4건(ORDER BY LIMIT 워커 5 / 120 events, GROUP BY 워커 2 / 10, `nk_off` ORDER BY 워커 7 / 180, 병합 큐 워커 6 / 136), 거부 1건(Combine을 마지막 WMerge 앞으로 옮긴 변조, depth 138에서 멈춤).
- 최종: 6차 모델 전체(cfg 20개: pass, finishes, mutant 5, ovc-off, scale-4w 27,057,850 states, witness 3, trace 5, Apalache IndInv 466초)에 a2e51a232f trace를 넣은 사본 `.git_ignored_dir/scratch/pr8906/r7/tla/ovc-px-r7`로 `tools/tla/tla-check` 실행 `RESULT: OK` (run dir `.git_ignored_dir/scratch/tla/ovc-px-r7-20261209-151205-1048718`).

## Runtime Verification

- **빌드**: gha-ci tarball. head `a2e51a232f` debug `libcubrid` `493cedf0415084a2...`, release `16f2a3db9c94a583...`; base `9f39f237da` debug `83ed91ccf0c155ba...`, release `94833578b5507d4e...`; 0cc66236aa release `49f22375c8bf8cd9...` (같은 DB A/B).
- **차분 (optdebug CS, 포트 1702/1704)**: 6차 프로브 33개 x {2M, 64K, 병렬(정렬 trace `parallel workers: 4`)}, 3차 프로브 25개 x {2M, 64K}, 7차 프로브 37개(utf8_ko_cs / utf8_tr_cs / utf8_bin / utf8_en_ci 문자열, 공백 든 CHAR, LZ4 압축 1KB 한글, DESC, 문자열 두 개 키, BIGINT / DOUBLE / NUMERIC / DATETIME, 병합 도중 순위가 꺼지는 모양) x {2M, 64K, 병렬}: base와 차이 0줄. assert·core 없음.
- **debug 경로 실행 수 (probe_r7, SA)**: 64K: 순위 판정 8,237,014번(debug가 비교 함수로 모두 다시 확인), slow 11,299,492, 순위 끄기 판정 2,212, 순위 끈 루프 13,910,683, 영역 이어 쓰기 0. 2M: 순위 판정 1,043,971, 영역 이어 쓰기 243,101, 영역 복사 176,369, 결과는 64K CS 실행과 0줄 차이.
- **메모리 검사**: head optdebug, `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`: 위 여덟 실행 모두 head와 0줄 차이, core 없음.
- **TC**: `PR=8906 BUILD=<head optdebug> just ctp sql _37_huckleberry/cbrd_28360`: PASS 1/1 (run `sql-20261209T053659Z-1019335`).
- **성능 (release SA, 2M, instructions:u)**: 600만 행 정렬 몫은 6차와 같은 질의(`select count(*), max(k) from (select k from lineitem where l_orderkey <= 6000000 using index none order by k limit 100000000) t` - `order by` 없는 같은 질의), 2회 중 최소. 단계는 develop과 head를 같은 DB(r3head7)에서 3회씩 기록해 합산. 경기 수는 uprobe(함수 + 소스 줄 rank1 :5329, rank2 :5336, slow :5339, switch :5541, slowloop :5531, 영역 이어 쓰기 :2779). 100k 그룹 꼴은 정렬 질의 5회 - 정렬 없는 질의 5회, 3회 중 최소.
- **CI**: 작성자 `/run all` 7541205255는 기다리지 않음(P40).
- 스크립트·출력: `.git_ignored_dir/scratch/pr8906/r7/` (dbg/, pf/, trace/, tla/).

## Existing Comments

| 스레드 | 상태 |
|---|---|
| xmilex-git 6차 :5314 (4844198647) / 작성자 4851949394 | Blocking 1, 같은 스레드에 답글 |
| xmilex-git 6차 :2784 (4844198661) / 작성자 4851949556 | 풀림, 같은 스레드에 확인 답글 |
| hornetmj 4842409372 | 작성자 4850354137로 닫힘 |
