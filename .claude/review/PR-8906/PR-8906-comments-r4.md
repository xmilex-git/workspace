# PR #8906 게시용 리뷰 코멘트 (4차, 목표 대비 추가 리뷰)

---

## Engine PR: `CUBRID/cubrid#8906`

- **Review Event:** `REQUEST_CHANGES`
- **Commit ID:** `b63d1de85538710a5d1b8ac5cbd530a29c3248be`

### Top-level Comment Body

```text
3차 리뷰 본문에서 병합의 정규화 키 비교를 후속 이슈로 올리자고 한 제안과, `SORT_MAX_HALF_FILES` 인라인에서 AC에 INT 예외를 적자고 한 제안은 거두겠습니다. 둘 다 이 PR에서 고쳐 주세요. 이 PR이 줄이려던 정렬 비용을 목표 수준(행당 정렬 몫 3,000 안팎, 3컬럼 6,000 이하, 비교 함수 호출 행당 5번 아래)에 대 보고, 남은 차이를 코드 자리마다 인라인으로 달았습니다.

측정은 lineitem 600만 행, release SA, `sort_buffer_size=2M`, 직렬입니다. 정렬 몫은 `select count(*), max(k) from (select k from lineitem where l_orderkey <= 6000000 using index none order by k limit 100000000) t`의 명령어에서 `order by`만 뺀 같은 질의의 명령어를 빼고 행 수로 나눈 값이고, 단계는 `perf record -e instructions:u --call-graph dwarf`로 나눴습니다. NUMERIC(`k = l_extendedprice`)은 11,193 -> 5,171로 저장 바이트 비교의 목표에 닿았고, 병합 비교 한 번도 378 -> 173 명령어가 됐습니다. 나머지는 INT(`l_partkey`) 5,235, VARCHAR(`l_comment`) 8,069, 3컬럼(`l_returnflag, l_linestatus, l_shipdate`) 7,199이고, 비교 함수 호출은 행당 INT 22.19번, NUMERIC 9.46번, VARCHAR 12.31번, 3컬럼 3.23번입니다.

INT와 VARCHAR는 비교 함수와 키 앞부분 몫을 모두 없애도 4,129와 4,155가 남습니다. 남는 몫은 출력 튜플 생성(`qexec_ordby_put_next` 807 / 818, 그중 `orderby_num()` 조건 평가 352 / 300), 병합 루프(`sort_listfile` 자체 540 / 505), 정렬 레코드 만들기 338 / 372, 임시 페이지 263 / 363입니다. 그리고 `order by` 때문에 파생 테이블을 리스트 파일로 쓰는 정렬 모듈 밖 몫(`qexec_end_one_iteration` 등 1,611 / 1,624, develop과 같음)도 있습니다. 3,000 안팎에 닿으려면 이 몫들도 이 PR에서 줄여야 하니, 어디까지 줄일지 PR 본문에 적어 주시겠어요? 3차 인라인 중 three-way span 리셋, 정렬된 입력, 자연 런 세 건은 그대로입니다.
```

### Inline Comments

#### 1. `src/query/list_file.c:3274` (`side: "RIGHT"`)

```text
정렬 레코드, 런, 병합을 정규화 키가 없을 때와 같게 두어서, 남은 비교 비용이 병합에 몰려 있습니다. 600만 행 병합 단계의 비교 함수가 행당 develop -> 이 PR로 INT 6.43번 390 -> 7.71번 523, NUMERIC 7.41번 2,801 -> 9.42번 1,628, VARCHAR(`order by l_comment`) 8.42번 2,221 -> 10.45번 2,651 명령어이고, VARCHAR는 `sort_listfile` 안 6,434의 41%입니다. 머리마다 정규화 키 앞 8바이트를 들고 비교하는 것만으로는 문자열 키가 거의 줄지 않습니다. `l_comment` 실제 값(적재 순서, 런 253개)으로 이 PR의 병합을 흉내 내 보니, 머리끼리 비교가 행당 9.48번이고 그중 앞 8바이트가 다른 비교는 9.5%였습니다. 런을 쓸 때 레코드마다 바로 앞 레코드와 같은 정규화 키 길이와 그다음 키 2바이트(offset-value code, Graefe 2006)를 함께 쓰고 병합을 loser tree로 바꾸면, 같은 흉내에서 비교가 행당 8.00번으로 줄고 그 68.9%를 코드가 가릅니다. 나머지 2.49번도 같은 접두 뒤 평균 3.7바이트만 보면 됩니다. 늘어나는 것은 레코드당 4바이트이고, INT처럼 정규화 키가 8바이트 안에 끝나는 키는 머리마다 8바이트만 들어도 비교 함수가 필요 없습니다. 이 PR에서 병합 비교도 정규화 키로 바꿔서 네 정렬의 비교 함수 호출을 행당 5번 아래로 내려 주세요.
```

