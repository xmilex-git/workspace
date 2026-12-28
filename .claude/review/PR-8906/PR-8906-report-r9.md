# PR #8906 코드 리뷰 보고서 (9차, 증분 9e3b1cbd82..ebf58b8f0a)

**PR:** [CUBRID/cubrid#8906](https://github.com/CUBRID/cubrid/pull/8906)
**제목:** [CBRD-28360] Sort on a normalized key: a radix and three-way in-buffer sort on key bytes, a loser-tree merge on offset-value codes, NUMERIC compared on its disk bytes, and up to 8 runs per merge
**작성자:** shparkcubrid
**HEAD SHA:** `ebf58b8f0af26fe29c9dbe84827afb12aaf0a2d9` (develop merge-base `9f39f237da`; 증분 커밋 1개, `external_sort.c` +9/-5줄)
**JIRA:** CBRD-28360 / 하위 CBRD-28356, 28357, 28358, 28359 / 분리 CBRD-28697
**TC PR:** CUBRID/cubrid-testcases#4667 (`dd3c2d215a`, 2차 Approve 뒤 변경 없음) / CUBRID/cubrid-testcases-private-ex#5379 (bot 초기화 커밋만 있는 draft)
**리뷰 일시:** 2026-12-10
**리뷰 범위:** 8차 :5314 답글 4856686491(EQUAL 대 unknown 키 비교를 중복을 버리는 병합으로 한정 제안)에 대한 작성자 답글 4867711738과 그 코드 ebf58b8f0a, PR 본문 변경.
**리뷰 결정:** 엔진 #8906 Approve, 2026-12-10 게시(review 6276225753, commit `ebf58b8f0a`, 인라인 없음; 답글 4869444739 = :5314 해결 확인; 오케스트레이터 확인). TC #4667/#5379 새 리뷰 없음.

> **TL;DR** (Non-blocking): 8차 Blocking이 풀렸다. `l_comment` 비교 함수 호출이 50,019,475 -> 44,341,842번으로 줄어, 병합 단계가 develop과 같은 수준(행당 2,642 vs 2,673, 3회 범위가 겹침)이 되고 런 페이지 포함은 develop 아래(3,156 -> 3,045)다. 정렬 몫은 네 키 모두 develop보다 적고, debug 결과 비교·CTP·TLA+ trace 모두 통과했다.

## Summary

- **변경 요약**: `SORT_MERGE_TREE.dedup`을 두어 `sort_exphase_merge_elim_dup ()`에서만 켜고, `sort_mt_play ()`의 `i == 0`에서 EQUAL 머리와 unknown 머리의 키 비교를 `t->dedup`일 때로 한정했다. 다른 병합에서는 EQUAL이 이기고 진 쪽 unknown 코드가 그대로 남는다. debug assert는 그 경우의 같은 키를 받는다.
- **주요 이슈**: 없음.
- **확인 필요 사항**: 없음.

---

## Findings

없음

### Resolved since round 8 (head 실측)

| 항목 | 9e3b1cbd82 | ebf58b8f0a | 판정 |
|---|---|---|---|
| 8차 :5314 `l_comment` 병합 단계 (develop 2,642, 런 페이지 포함 3,156) | 2,898 / 3,310 | 2,673 / 3,045 | 풀림 |
| `l_comment` 비교 함수 호출 (develop 136,744,920) | 50,019,475 | 44,341,842 | 8차 측정용 빌드와 같은 수 |

정적 검토: `sort_exphase_merge ()`와 `sort_exphase_merge_elim_dup ()`은 `sort_param->option == SORT_ELIM_DUP`으로만 갈리고(직렬 `sort_listfile ()`, 워커 런 병합, 병렬 병합 세 곳이 같은 조건), `dedup`은 병합 트리마다 `memset` 뒤 한 번 정해진다. `dedup == false`에서 EQUAL이 이긴 뒤 진 쪽 unknown 코드는 `sort_ovc_rebase ()`의 `kw == SORT_OVC_KIND_EQUAL -> loser`와 같다. 그 코드는 `sort_exphase_merge ()`가 중간 런에 쓰는 코드(`sort_ovc_put ()`)로도 그대로 나가는데, unknown은 "앞 키 이상"이라 다음 병합에서도 맞다. 두 머리가 모두 EQUAL인 경우는 `x == 0`에서 먼저 돌아가므로 새 assert(`k == 0`이면 `long_rec || equal_unknown`)에 닿지 않는다. 페이지 스트림 검사(`sort_mt_stream_end ()`)는 엄격한 `sort_ovc_cmp ()`를 그대로 쓴다. Step 3b 위생 검사(증분 diff): 걸린 것 없음.

## JIRA -> Engine PR

| 항목 | PR 상태 (600만 행, release SA, 2M) | 판정 |
|---|---|---|
| CBRD-28358 AC: 비교 함수 호출 감소 (기준 행당 21~22) | VARCHAR 질의 전체 22.79 -> 7.39 | 충족 |
| CBRD-28358 / CBRD-28360 AC: 정렬이 더하는 행당 명령어 감소 | INT 5,281 -> 4,671, NUMERIC 11,193 -> 4,301, VARCHAR 8,483 -> 8,004, 3컬럼 9,198 -> 6,676 | 충족 |
| CBRD-28358 설계: 병합을 OVC loser tree로 (4차 이 PR에서 병합 비용을 고치기로 함) | INT 935 -> 813, VARCHAR 2,642 -> 2,673(같은 수준), 런 페이지 포함 1,320 -> 1,130 / 3,156 -> 3,045 | 충족 |
| CBRD-28357/28358 창 다시 만들기, CBRD-28356 NUMERIC, CBRD-28359 fan-in 8 | 변경 없음 (100k 꼴 9e3b1cbd82 대비 -0.2..+0.4%) | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 정규화 키 정렬 결과 동일성 (ORDER BY, DISTINCT, GROUP BY, NULL, DESC, 콜레이션) | cubrid-testcases#4667 `cbrd_28360` (2차 Approve), head debug PASS | 충족 |
| 병렬 GROUP BY 워커 런 병합 (8차 수정, 이번 assert 변경) | 기존 TC cbrd_27802, cbrd_27806: head debug PASS | 충족 |

TC 파일은 2차 뒤 바뀌지 않았다(`dd3c2d215a`). private-ex #5379는 bot 초기화 커밋뿐이라 리뷰가 필요 없다.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8906/tla/ovc-px/` (6차 모델, 변경 없음)
- 증분 판정: ebf58b8f0a는 리더/워커 공유 상태를 바꾸지 않는다. 바뀐 것은 병합 트리 하나 안의 `dedup` 필드와 경기 판정이다. claim C1~C5, mutant 5개, 경계, IndInv는 6차 그대로다.
- trace validation 재기록: ebf58b8f0a optdebug tarball `libcubrid.so` `998ba0879c8750ab`, 함수 기준 probe 줄 네 곳이 9e3b1cbd82와 같음을 확인. 수용 4건(ORDER BY LIMIT 120 events, GROUP BY 10, `nk_off` ORDER BY 181, 병합 큐 137), 거부 1건(Combine을 마지막 WMerge 앞으로 옮긴 변조, depth 139에서 멈춤). `nk_off` 기록은 워커 하나가 런 44개를 써서 trace cfg의 `MaxFlush = 40`에 걸렸고(첫 실행 `RESULT: FAILED (1)`, depth 158에서 멈춤), 그 cfg만 `MaxFlush = 48`로 올려 다시 돌렸다. 경계 조정이지 코드 차이가 아니다(8차 기록의 최대는 32).
- 최종: 모델 사본 `.git_ignored_dir/scratch/pr8906/r9/tla/ovc-px-r9`로 `tools/tla/tla-check` 실행 `RESULT: OK` (18 cfg, run dir `.git_ignored_dir/scratch/tla/ovc-px-r9-20261210-171205-909767`, `nk_off` 기록 depth 191에서 수용, Apalache IndInv 636초).

## Runtime Verification

- **빌드**: gha-ci tarball(run 48476858371). head `ebf58b8f0a` debug `libcubrid` `998ba0879c8750ab`, release `87846d6d1c52b0cb`; base `9f39f237da` debug `83ed91ccf0c155ba`, release `94833578b5507d4e`(8차).
- **CTP (head optdebug, `PR=8906`, TC `dd3c2d215a`)**: `just ctp sql _36_guava/cbrd_27802 _36_guava/cbrd_27806 _37_huckleberry/cbrd_28360` PASS 4/4, core 0 (run `sql-20261210T051835Z-269266`). CTP `test_mode`로 워커 런 병합을 지난다(P53).
- **차분 (optdebug CS, 포트 1704/1707)**: 6차 프로브 33개 x {2M, 64K, 병렬}, 3차 25개 x {2M, 64K}, 7차 37개 x {2M, 64K, 병렬}, 8차 8개 x {2M, 64K, 병렬}: develop 출력과 0줄. 9차 프로브(중복을 남기는 ORDER BY 5개와 GROUP BY 2개: 250바이트 공통 접두, 17,005바이트 레코드, 표 전체에 흩어진 중복, DESC, 두 컬럼 키) x {2M, 64K, 병렬}: develop과 0줄. o07·o08 checksum을 고친 재실행(SA): 0줄. assert·core 없음.
- **메모리 검사**: head optdebug `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`: 위 14개 실행 모두 head와 0줄.
- **성능 (release SA, 2M, instructions:u)**: DB r3head9(8차 r3head8과 같은 setup으로 다시 만듦; develop·9e3b1cbd82 값은 8차 r3head8 측정 인용). 같은 DB 대조로 INT는 증분이 거의 닿지 않는데 병합 단계 796 -> 813, 정렬 몫 4,669 -> 4,671로 맞는다. VARCHAR 병합 단계 3회 범위: develop 2,625~2,656, head 2,646~2,696; 런 페이지 포함 develop 3,142~3,172, head 3,026~3,066. 경기 수: `l_comment` 코드가 가른 경기 2,639,719 -> 6,031,978, `sort_ovc_rebase ()` 20,145,733 -> 14,468,100; INT 카운트는 9e3b1cbd82와 같음. 정렬 몫 질의: `select count(*), max(k) from (select k from lineitem where l_orderkey <= 6000000 using index none order by k limit 100000000) t` - `order by` 뺀 같은 질의, 2회 중 최소. 100k 꼴 develop 대비 g300 +0.1%, ps_str +0.7%, ps_rev +0.8%(8차와 같음), 나머지는 줄어듦(c32 -32.5%, url -39.5%, u30 -24.0%).
- **CI**: 작성자 `/run all` 7575699406은 기다리지 않음(P40).
- **재부팅**: 16:35 호스트 재부팅으로 o07/o08 head 재실행, uprobe 카운트, trace 기록이 끊겨 r9/resume.sh로 다시 돌림.
- 스크립트·출력: `.git_ignored_dir/scratch/pr8906/r9/` (dbg/, pf/, trace/, tla/).

## Existing Comments

| 스레드 | 상태 |
|---|---|
| xmilex-git 6차 :5314 (4844198647) / 8차 답글 4856686491 / 작성자 4867711738 | 풀림, 같은 스레드에 확인 답글 |
