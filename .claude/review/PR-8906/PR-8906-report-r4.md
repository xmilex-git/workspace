# PR #8906 코드 리뷰 보고서 (4차, 목표 대비 추가 리뷰)

**PR:** [CUBRID/cubrid#8906](https://github.com/CUBRID/cubrid/pull/8906)
**제목:** [CBRD-28360] Sort on a normalized key: a radix and three-way in-buffer sort on key bytes, NUMERIC compared on its disk bytes, and up to 8 runs per merge
**작성자:** shparkcubrid
**HEAD SHA:** `b63d1de85538710a5d1b8ac5cbd530a29c3248be` (3차와 같음, 3차 리뷰 뒤 새 커밋·코멘트 없음)
**JIRA:** CBRD-28360 / 하위 CBRD-28356, 28357, 28358, 28359
**TC PR:** CUBRID/cubrid-testcases#4667 (`dd3c2d215a`, 변경 없음) / CUBRID/cubrid-testcases-private-ex#5379 (빈 draft)
**리뷰 일시:** 2026-12-07
**리뷰 범위:** 코드 변경 없음. 이 PR이 줄이려던 정렬 비용의 목표 수준(행당 정렬 몫 3,000 안팎, 3컬럼 6,000 이하, 행당 비교 함수 호출 5번 아래, NUMERIC 6,500 이하)을 head에서 단계별로 나눠 잰 결과
**리뷰 결정:** 엔진 #8906 Request changes, 2026-12-07 게시(review 6218827505, commit `b63d1de855`, 인라인 4건: list_file.c:3274, :3456, external_sort.c:1292, list_file.c:3628 = 아래 Blocking 1~4). 3차 본문의 "병합 정규화 키 비교는 후속 이슈로" 제안과 3차 :76 인라인의 "AC에 INT 예외를 적는" 제안은 거두고 이 PR 범위로 요청한다(사용자 지시 2026-12-07). grill 없음(오케스트레이터 지시). TC 리뷰 없음.

> **TL;DR** (Blocking): NUMERIC 비교 목표만 닿았다(11,193 -> 5,171). 남은 비교 비용은 병합 단계에 몰려 있다. VARCHAR는 병합 비교 함수가 행당 2,651로 정렬 모듈 몫의 41%이고, 머리마다 앞 8바이트를 드는 방식으로는 그 비교의 9.5%만 가려진다. INT는 정규화 키에서 빠져 develop 경로 그대로다. 키 앞부분을 만드는 비용(NUMERIC 567, VARCHAR 846, 3컬럼 853)이 버퍼 안 정렬에서 가장 크다.

## Summary

- **변경 요약**: 3차와 같은 head. 4차는 목표별 측정과 남은 차이를 코드 자리에 붙인다.
- **주요 이슈**: (1) 병합이 정규화 키를 쓰지 않는다. (2) 고정 길이 스칼라 키를 정규화 키에서 뺐다. (3) 창을 다시 만들 때 키 처음부터 다시 인코딩한다. (4) NUMERIC 창이 cap을 넘는 바이트까지 계산한다. (5) 3컬럼은 행마다 창을 두 번 만든다.
- **확인 필요 사항**: INT·VARCHAR는 비교와 창 비용을 모두 없애도 4,129 / 4,155가 남는다. 3,000 안팎에 닿으려면 출력 튜플, 병합 루프, 파생 테이블 리스트 쓰기 몫까지 이 PR이 다뤄야 한다.

---

## Findings

### Blocking (must fix)

1. `src/query/list_file.c:3274` — 병합은 정규화 키 없이 `cmp_fn`과 선형 끼우기로 비교한다. 병합 단계 비교 함수의 행당 호출과 명령어는 develop -> head로 INT 6.43/390 -> 7.71/523, NUMERIC 7.41/2,801 -> 9.42/1,628, VARCHAR 8.42/2,221 -> 10.45/2,651이고, 3컬럼은 955 -> 820이다. VARCHAR는 이것이 정렬 모듈(`sort_listfile`) 안 6,434의 41%다. 실제 `l_comment` 값으로 head 병합(런 253개, 입력 8개)을 흉내 냈다. 선형 끼우기는 행당 9.48번 비교하고, 머리마다 앞 8바이트를 들고 가를 수 있는 비교는 9.5%다. loser tree에 offset-value code를 쓰면 8.00번이고, 코드가 가르는 몫은 1바이트 값 62.0%, 2바이트 값 68.9%다. 남는 2.49번은 같은 접두 뒤 평균 3.7바이트만 본다.
2. `src/query/list_file.c:3456` — `costly` 조건이 고정 길이 스칼라 키만 있는 정렬을 정규화 키에서 뺀다. 그래서 INT 정렬은 develop의 `sort_run_sort ()`를 그대로 쓰고 입력만 8개가 됐다. INT 정렬 몫은 5,281 -> 5,235, 비교 호출은 20.91 -> 22.19다. 버퍼 안 몫은 1,141이고 그중 비교 함수가 583이다. 같은 head에서 `order by l_partkey, l_comment`(INT 뒤 문자열 키라 정규화 키를 탐)는 버퍼 안 몫이 868(키 앞부분 458)이고 버퍼 안 비교 함수 몫이 2다.
3. `src/storage/external_sort.c:1292` — VARCHAR 정렬 몫이 8,483 -> 8,069(-4.9%)에 그친다. 버퍼 안 비교 함수 몫은 2,155 -> 417로 줄었지만, 키 앞부분 만들기 846과 정규화 키 정렬 462(develop 나머지 272)가 더해지고 병합 비교가 +430 늘었다. 창은 행당 1.58번 만든다. 처음 창은 6,001,215번에 한 번 463 명령어, 다시 만드는 창은 3,504,022번에 한 번 656 명령어다. 이 줄이 창이 걸친 키의 처음부터 cap까지 다시 인코딩하기 때문이다(문자열 키 하나면 늘 문자열 처음부터).
4. `src/query/list_file.c:3628` — NUMERIC 창은 cap이 8이어도 계수 20바이트를 다 계산하고 쓴다. 바이트마다 `QFILE_SORT_NK_PUT`의 cap 검사가 돈다. NUMERIC 창 만들기는 행당 1번, 567 명령어로 버퍼 안 정렬 1,042의 54%다. srcline 상위는 :3628-3629와 계수 곱셈(`qfile_sort_nk_scale_numeric`)이다. 3컬럼은 창을 행당 2.00번(12,002,272번) 만들어 853이다. 앞 두 CHAR(1) 키가 첫 창 8바이트를 다 쓰고 조합이 4개뿐이라 모든 레코드가 DATE 창을 다시 만든다. 3컬럼 정렬 몫은 7,199로 6,000 기준보다 1,199 크다.

## 정렬 비용 목표 대비 (600만 행, 단계별)

lineitem 6,001,215행, release SA, `sort_buffer_size=2M`, 직렬. 행당 = 정렬 질의 - `ORDER BY`만 뺀 질의, `perf record -e instructions:u -c 10000000 --call-graph dwarf,32768`. release는 `sort_inphase_sort`/`sort_exphase_merge`가 `sort_listfile`에 인라인되어, 단계는 부르는 함수로 나눴다(`sort_run_sort` 아래 = 버퍼 안, 그 밖 비교 함수 = 병합).

| 단계 (head, develop) | INT | NUMERIC | VARCHAR | 3컬럼 |
|---|---|---|---|---|
| 정렬 몫 (perf stat) | 5,235 (5,281) | 5,171 (11,193) | 8,069 (8,483) | 7,199 (9,197) |
| 버퍼 안: 비교 함수 | 583 (605) | 5 (5,381) | 417 (2,155) | 2 (2,423) |
| 버퍼 안: 키 앞부분 만들기 | - | 567 | 846 | 853 |
| 버퍼 안: 그 밖 | 558 (530) | 470 (153) | 462 (272) | 570 (410) |
| 병합: 비교 함수 | 523 (390) | 1,628 (2,801) | 2,651 (2,221) | 820 (955) |
| 정렬 레코드 만들기 | 338 | 370 | 372 | 675 |
| 출력 튜플 (`qexec_ordby_put_next`) | 807 | 873 | 818 | 1,001 |
| 런·페이지 쓰기/읽기 | 263 | 297 | 363 | 490 |
| `sort_listfile` 자체 (병합 루프) | 540 | 322 | 505 | 357 |
| 정렬 모듈 밖 추가 (파생 테이블 리스트 쓰기 등) | 1,611 | 632 | 1,624 | 2,284 |
| 비교 함수 호출/행 | 22.19 (20.91) | 9.46 (22.03) | 12.31 (22.79) | 3.23 (14.63) |
| 런 수 | 162 (162) | 186 (162) | 252 (229) | 301 (278) |

| 목표 | 판정 |
|---|---|
| NUMERIC 디스크 바이트 비교 (6,500 이하) | 달성 (5,171, 병합 비교 한 번 378 -> 173 명령어) |
| 정규화 키 memcmp (다섯 경우 감소, 3컬럼 6,000 이하) | 미달 (3컬럼 7,199, Blocking #4) |
| 버퍼 안 정렬 (INT·NUMERIC·VARCHAR 3,000 안팎) | 미달 (Blocking #2~#4, 3차 Blocking 1·2) |
| 비교 호출 행당 5번 아래 | 미달 (3컬럼만 3.23, Blocking #1·#2) |
| 병합 (정규화 키 비교, 입력 수, 선택 방식) | 부분: 입력 8개만 (Blocking #1) |

비교 함수와 키 앞부분 몫을 모두 없애도 INT 4,129, VARCHAR 4,155가 남는다. 남는 몫은 출력 튜플 807/818(그중 `orderby_num()` 조건 `eval_pred` 352/300), 병합 루프 540/505, 레코드 만들기 338/372, 페이지 263/363, 정렬 모듈 밖 1,611/1,624(`qexec_end_one_iteration` 980/2,075 등, develop과 같음)다. NUMERIC은 병합과 창 몫을 없애면 2,971이다.

## JIRA -> Engine PR

3차 표 그대로(`PR-8906-report-r3.md`). 바뀐 판정 없음. CBRD-28359 AC "실행 시간이 늘지 않음(성능 장비)"은 여전히 미측정이다.

**JIRA -> Engine PR 판정:** 부분 (3차와 같음).

## TC PRs

3차와 같음. `tc/pr-8906` 변경 없음, 2차 Approve 유지.
**TC 판정:** 충족.

## TLA+ Verification

해당 없음. 4차는 코드 변경 없이 측정만 했다. 지적 대상은 정렬 스레드 하나의 버퍼 안 창 만들기, 병합 비교 순서, NUMERIC 인코딩이다. 스레드·트랜잭션이 공유하는 상태와 latch 순서는 그대로다(P39).

## Runtime Verification

- **빌드**: gha-ci tarball release. base `9f39f237da`(`libcubrid.so` sha256 `94833578b5507d4e...`), head `b63d1de855`(`2ae78e622d87e101...`), 3차와 같은 지문.
- **DB**: SA DB 2개, lineitem SF1 6,001,215행(두 빌드 모두 `count(*)` 6001215). 정렬 질의는 `select count(*), max(<k>) from (select <k> from lineitem where l_orderkey <= 6000000 using index none order by <k> limit 100000000) t`이고, 기준은 같은 질의에서 `order by`만 뺀 것이다. INT+문자열 대조는 `select l_partkey, l_comment ... order by l_partkey, l_comment`다.
- **정렬 몫**: 3차 perf stat 값을 재사용했다(INT/NUMERIC/VARCHAR/3컬럼). INT+문자열은 이번에 재서 develop 8,393, head 7,845다.
- **호출 수**: uprobe(`sudo perf probe`, 환경은 안쪽 sudo 명령줄, P43). head `qfile_sort_rec_nk`는 VARCHAR 9,505,237, NUMERIC 6,001,215, 3컬럼 12,002,272, INT+문자열 6,001,215번이다. `sort_run_flush`(런 수)와 `qfile_compare_all_sort_record`도 셌다.
- **병합 흉내**: Python, 입력 순서는 lineitem 적재 파일 순서, 런 크기 23,814행(253개), 정규화 키는 marker 바이트 + utf8_bin 단위(공백 `00 01`) + `00 00`. 선형 끼우기(입력 8/4)는 행당 9.48/7.96번(실측 10.45/8.42)이다. offset-value code loser tree(입력 8)는 8.00번이고, 코드가 가르는 몫은 값 1/2/6바이트에서 62.0/68.9/79.7%다. 모든 코드 판정을 실제 비교로 검사했고 최종 출력 정렬도 확인했다(`r4/sim_merge.py`, `r4/sim_ovc.py`).
- 스크립트·출력: `.git_ignored_dir/scratch/pr8906/r4/`. `perf.data`는 읽은 뒤 지운다.

## Existing Comments

| 출처 | 요지 | 상태 |
|---|---|---|
| xmilex-git 3차 인라인 4건 | :2100 span 리셋, :2209 정렬된 입력, :1722 자연 런, :76 병합 입력 8·선형 끼우기 | 답 없음. :76의 "AC에 INT 예외를 적자"는 이번 리뷰에서 거두고 Blocking #1·#2로 대신함 |
