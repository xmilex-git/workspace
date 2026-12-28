# PR #8906 코드 리뷰 보고서 (3차, 증분)

**PR:** [CUBRID/cubrid#8906](https://github.com/CUBRID/cubrid/pull/8906)
**제목:** [CBRD-28360] Sort on a normalized key: a radix and three-way in-buffer sort on key bytes, NUMERIC compared on its disk bytes, and up to 8 runs per merge
**작성자:** shparkcubrid
**HEAD SHA:** `b63d1de85538710a5d1b8ac5cbd530a29c3248be` (develop merge-base `9f39f237da` 그대로). 2차는 `b937995495` (`PR-8906-report-r2.md`, 2026-12-05 REQUEST_CHANGES). 증분 커밋 1개 `b63d1de855` (diff 794줄)
**JIRA:** CBRD-28360 (Improve, Develop) / 하위 CBRD-28356, 28357, 28358, 28359 (28358/28359/28360 본문 12-07 갱신)
**TC PR:** CUBRID/cubrid-testcases#4667 (`tc/pr-8906` `dd3c2d215a`, 2차 이후 변경 없음) / CUBRID/cubrid-testcases-private-ex#5379 (`87e7c5fb17`, 빈 draft)
**리뷰 일시:** 2026-12-07
**리뷰 범위:** 증분 `b937995495..b63d1de855`, 그리고 이 PR이 줄이려던 정렬 비용(행당 정렬 명령어, 행당 비교 횟수, 병합 입력 수)을 600만 행 정렬로 다시 잰 결과
**리뷰 결정:** 엔진 #8906 Request changes, 2026-12-07 게시(review 6218195378, commit `b63d1de855`, 인라인 4건: :2100 Blocking #1, :2209 Blocking #2, :1722 Non-blocking #1, :76 Non-blocking #2). TC #4667 새 리뷰 없음(2차 Approve 유지, 변경 없음). private-ex #5379 게시 안 함. 심각도와 이벤트는 리뷰 세션 판단(P41), grill 없음(오케스트레이터 지시).

> **TL;DR** (Blocking): 2차 Blocking 두 건 중 비교 함수가 필요한 묶음의 heap sort는 풀렸고(-2.3%), 묶음 전체가 공유하는 긴 접두(32~99바이트)도 develop보다 18~29% 빨라졌다. 그러나 접두 확대가 1,024개 이상 묶음의 기수 분배 경로에만 걸려, 도메인 30개로 나뉜 URL형 키는 행당 정렬 명령어가 develop의 2배(+99.3%)이고, 이미 정렬된 입력도 정규화 키를 먼저 만드느라 +9~20%다. 600만 행에서는 NUMERIC 정렬 몫이 절반(-53.8%)이 됐지만 INT -0.9%, VARCHAR -4.9%에 그쳤고, 남은 비교 호출(행당 9.4~10.5번)은 대부분 병합 단계에서 나온다.

## Summary

- **변경 요약**: 공유 접두가 긴 묶음의 창을 8 -> 64 -> 248바이트로 넓혀 만들고(`sort_nk_reload`), 비교 함수가 필요한 구간을 8바이트 항목 병합 정렬로 바꾸고(`sort_nk_cmp_range`), 압축 문자열을 필요한 만큼만 풀고, MEDIAN 캐스트 실패 때 debug 검증을 건너뛴다.
- **주요 이슈**: (1) 3분할 경로가 `span`을 0으로 되돌려 17~1,023개 묶음의 긴 접두는 여전히 키 처음부터 8바이트마다 다시 만든다. (2) 정렬된 입력에서 창을 먼저 만든다.
- **확인 필요 사항**: 비교 함수만으로 정렬하는 구간이 `sort_run_sort ()`보다 비교를 58% 더 부르는 입력이 있고, 병합 입력 8개로 INT 정렬의 비교 호출이 +6.1% 늘어 CBRD-28358 AC 문구와 어긋난다.

---

## Findings

### Blocking (must fix)

1. `src/storage/external_sort.c:2100`, `:2086` — 공유 접두 확대가 3분할 경로에서 꺼진다. `sort_nk_sort ()`는 묶음이 8바이트 창을 다 공유하면 기수 분배 경로(`SORT_NK_RADIX_MIN` 1,024개 이상)에서는 `span = SORT_NK_SPAN_NEXT (span)`으로 넓히지만, 3분할 경로는 같은 창을 공유하는 부분(`part_d[1] = win + 8`)을 `span = 0`으로 넘긴다. 그래서 17~1,023개 묶음은 `sort_nk_reload ()`가 늘 `sort_nk_load ()`로 8바이트씩, 그때마다 키 처음부터 다시 인코딩한다. release SA, 100,000행, `sort_buffer_size=2M`, 행당 정렬 명령어(`perf stat instructions:u`, 정렬 질의 - 정렬 없는 질의) develop -> head: `'https://www.site' || mod(k*7,30) || '.com/' || repeat('path/',15) || md5(k)` 17,029 -> 33,945(+99.3%), `lpad(mod(k*7,30),4,'0') || repeat('/',96) || md5(k)` 16,685 -> 31,449(+88.5%), 같은 꼴 300종 12,973 -> 31,316(+141.4%). head `perf record`에서 `lang_sort_key_put`이 54.04%다. 묶음 전체가 접두를 공유하는 URL형(`'https://www.example.com/' || repeat('path/',15) || md5(k)`)은 21,499 -> 15,197(-29.3%)이므로, 차이는 묶음 크기에서만 난다.
```c
	e += part_s[big];
	n = part_n[big];
	depth = part_d[big];
	span = 0;
```

2. `src/storage/external_sort.c:2209` — 이미 정렬된 입력이 develop보다 느리다. `sort_nk_run_sort ()`는 런마다 모든 레코드의 8바이트 창을 `sort_nk_load ()`로 만든 뒤에 오름차순·역순 검사를 하고, 창이 이웃을 가르지 못하면 비교 함수도 부른다. 같은 조건 행당 정렬 명령어 develop -> head: `lpad(k,12,'0')`(삽입 순서) 3,879 -> 4,641(+19.6%), 역순 3,768 -> 4,515(+19.8%), `k/100.0` NUMERIC(12,2) 3,945 -> 4,311(+9.3%). 버퍼 안 비교 호출은 두 빌드가 99,996번으로 같으므로(bpftrace, 질의 1개), 늘어난 몫은 창 만들기와 같은 키 검사다. develop의 `sort_run_find ()`는 같은 입력을 비교 n-1번으로 끝낸다.

### Non-blocking (should consider)

1. `src/storage/external_sort.c:1722` — "비교 함수 호출 수를 `sort_run_sort ()`만큼"이라는 주석과 PR 본문이 입력에 오름차순 구간이 있을 때 맞지 않는다. `sort_nk_merge_sort ()`는 절반을 고정 위치에서 나누는 top-down 병합이라, `sort_run_find ()`처럼 자연 런을 찾아 쓰지 못한다. `repeat('a',245) || lpad(mod(k*7919,1000003),9,'0')`(254바이트, 압축 안 됨, 정규화 키 240바이트까지 같음, 약 126행마다 오름차순 구간)에서 버퍼 안 비교 호출이 685,070 -> 1,085,337(+58.4%), 병합 단계가 553,150 -> 720,792(+30.3%)이고, 행당 정렬 명령어는 31,916 -> 46,344(+45.2%)다. 2차 인라인 표의 "245바이트" 행은 이 모양이었는데 표 머리에 `repeat('x', N) || md5(k)` 꼴이라고 잘못 적었다(작성자는 그 설명대로 277바이트 압축 문자열로 재서 -29.3%를 얻음).
2. `src/storage/external_sort.c:76` (`SORT_MAX_HALF_FILES 8`), CBRD-28358 AC — 병합 입력을 8개로 올리면서 다음 머리를 정렬 리스트에 선형으로 끼우는 방식(`sort_exphase_merge ()`의 `sr_list`)은 그대로라, 병합 단계 비교 호출이 늘었다. 600만 행 행당(bpftrace로 `sort_run_sort ()` 안/밖 분리) 병합 단계 develop -> head: INT 6.43 -> 7.71, NUMERIC 7.41 -> 9.42, VARCHAR 8.42 -> 10.45. INT는 정규화 키를 쓰지 않아 버퍼 안 호출이 86,939,184번으로 같으므로 전체가 20.91 -> 22.19(+6.1%)로 늘었다. CBRD-28358 AC "레코드 비교 함수 호출이 줄어듦(행당 21~22번)"과 어긋나므로, AC·스펙에 INT 정렬의 예외를 적거나 병합 비교를 줄이는 후속 이슈를 두는 편이 맞다. 행당 정렬 명령어(INT -0.9%)와 trace `page`(-24.3%)는 줄었다.

## 정렬 비용 목표 대비 (600만 행, CUBRID 수치)

lineitem 6,001,215행, release SA, `sort_buffer_size=2M`, 직렬, 행당 = (정렬 질의 - `ORDER BY`만 뺀 질의) / 행 수. 목표 수준은 CUBRID 수치로만 적는다.

| 항목 | 목표 수준 | develop -> head | 판정 |
|---|---|---|---|
| NUMERIC 디스크 바이트 비교 | NUMERIC 정렬 몫이 INT 수준 + 비교 함수 차이(행당 6,500 이하) | 11,193 -> 5,171 (-53.8%) | 달성 |
| 정규화 키 + memcmp | 다섯 경우 모두 감소, 3컬럼 행당 6,000 이하 | INT 5,281 -> 5,235, VARCHAR 8,483 -> 8,069, 3컬럼 9,197 -> 7,199, 넓은 행 21,646 -> 15,088 | 부분 (모두 감소, 3컬럼 미달) |
| 버퍼 안 정렬: 정렬 몫 | INT·NUMERIC·VARCHAR 행당 3,000 이하 | 5,235 / 5,171 / 8,069 | 미달 |
| 버퍼 안 정렬: 비교 호출 | 레코드 비교 행당 5번 이하 | 버퍼 안: NUMERIC 14.62 -> 0.04, VARCHAR 14.37 -> 1.86, INT 14.49 그대로 / 전체: 9.46, 12.31, 22.19, 3컬럼 3.23 | 버퍼 안은 달성(INT 제외), 전체는 병합 단계 때문에 미달 |
| 버퍼 안 정렬: 정렬된 입력 | develop의 선형 처리 유지 | +9.3~+19.8% | 미달 (Blocking #2) |
| 병합 | 입력 수 상향, 병합 비교를 정규화 키로, 선택 트리, page 감소, 성능 장비 시간 | 4 -> 8, 비교 함수 그대로(스펙에 "하지 않음"), 선형 리스트, page INT -24.3%·NUMERIC -27~-29%·VARCHAR -34~-42%(2회), 시간 미측정 | 부분 |

남은 비용은 병합 단계에 몰려 있다. head VARCHAR 600만 행 `perf record`에서 비교 경로(`lang_fastcmp_byte` 19.10%, `qfile_compare_all_sort_record` 5.22%, `mr_data_cmpdisk_string` 5.07%)가 질의의 29.4%이고 창 만들기(`lang_sort_key_put` 4.27%, `sort_nk_load` 1.58%)는 약 6%다. 비교 호출의 85%(10.45 / 12.31)가 병합 단계다.

## JIRA -> Engine PR

5건 본문(12-07)과 코멘트를 HEAD `b63d1de855` 및 실측과 대조했다. `design.md`/`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| CBRD-28356: NUMERIC 정렬 몫 감소, 결과 불변, TPC-H 22개 명령어 증가 없음 | 600만 행 -53.8%. 차분 결과 0줄 차이. TPC-H는 작성자 실측(번갈아 5회, 합계 -0.2%) | 충족 |
| CBRD-28357: INT/NUMERIC/VARCHAR/3컬럼 정렬 몫 감소 | -0.9% / -53.8% / -4.9% / -21.7% | 충족 (INT·VARCHAR 감소 폭 작음) |
| CBRD-28357/28358: 결과 불변(동률 순서 포함) | 스펙을 "한 런 안에서도 동률 순서·대표값이 다를 수 있음"으로 정정(코드 주석, 28358 본문, PR 본문) | 충족 (2차 Non-blocking #1 반영) |
| CBRD-28358: 레코드 비교 호출 감소(행당 21~22번) | NUMERIC 22.03 -> 9.46, VARCHAR 22.79 -> 12.31, 3컬럼 14.63 -> 3.23, INT 20.91 -> 22.19 | 부분 (Non-blocking #2) |
| CBRD-28358: 키 앞부분 캐시, 공통 접두 건너뛰기 | 묶음 전체 공유 접두는 -18~-29%. 17~1,023개 묶음은 +88~+141% | 부분 (Blocking #1) |
| CBRD-28358: 정렬된 입력 한 번 훑고 끝내기(PR 본문) | 훑기는 하지만 창을 먼저 만들어 +9~+20% | 부분 (Blocking #2) |
| CBRD-28359: 병합 단계 수·임시 페이지 감소, 시간 비증가(성능 장비) | trace `page` 다섯 정렬 모두 감소(2회). `ioread`는 같은 빌드에서도 실행마다 2~3배 달라 판정 불가. 성능 장비 시간 미측정(작성자 코멘트) | 부분 |
| CBRD-28360: 다섯 키 정렬 몫 감소, 비교 호출 감소, 결과 불변 | 다섯 키 모두 감소, INT 비교 호출만 증가, 결과 0줄 차이 | 부분 |

**JIRA -> Engine PR 판정:** 부분 (작은 묶음의 긴 접두, 정렬된 입력, INT 비교 호출, 성능 장비 미측정).

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 전 타입·콜레이션·NULL·DESC 순서, 부분 정규화, `DISTINCT`/`GROUP BY`/분석 함수/`MEDIAN`, 다중 런, 연속 동일 키, 240바이트 초과·압축 문자열 | 2차와 같은 `cbrd_28360.sql` Case 1~8 | 충족 |
| `b63d1de855` 경로(접두 확대, 비교 함수 구간 병합, 압축 문자열 부분 해제) | TC 변경 없음. 리뷰 probe 25개로 확인(아래) | 충족 (리뷰 실행) |

`tc/pr-8906`(`dd3c2d215a`)은 2차 이후 그대로다. head optdebug로 `cbrd_28360`을 다시 돌려 통과했다. 2차 `NIT`(`t_rep` 선행 drop)는 답이 없다(Existing Comments). 다바이트 압축 문자열이 잘리는 경로는 TC에 없고 리뷰 probe에서만 돌렸다(P19, 게시 안 함).
**TC 판정:** 충족 (2차 Approve 유지).

## TLA+ Verification

해당 없음. 증분은 한 정렬 스레드의 런 버퍼 안 항목 배열(`sort_nk_cmp_range ()`의 8바이트 항목 변환과 작업 공간), 스택 버퍼(`sort_nk_reload ()`, `qfile_sort_nk_put_string ()`의 `part`)와 비교 순서만 바꾼다. 스레드나 트랜잭션이 공유하는 상태, latch·lock 순서, 작업자와 leader 사이 전달은 바뀌지 않는다(P39). 1차 모델 `.claude/review/PR-8906/tla/nk-sort`(`RESULT: OK`, `e423ca470c`)는 순차 의미 모델이며 이번 head를 반영하지 않는다.

## Runtime Verification

- **빌드**: gha-ci tarball. base `9f39f237da` (optdebug `libcubrid.so` sha256 `83ed91ccf0c155ba...`, release `94833578b5507d4e...`), head `b63d1de855` (optdebug `345babf87146faf3...`, release `2ae78e622d87e101...`).
- **차분 (optdebug CS, 포트 1713/1714, `sort_buffer_size=2M`, 40,000행)**: 새 경로 25개 질의(공유 접두 64·99·254바이트, 압축 300바이트, 17~1,023개 묶음의 긴 접두, 압축 한글 `utf8_bin`·`utf8_en_ci`, 압축 뒤 공백, 부분 정규화 ASC/DESC/NULL, `GROUP BY`/`DISTINCT`, 분석·집계 `MEDIAN`, `PERCENTILE_CONT`, MEDIAN 캐스트 실패). 출력 순서 체크섬(`sum(rownum * crc32(key))`)까지 base와 0줄 차이. optdebug의 정렬 뒤 이웃 검사, `sort_nk_cmp_recs ()` 부호 검사, `sort_nk_reload ()` 창 검사 assert 없음. MEDIAN 캐스트 실패는 develop과 같은 오류다.
- **메모리 검사**: head optdebug CS, `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`: 같은 25개 질의 0줄 차이, core·assert 없음.
- **TC**: `just ctp sql _37_huckleberry/cbrd_28360`, `PR=8906`, head optdebug(`11.5.0.3214-b63d1de`): PASS 1/1, core 0 (run `sql-20261207T080048Z-4017933`).
- **성능 (release SA, 100,000행, 질의 5개 묶음 3회 최솟값)**: 32·48·64바이트 공유 접두 -18.1%/-23.2%/-25.0%, URL형 -29.3%, 무작위 md5 -26.9%, 부분 정규화 -2.3%, 압축 300바이트 +0.6%, 나머지는 Findings의 수치.
- **600만 행**: lineitem SF1 (`l_orderkey <= 6000000`, 6,001,215행), 두 빌드 각 2회 최솟값. 비교 호출은 uprobe(`qfile_compare_all_sort_record`, `qfile_compare_partial_sort_record`)와 bpftrace(`sort_run_sort` 안/밖). trace는 CS 서버에서 2회: `page` INT 115,125 -> 87,132(두 번 같음), NUMERIC 106,904/104,054 -> 75,838/76,502, VARCHAR 161,188/167,751 -> 106,162/97,105.
- 측정 방식: 두 빌드 모두 SA라 develop 값은 CS로 잰 JIRA 기준값과 다르다(NUMERIC 11,193 대 10,649). 판정은 같은 방식의 develop/head 비로 했다.

## Existing Comments

| 출처 | 요지 | 상태 |
|---|---|---|
| xmilex-git 2차 인라인 3건 (엔진) | 창 재생성, heap sort, 단일 런 문구 | 작성자 답변. heap sort·문구는 반영 확인, 창 재생성은 Blocking #1로 남음 |
| youngjinj 인라인 (MEDIAN assert) | debug 빌드 assert | 작성자 반영, youngjinj 확인 답글 |
| xmilex-git TC #4667 `NIT` (`t_rep`) | 선행 drop 누락 | 답 없음. 새로 게시하지 않음 |
