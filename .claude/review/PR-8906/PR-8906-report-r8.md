# PR #8906 코드 리뷰 보고서 (8차, 증분 a2e51a232f..9e3b1cbd82)

**PR:** [CUBRID/cubrid#8906](https://github.com/CUBRID/cubrid/pull/8906)
**제목:** [CBRD-28360] Sort on a normalized key: a radix and three-way in-buffer sort on key bytes, a loser-tree merge on offset-value codes, NUMERIC compared on its disk bytes, and up to 8 runs per merge
**작성자:** shparkcubrid
**HEAD SHA:** `9e3b1cbd82b01bde1688ba588138b99d0bdb30b2` (develop merge-base `9f39f237da`; 증분 커밋 1개, `external_sort.c` +156/-210줄)
**JIRA:** CBRD-28360 / 하위 CBRD-28356, 28357, 28358, 28359 / 분리 CBRD-28697
**TC PR:** CUBRID/cubrid-testcases#4667 (`dd3c2d215a`, 2차 Approve 뒤 변경 없음) / CUBRID/cubrid-testcases-private-ex#5379 (빈 draft)
**리뷰 일시:** 2026-12-09
**리뷰 범위:** 7차 :5314 답글 4852448337에 대한 작성자 답글 4855855224와 그 코드 9e3b1cbd82(코드를 순위 형식으로 저장, `sort_mt_tie ()`, `sort_mt_keys ()`, EQUAL 머리와 unknown 머리의 키 비교), PR 본문 변경.
**리뷰 결정:** 엔진 #8906 Request changes, 2026-12-09 게시(review 6260441211, commit `9e3b1cbd82`, 인라인 없음; 답글 4856686491 = :5314 Blocking 1; P41 판정은 리뷰 세션, 오케스트레이터 확인). TC #4667/#5379 새 리뷰 없음.

> **TL;DR** (Blocking): `l_partkey` 병합 단계는 develop보다 줄었다(935 -> 796). `l_comment`는 a2e51a232f보다 더 늘어 develop보다 많다(병합 단계 2,642 -> 2,898, 런 페이지 포함 3,156 -> 3,310). 늘어난 몫은 이번 정확성 수정이 중복을 버리지 않는 정렬에서도 EQUAL 머리와 unknown 머리를 키로 비교해 생긴 비교 함수 호출 5,688,051번이고, 이 비교를 빼면 런 페이지 포함 3,038로 develop 아래가 된다.

## Summary

- **변경 요약**: 코드 자체를 순위 형식(맨 위 바이트 0xFE - off, 값 6바이트, unknown 비트, n)으로 저장해 `rank[]`와 순위 끄기 판정을 없앴다. 코드가 같은 두 머리는 `sort_mt_tie ()`, 코드가 가르지 못하는 나머지는 `sort_mt_keys ()`가 키로 가른다. EQUAL 머리와 unknown 머리가 만나면 키를 비교하고 같으면 진 쪽을 EQUAL로 둔다(a2e51a232f CI cbrd_27802 debug assert 수정).
- **주요 이슈**: `l_comment` 병합 단계가 develop보다 많다(Blocking 1).
- **확인 필요 사항**: 없음.

---

## Findings

### Blocking (must fix)

1. `src/storage/external_sort.c:5262` (`sort_mt_play ()` `i == 0` 분기, 7차 :5314 스레드 4844198647) — `l_comment` 병합 단계가 develop보다 많고, 이번 커밋에서 더 늘었다. 같은 DB(r3head8, lineitem 6,001,215행), release SA, `sort_buffer_size=2M`, `perf record -e instructions:u -c 10000000 --call-graph dwarf,32768` 3회 합산, 행당:

   | 키 | 비교 함수 | 트리 걸음 | `sort_listfile` 자체 | 병합 단계 | 런 페이지 | 합 |
   |---|---|---|---|---|---|---|
   | INT develop | 424 | - | 511 | 935 | 385 | 1,320 |
   | INT a2e51a232f | 66 | 623 | 357 | 1,046 | 295 | 1,341 |
   | INT 9e3b1cbd82 | 38 | 428 | 330 | 796 | 317 | 1,113 |
   | VARCHAR develop | 2,091 | - | 551 | 2,642 | 514 | 3,156 |
   | VARCHAR a2e51a232f | 1,714 | 759 | 334 | 2,807 | 406 | 3,213 |
   | VARCHAR 9e3b1cbd82 | 1,892 | 696 | 310 | 2,898 | 412 | 3,310 |

   `l_comment` 비교 함수 호출(uprobe, 질의 전체): develop 136,744,920, a2e51a232f 44,330,424, 9e3b1cbd82 50,019,475. 늘어난 5,688,051번은 `i == 0`에서 EQUAL(0)과 unknown이 만나면 `sort_mt_keys ()`로 가는 분기다: 그 분기만 `MIN (ra, rb) != SORT_OVC_EQUAL`일 때로 좁힌 측정용 빌드(로컬 release, 같은 컴파일러로 빌드한 9e3b1cbd82 `f3ce511afdd1a9ea`와 비교)에서 호출이 44,341,842번, 병합 단계 2,967 -> 2,672, 런 페이지 포함 3,325 -> 3,038(develop 3,156), 정렬 몫 8,279 -> 8,003이다. unknown 머리를 키로 확인해 EQUAL로 맞춰야 하는 곳은 출력 코드로 중복을 버리는 병합(`SORT_ELIM_DUP`, `sort_exphase_merge ()`의 `mt.ovc[min]` 검사)뿐이고, 그 밖의 병합에서 unknown은 EQUAL 승자에 대한 진 쪽 코드로도 맞다(`sort_ovc_rebase ()`의 `kw == EQUAL -> loser`). `l_comment` 경기 약 45.3M번 중 코드가 가른 것은 2,639,719번(5.8%), `sort_mt_tie ()` 22,459,284번, `sort_ovc_rebase ()` 20,145,733번이다. INT는 30,378,398번(약 85%)을 코드가 가른다.

### Resolved since round 7 (head 실측)

| 항목 | a2e51a232f | 9e3b1cbd82 | 판정 |
|---|---|---|---|
| 7차 :5314 INT 병합 단계 | 1,046 (develop 935) | 796, 런 페이지 포함 1,113 (develop 1,320) | 풀림 |
| CI cbrd_27802 debug assert (`sort_mt_play_slow ()` 5251, `sort_put_worker_runs ()`의 워커 런 병합) | 로컬 `just ctp sql` 재현: core, run `sql-20261209T114806Z-2619845` | PASS 3/3 (cbrd_27802, cbrd_27802_spec_change, cbrd_27806), run `sql-20261209T115135Z-2664770` | 풀림 |
| 7차 Non-blocking 2 (본문 "곧 develop 병합") | 남음 | 본문에서 빠지고 callgrind 병합 단계 표가 들어감 | 풀림 |

정적 검토: 새 코드 형식에서 `sort_ovc_cmp ()`·`sort_mt_play ()`의 판정은 kind 쌍(EQUAL / exact / unknown / GONE)과 offset·값 바이트 경우마다 a2e51a232f의 `sort_ovc_cmp ()`·`sort_ovc_rebase ()`와 같고, 다른 곳은 EQUAL 대 unknown이 키 비교로 가는 것 하나다. exact 코드의 off는 `lcp < kh <= SORT_NK_SPAN_MAX`(248)라 247 이하이고 n >= 1이어서 맨 위 바이트가 EQUAL(0)과 겹치지 않는다. `SORT_OVC_FIRST`(비트 6)는 `sort_mt_init ()`·`sort_mt_next ()`에서 벗겨져 트리 코드에 들어가지 않는다. Step 3b 위생 검사(증분 diff): 걸린 것 없음.

## JIRA -> Engine PR

| 항목 | PR 상태 (600만 행, release SA, 2M, 같은 DB) | 판정 |
|---|---|---|
| CBRD-28358 AC: 비교 함수 호출 감소 (기준 행당 21~22) | VARCHAR 질의 전체 22.79 -> 8.33 | 충족 |
| CBRD-28358 / CBRD-28360 AC: 정렬이 더하는 행당 명령어 감소 | INT 5,281 -> 4,669, NUMERIC 11,193 -> 4,297, VARCHAR 8,483 -> 8,280, 3컬럼 9,198 -> 6,675 | 충족 |
| CBRD-28358 설계: 병합을 OVC loser tree로 (4차 이 PR에서 병합 비용을 고치기로 함) | INT·NUMERIC·3컬럼은 develop보다 줄고 VARCHAR는 많음 | 부분 (Blocking 1) |
| CBRD-28357/28358 창 다시 만들기, CBRD-28356 NUMERIC, CBRD-28359 fan-in 8 | 변경 없음 | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 정규화 키 정렬 결과 동일성 (ORDER BY, DISTINCT, GROUP BY, NULL, DESC, 콜레이션) | cubrid-testcases#4667 `cbrd_28360` (2차 Approve) | 충족 |
| 병렬 GROUP BY 워커 런 병합 (이번 수정) | 기존 TC cbrd_27802 (a2e51a232f debug core, 9e3b1cbd82 PASS) | 충족 |

TC 파일은 2차 뒤 바뀌지 않았다(`dd3c2d215a`). private-ex #5379는 빈 draft라 리뷰가 필요 없다.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8906/tla/ovc-px/` (6차 모델, 변경 없음)
- 증분 판정: 9e3b1cbd82는 리더/워커 공유 상태를 바꾸지 않는다(증분 diff의 변경 줄 중 `px_`, `ovc_tree`, `nk_off`, `SORT_WAIT`, `pthread`, `mutex`, `atomic` 0줄). 바뀐 것은 병합 트리 하나 안의 코드 표현과 경기 판정이다. claim C1~C5, mutant 5개, 경계, IndInv는 6차 그대로다.
- trace validation 재기록: 9e3b1cbd82 optdebug tarball `libcubrid.so` `cfeb947dc58a74d0`, 함수 기준 probe 줄 네 곳이 a2e51a232f와 같음을 확인, 수용 4건(ORDER BY LIMIT 120 events, GROUP BY 10, `nk_off` ORDER BY 180, 병합 큐 137), 거부 1건(Combine을 마지막 WMerge 앞으로 옮긴 변조, depth 139에서 멈춤).
- 최종: 모델 사본 `.git_ignored_dir/scratch/pr8906/r8/tla/ovc-px-r8`로 `tools/tla/tla-check` 실행 `RESULT: OK` (run dir `.git_ignored_dir/scratch/tla/ovc-px-r8-20261209-212941-2886818`, Apalache IndInv 752초).

## Runtime Verification

- **빌드**: gha-ci tarball. head `9e3b1cbd82` debug `libcubrid` `cfeb947dc58a74d0`, release `d06360449fcf416a`; a2e51a232f debug `493cedf0415084a2`, release `16f2a3db9c94a583`; base `9f39f237da` debug `83ed91ccf0c155ba`, release `94833578b5507d4e`. 로컬 측정용 release(같은 컴파일러): 9e3b1cbd82 그대로 `f3ce511afdd1a9ea`, EQUAL 분기만 좁힌 빌드 `03194eee0c73b5c3` (리뷰 worktree는 빌드 뒤 되돌림).
- **fail-before / pass-after**: `PR=8906 BUILD=<build> just ctp sql _36_guava/cbrd_27802 _36_guava/cbrd_27806`: a2e51a232f optdebug core(server log: `external_sort.c:5251 sort_mt_play_slow` assert, `sort_put_worker_runs ()`에서), 9e3b1cbd82 optdebug PASS 3/3. CI run 48234862737 shard 09의 a2e51a232f 실패와 같은 assert.
- **차분 (optdebug CS, 포트 1709/1710/1711)**: 6차 프로브 33개 x {2M, 64K, 병렬}, 3차 프로브 25개 x {2M, 64K}, 7차 프로브 37개 x {2M, 64K, 병렬}: develop 출력과 0줄. 8차 프로브 8개(키 하나가 표 전체에 흩어진 중복, 한 페이지보다 긴 레코드 17,005바이트, DISTINCT / UNION / GROUP BY / DESC, 정렬 trace `parallel workers: 4`) x {2M, 64K, 병렬}: develop·a2e51a232f·head 모두 0줄(이 프로브는 a2e51a232f assert를 내지 못함). assert·core 없음.
- **메모리 검사**: head optdebug `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`: 위 11개 실행 모두 head와 0줄.
- **성능 (release SA, 2M, instructions:u)**: 정렬 몫은 `select count(*), max(k) from (select k from lineitem where l_orderkey <= 6000000 using index none order by k limit 100000000) t` - 같은 질의에서 `order by` 뺀 값, 2회 중 최소, develop·a2e51a232f·9e3b1cbd82 같은 DB. 100k 꼴(정렬 5회 - 정렬 없는 5회, 3회 최소) develop 대비 g300 +0.1%, ps_str +0.8%, ps_rev +0.7%, 나머지는 줄어듦(c32 -32.7%, url -39.5%, u30 -24.1%).
- **CI**: 작성자 `/run all` 7549731539는 기다리지 않음(P40).
- 스크립트·출력: `.git_ignored_dir/scratch/pr8906/r8/` (dbg/, pf/, trace/, tla/).

## Existing Comments

| 스레드 | 상태 |
|---|---|
| xmilex-git 6차 :5314 (4844198647) / 7차 답글 4852448337 / 작성자 4855855224 | Blocking 1, 같은 스레드에 답글 |