#### 2. `src/query/list_file.c:3456` (`side: "RIGHT"`)

```text
`costly`가 아니면 `nk_nkeys`가 0이 되어, 고정 길이 스칼라 키만 있는 정렬은 develop의 `sort_run_sort ()`를 그대로 씁니다. 그래서 `order by l_partkey`(600만 행)는 정렬 몫이 5,281 -> 5,235이고, 비교 함수 호출은 행당 20.91 -> 22.19번(버퍼 안 14.49번 그대로, 병합 6.43 -> 7.71번)이라 기준(정렬 몫 3,000 안팎, 비교 호출 5번 아래)과 멉니다. 버퍼 안 정렬 몫 1,141 중 583이 비교 함수입니다. 이 조건은 바이트열을 만드는 쪽이 인라인 비교보다 비싸다는 이유인데, 같은 PR 빌드에서 INT 뒤에 문자열 키를 붙여 정규화 키를 타게 한 `select l_partkey, l_comment from lineitem ... order by l_partkey, l_comment`는 버퍼 안 정렬 몫이 868(키 앞부분 만들기 458 포함)이고 비교 함수 몫은 2입니다. INT 키 하나는 첫 창 5바이트에서 끝나 비교 함수가 필요 없으니, 이 PR에서 고정 길이 스칼라 키도 정규화 키로 정렬하고 병합 쪽(위 "the merge are as without it" 주석의 코멘트)도 함께 바꿔 주세요.
```

#### 3. `src/storage/external_sort.c:1292` (`side: "RIGHT"`)

```text
`order by l_comment`(600만 행)의 정렬 몫이 8,483 -> 8,069(-4.9%)에 그친 이유가 이 줄과 병합에 있습니다. 버퍼 안 비교 함수 몫은 2,155 -> 417로 1,738 줄었는데, 키 앞부분 만들기가 846, 정규화 키 정렬(`sort_nk_sort`, `sort_nk_distribute`, `sort_nk_insertion`)이 462(develop의 나머지는 272)를 쓰고, 병합 비교가 2,221 -> 2,651로 늘었습니다. 창은 행당 1.58번 만드는데, 처음 창 6,001,215번은 한 번에 463 명령어, 다시 만드는 창 3,504,022번은 한 번에 656 명령어입니다. 이 줄은 창이 걸친 키의 처음부터 cap(창 끝)까지 인코딩하므로, 문자열 키 하나면 창을 다시 만들 때마다 문자열 처음부터 `lang_sort_key_put`을 다시 돕니다. 다시 만드는 창의 몫(행당 383)은 모두 `sort_nk_reload ()`의 8바이트 경로, 곧 이 줄에서 나왔고 넓힌 span 경로의 몫은 샘플에 없었습니다. 3차에 단 three-way 경로의 span 리셋과 별개로, 기수 분배 경로의 첫 다시 만들기(span 8)도 이 줄을 지납니다. 이 PR에서 다시 만드는 창이 문자열 처음부터 다시 인코딩하지 않도록 고쳐 주세요.
```

#### 4. `src/query/list_file.c:3628` (`side: "RIGHT"`)

```text
첫 창은 8바이트(cap)인데, NUMERIC은 계수를 40자리로 늘리는 곱셈을 하고 계수 17바이트를 바이트마다 cap을 검사하며 다 씁니다. `order by l_extendedprice`(600만 행)에서 창 만들기가 행당 1번, 567 명령어로 버퍼 안 정렬 1,042의 54%이고, srcline 상위가 이 줄과 다음 줄, `qfile_sort_nk_scale_numeric`입니다. 3컬럼(`order by l_returnflag, l_linestatus, l_shipdate`)은 CHAR(1) 두 키가 첫 창 8바이트를 다 쓰고 그 조합이 4개뿐이라, 모든 레코드가 DATE 창을 다시 만듭니다(`qfile_sort_rec_nk` 행당 2.00번, 한 번에 약 426, 합계 853). 3컬럼 정렬 몫은 7,199로 기준 6,000보다 1,199 크고, 이 PR이 줄일 수 있는 큰 두 몫이 이 853과 병합 비교 820입니다. NUMERIC 정렬 몫은 병합 1,628과 이 567을 빼면 2,971이 됩니다. 이 PR에서 cap에 닿으면 인코딩을 멈추고, 한 레코드의 창을 만드는 횟수와 한 번의 비용을 줄여 NUMERIC 3,000 안팎, 3컬럼 6,000 아래로 내려 주세요.
```

---

## TC PR: `CUBRID/cubrid-testcases#4667`

- 변경 없음(`dd3c2d215a`), 2차 Approve 유지 -> 새 리뷰 없음.

## TC PR: `CUBRID/cubrid-testcases-private-ex#5379`

- 빈 draft -> 리뷰 생략.
