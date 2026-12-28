# PR #8906 코드 리뷰 보고서 (2차, 증분)

**PR:** [CUBRID/cubrid#8906](https://github.com/CUBRID/cubrid/pull/8906)
**제목:** [CBRD-28360] Sort on a normalized key: a radix and three-way in-buffer sort on key bytes, NUMERIC compared on its disk bytes, and up to 8 runs per merge
**작성자:** shparkcubrid
**HEAD SHA:** `b937995495c19f2db06638495d42042c08a35975` (develop merge-base `9f39f237da` 그대로). 1차 리뷰는 `e423ca470c` (`PR-8906-report.md`, 2026-12-03 REQUEST_CHANGES 게시). 증분 커밋 4개: `96ff59f25e`, `3b2f49a438`, `b47ee28e00`, `b937995495`
**JIRA:** CBRD-28360 (Improve Function/Performance, Develop) / 하위: CBRD-28356, 28357, 28358, 28359 (5건 모두 2026-12-05 본문 갱신)
**TC PR:** CUBRID/cubrid-testcases#4667 (`tc/pr-8906` `dd3c2d215a`, soheejung-cs Approve 3회) / CUBRID/cubrid-testcases-private-ex#5379 (`87e7c5fb17`, 빈 draft)
**리뷰 일시:** 2026-12-05
**리뷰 범위:** 증분 `e423ca470c..b937995495` (diff 1,913줄, 버퍼 안 정렬 전면 재작성). TLA+는 사용자 지시로 생략
**리뷰 결정:** 엔진 #8906 Request changes (Blocking 2건 인라인 + Non-blocking #1 인라인, top-level에 반영 확인과 `/run rerun 47473171036`). TC #4667 Approve (`t_rep` drop `NIT:` 인라인 1건, 1차 Request changes 해제). private-ex #5379 게시 안 함. CBRD-28359 성능 장비 미측정은 보고서에만 남김(P19). GLOSSARY 추가 없음. (2026-12-05 grill 2라운드 확정)

> **TL;DR** (Blocking): 1차 지적(임시 페이지 +60~82%, 기수 분배, 스택 프레임 등)과 다른 리뷰어 지적은 모두 반영됐고, 8만 행 스필의 임시 페이지는 develop보다 43.6~50.0% 줄었다. 그러나 정규화 키를 레코드에 두지 않고 8바이트 창마다 다시 만들게 바뀌면서, 공통 접두가 긴 문자열 정렬이 develop보다 느려졌다(release, 공통 접두 64바이트 +18.4%, URL형 99바이트 +43.8%, 245바이트 +417.5%). 비교 함수가 필요한 묶음을 heap sort로 정렬해, 앞 키만 정규화되는 정렬도 +39.4%다.

## Summary

- **변경 요약**: 정규화 키(정렬 키를 `memcmp`로 비교할 수 있게 만든 바이트열)를 정렬 레코드에 저장하지 않고, 버퍼 안 정렬이 키 컬럼에서 8바이트씩 다시 만든다(`96ff59f25e`). 고정 길이 스칼라 키만 있는 정렬은 기존 경로로 보낸다. 병합 입력은 8개로 올렸다(`3b2f49a438`). 연속으로 같은 키는 첫 레코드만 정렬하고(`b47ee28e00`), 키 튜플 패딩을 0으로 채운다(`b937995495`).
- **주요 이슈**: (1) 공통 접두 길이의 제곱으로 느는 재인코딩, (2) 비교 함수가 필요한 묶음의 heap sort.
- **확인 필요 사항**: "한 런 안의 정렬 결과는 develop과 같다"는 스펙 문구를 실측(64M 단일 런에서 `DISTINCT` 대표값, 동률 순서 차이)에 맞게 고칠지.

---

## Findings

### Blocking (must fix)

1. `src/storage/external_sort.c:1287`, `src/query/list_file.c:3669` — 공통 접두가 긴 문자열 키에서 버퍼 안 정렬이 develop보다 느리다. `sort_nk_load ()`는 묶음이 8바이트 창(`pfx`, 항목에 담긴 정규화 키 8바이트)을 다 쓸 때마다, 그 창이 걸친 키의 처음부터 다시 인코딩한다. 그래서 공통 접두가 L바이트인 문자열은 레코드마다 L/8번 다시 만들어지고, 매번 앞의 L바이트 가까이를 다시 인코딩한다. 255바이트 이상 압축 문자열은 창마다 `db_private_alloc` 후 문자열 전체를 다시 푼다. 공통 접두가 240바이트를 넘으면 30번 다시 만든 뒤 결국 묶음 전체를 비교 함수로 정렬한다. release, 100,000행, `sort_buffer_size=2M`, 행당 정렬 명령어(`perf stat instructions:u`, 사용자 모드 명령어 수) develop -> head는 다음과 같다. 공통 접두 32바이트 11,606 -> 10,567(-9.0%), 48바이트 13,830 -> 14,247(+3.0%), 64바이트 15,959 -> 18,888(+18.4%), URL형 99바이트 21,496 -> 30,914(+43.8%), 245바이트 31,915 -> 165,168(+417.5%), 압축 300바이트 +213.7%. head URL형 `perf record`에서는 `lang_sort_key_put`이 명령어의 47.35%다. 1차 HEAD는 키를 한 번만 만들었으므로 `96ff59f25e`에서 생긴 회귀다.
```c
	  len = qfile_sort_rec_nk (ctx->key_info, ctx->base[e[i].idx], key, pos, NULL, buf, cap);
```

2. `src/storage/external_sort.c:1426` — `sort_nk_leaf ()`는 17개 이상 묶음을 heap sort로 정렬한다. 정규화 키가 같아 비교 함수가 필요한 묶음(정규화할 수 없는 키가 뒤에 오는 정렬, 240바이트까지 같은 키)에서는 비교 함수 호출이 develop의 병합 정렬보다 많아진다. Floyd sift-down은 힙 한 단계마다 비교를 두 번 한다. release, `ORDER BY s_low (utf8_bin, 값 4개), u (euckr_bin)` 100,000행의 정렬 몫은 1,091.4M -> 1,521.5M(+39.4%)이다. head `perf record`에서는 `sort_nk_sift_down` 6.47%와 비교 경로(`mr_data_cmpdisk_string` 13.82%, `qfile_compare_partial_sort_record` 12.96%, `lang_fastcmp_ko` 7.71%)가 늘었다. 1차 HEAD의 병합 정렬(`5249d6c6f7`)을 `96ff59f25e`가 heap sort로 바꿨다.
```c
      for (i = n / 2 - 1; i >= 0; i--)
	{
	  sort_nk_sift_down (ctx, e, i, n);
	}
```

### Non-blocking (should consider)

1. `src/storage/external_sort.c:1190`, CBRD-28358/28359/28360 본문, PR 본문 Remarks — "한 런 안의 정렬 결과(동률 순서 포함)는 develop과 같다"는 문구가 실측과 다르다. `sort_buffer_size=64M`(런 하나) optdebug CS 서버에서 다음 세 가지가 develop과 달랐다. (a) 정렬된 입력 1,000행에 대한 `SELECT DISTINCT` (`utf8_en_ci`)가 develop의 `'abc7'` 대신 `'Abc7'`을 남긴다. (b) 같은 키의 300행 블록이 떨어져 반복되는 3,000행 `ORDER BY g`가 블록 순서를 다르게 낸다. (c) 역순 입력의 동률 순서가 다르다. SQL은 동률 순서와 대표값을 정하지 않으므로 결함은 아니다(P11). 스펙과 코드 주석에 "한 런 안에서도 동률 순서와 `DISTINCT` 대표값이 바뀔 수 있음"을 적어야 한다.
2. TC `sql/_37_huckleberry/cbrd_28360/cases/cbrd_28360.sql:194` — `t_rep`이 첫 줄 `drop table if exists t_nk, t_runs;`에 빠져 있다(QA 규칙 `sql/rules/writing-rules.md` Cleanup). 앞선 실행이 `t_rep`을 남기면 `create table t_rep`이 실패해 답안이 달라진다.

## JIRA -> Engine PR

5건 본문(12-05 갱신)과 코멘트를 HEAD `b937995495` 및 실측과 대조했다. `design.md`/`test.md` 첨부는 여전히 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| CBRD-28356: NUMERIC 디스크 바이트 비교, TPC-H 22개 명령어 증가 없음 | 1차와 같은 구현. 작성자 재측정(두 빌드 번갈아 5회): 합계 -0.2%, Q20 +0.2%, Q11 +1.7%(develop 반복 범위 안) | 충족 (작성자 실측) |
| CBRD-28357: 정규화 키 생성, 부분 정규화, 240바이트 상한, 레코드 미저장, 고정 길이 스칼라 키 제외 | `list_file.c` 구현, 본문 Specification Changes에 반영. 차분 질의 결과 집합 0건 차이 | 충족 |
| CBRD-28357/28358/28360 AC: INT/NUMERIC/VARCHAR/3컬럼 행당 명령어 감소 | 작성자 실측 NUMERIC -46.6%, 3컬럼 -15.9%, VARCHAR -5.8%, INT -0.7%(정규화 안 함). 무작위 md5 키 재현 -28.5% | 충족 |
| CBRD-28358: 키 앞 8바이트 캐시, 공통 접두 건너뛰기, 분배와 분할 상호 전환 | `sort_nk_distribute ()`가 `pfx`만 읽고 `clz`로 공통 바이트를 건너뜀. 창 재생성이 키 처음부터라 공통 접두 48바이트부터 develop보다 느림 | 부분 (Blocking #1) |
| CBRD-28358: 버퍼 안 정렬 결과(동률 순서 포함) 불변, 중복 제거 때 마지막 슬롯만 남김 | 64M 단일 런에서 `DISTINCT` 대표값, 동률 순서가 develop과 다름 | 미충족 (Non-blocking #1, 스펙 문구 정정) |
| CBRD-28358/28360: 비교 호출 수 감소 | 작성자 실측 행당 22.1 -> 8.6, 23.9 -> 12.2, 14.7 -> 3.9 | 충족 (작성자 실측) |
| CBRD-28359: 병합 입력 8, 임시 페이지 감소, 승자 트리와 병합 정규화 키 제외를 스펙에 기록 | `SORT_MAX_HALF_FILES 8`, `static_assert`. 8만 행 `ORDERBY page` 2,660 -> 1,500, 2,326 -> 1,166, 2,010 -> 1,006 | 충족 |
| CBRD-28359 AC: 전용 성능 장비 시간 측정 | JIRA 코멘트에 "아직 하지 않았습니다" | 부분 |
| CBRD-28360: 결과 행 집합 불변 | CI `test_sql`/`test_sql_by_cci`/`test_medium` pass, 차분 결과 집합 0건 차이 | 충족 |

**JIRA -> Engine PR 판정:** 부분 (공통 접두 문자열 회귀, 단일 런 동률 문구 불일치, 성능 장비 미측정).

## TC PRs

대상: `CUBRID/cubrid-testcases#4667` (`cbrd_28360.sql` 206줄, `.answer`/`.answer_cci` 각 1,815줄), `CUBRID/cubrid-testcases-private-ex#5379` (변경 없음).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 전 타입, 콜레이션(`utf8_tr_cs`, `binary`, TZ 포함), NULL, DESC 순서 | Case 1 25개 `LAG` 검사, Case 2 | 충족 |
| 정규화 키가 중간에서 끝나는 정렬(`euckr_bin`, `BIT`) | Case 1 `int then euckr`, Case 2 마지막 질의 | 충족 |
| `DISTINCT`/`GROUP BY`/`ROLLUP`/분석 함수/`MEDIAN` | Case 4, 5 (ROLLUP `order by i, e, 3`) | 충족 |
| 다중 런 병합, `SORT_ELIM_DUP` 버퍼 재사용 | Case 6 (8만 행, 런 5개, DISTINCT 재사용 2회) | 충족 |
| 연속 동일 키(255건 초과 런 분할 포함) | Case 8 (300건 블록 20개) | 충족 |
| 240바이트 초과, 압축 문자열 | Case 1 `long`, `compressed desc` | 충족 |

TC 파일 검토: 1차 지적(헤더 `;`, 병합 입력 문구, 누락 케이스)과 soheejung-cs 6건이 모두 반영됐다. CI run `47473171036`의 `test_sql`/`test_sql_by_cci`가 `dd3c2d215a`로 통과했다. 남은 것은 `t_rep` 선행 drop 누락(Non-blocking #2) 하나다.
**TC 판정:** 충족 (사소한 정리 1건).

## TLA+ Verification

미완 (사용자 지시로 이번 증분 리뷰에서 생략). 1차 모델 `.claude/review/PR-8906/tla/nk-sort`(`RESULT: OK`, HEAD `e423ca470c`)는 이번 HEAD의 레코드당 예약 슬롯 1개, `otherbase` 겹침, 런 접기/펼치기, 창 재생성을 반영하지 않는다. 이번 HEAD에 대한 `RESULT:` 줄은 없다.

## Runtime Verification

- **gha-ci run `47473171036`** (HEAD `b937995495`, `tc/pr-8906` `dd3c2d215a` / private-ex `87e7c5fb17`): build debug/release, `test_sql`(17,966건), `test_sql_by_cci`, `test_medium`(975건) pass. `test_shell`(3,769건) 실패 3건, 모두 flake. 최근 250개 run 중 `cbrd_27494.sh`는 develop run 8개(merge-base `9f39f237da` 포함)와 다른 PR run 2개, `cbrd_28270.sh`는 develop run 2개와 다른 PR run 2개, `cbrd_27179.sh`(CDC)는 다른 PR run 1개에서도 실패했다. `cbrd_27179.sh` 코어는 checkpoint 데몬의 `vacuum_produce_log_block_data` assert이고 정렬 프레임이 없다. `/run rerun 47473171036` 대상이다.
- **빌드**: CI tarball base `9f39f237da` (optdebug `libcubrid.so` sha256 `83ed91ccf0c1...`, release `94833578b550...`), head `b937995495` (optdebug `57a1274c28d8...`, release `44adcc6bb077...`).
- **차분 (optdebug CS 서버, 포트 1708/1709, `sort_buffer_size=2M`, 직렬)**: 1차 25개 질의 + 새 경로 18개(정렬된 입력과 역순 입력의 동률, `DISTINCT` 대표값, 255건 초과 연속 동일 키, 부분 정규화 키). 결과 집합 차이 0건. 동률 순서·대표값이 다른 질의 7개(q27, q27b, q28b, q28c, q29, q29e, q29s). `sort_buffer_size=64M`(런 하나)로 다시 돌려도 같은 7개, 같은 줄 수(836줄)가 다르다.
- **메모리 검사**: head optdebug, `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`, `parallelism=4`: 크래시·assert 없음, 직렬 head와 결과 차이 0줄.
- **게시용 재현 (독립 1,000행 `m1`, `sort_buffer_size=64M`, optdebug CS)**: `select distinct gci from (select gci, id from m1 order by gci, id limit 100000000) a` 결과 11행 중 1행이 다르다(diff 2줄). develop `'abc7'`, head `'Abc7'`.
- **성능 (release SA, 100,000행, `sort_buffer_size=2M`, 질의 5회 묶음, 3회 최솟값, 정렬 없는 대조 질의를 뺀 값)**: Blocking #1/#2의 수치. 대조로 무작위 md5 키는 -28.5%, 공통 접두 8바이트 -26.3%, 16바이트 -21.9%.
- **스필 임시 페이지 (`SHOW TRACE`, 8만 행)**: `ORDERBY page` 2,660 -> 1,500, 2,326 -> 1,166, 2,326 -> 1,166, 2,010 -> 1,006.
- **스택 프레임 (`objdump -d`, head release)**: `sort_nk_sort` `sub $0x88,%rsp`(136바이트, 재귀), `sort_nk_distribute` `0x1800`, `sort_nk_load` `0x538`(둘 다 재귀 안 함).

## Existing Comments

1차 이후 답변 상태. 미답변 top-level 코멘트는 없다.

| 출처 | 요지 | 상태 |
|---|---|---|
| xmilex-git 인라인 7건 + top-level 4건 (1차) | 임시 페이지, 기수 분배, 스택, `otherbase` 공유, zeros 루프, include, 매직 넘버, CBRD-28359, 스펙, 비교 횟수, Q20 | 모두 답변, `96ff59f25e`/`3b2f49a438`에서 반영 확인 |
| jongmin-won 인라인 2건 | `sort_validate ()` 무효, NUMERIC 헤더 자릿수 | 반영 (`cmp_fn` 이웃 검사 루프, `h[1] & 0x7F` + 범위 검사) |
| youngjinj issue 코멘트 | INT 단일 키 ORDER BY +13~20% | 반영 (고정 길이 스칼라 키 제외) |
