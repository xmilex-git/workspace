# PR #8906 게시용 리뷰 코멘트 (3차)

---

## Engine PR: `CUBRID/cubrid#8906`

- **Review Event:** `REQUEST_CHANGES`
- **Commit ID:** `b63d1de85538710a5d1b8ac5cbd530a29c3248be`

### Top-level Comment Body

```text
b63d1de855 반영 확인했습니다. 비교 함수가 필요한 묶음은 이제 develop보다 조금 빠르고(`order by s_low, u_gen`, release SA 100,000행 `sort_buffer_size=2M` 행당 정렬 명령어 10,917 -> 10,668), 묶음 전체가 공유하는 접두는 32/48/64바이트 -18.1%/-23.2%/-25.0%, URL형 99바이트 -29.3%, 압축 300바이트 +0.6%입니다. 단일 런 동률 문구도 주석과 JIRA, PR 본문에서 고쳐진 것을 봤습니다. optdebug CS 서버에서 새 경로 25개 질의(긴 접두 묶음, 비교 함수 구간 병합, 압축 한글 문자열 부분 해제, 부분 정규화 ASC/DESC/NULL)를 출력 순서 체크섬까지 base 9f39f237da와 맞춰 봤는데 0줄 차이였고, `use_system_malloc=yes`, `MALLOC_CHECK_=3`에서도 assert나 core가 없었습니다.

이 PR이 줄이려던 비용을 lineitem 600만 행 정렬(release SA, `sort_buffer_size=2M`, 직렬, 정렬 질의에서 `ORDER BY`만 뺀 질의를 뺀 값)로 다시 재 보면, 행당 정렬 명령어는 develop -> 이 PR이 INT 5,281 -> 5,235, NUMERIC 11,193 -> 5,171, VARCHAR(44) 8,483 -> 8,069, 3컬럼 9,197 -> 7,199입니다. 버퍼 안 정렬의 비교 함수 호출은 NUMERIC 행당 14.62 -> 0.04, VARCHAR 14.37 -> 1.86으로 줄었지만, 병합 단계 호출은 7.41 -> 9.42, 8.42 -> 10.45로 늘어서 지금 남은 비교 호출의 85%가 병합 단계에서 나옵니다(bpftrace로 `sort_run_sort ()` 안과 밖을 나눠 셈). 정렬 몫을 행당 3,000 안팎, 비교 호출을 행당 5번 아래로 내리는 것을 기준으로 보면 버퍼 안 정렬의 비교 호출만 그 수준에 닿았고, 정렬 몫은 NUMERIC만 절반이 되고 INT, VARCHAR는 develop과 거의 같습니다. 남은 비교가 병합 단계에 몰려 있으니, CBRD-28359에서 하지 않기로 한 병합의 정규화 키 비교를 후속 이슈로 올려 두면 어떨까요?

그리고 2차 인라인 표의 "245바이트" 행은 실제로는 `repeat('a', 245) || lpad(mod(k * 7919, 1000003), 9, '0')`(254바이트, 압축 안 됨)였는데 표 머리에 `repeat('x', N) || md5(k)` 꼴이라고 잘못 적었습니다. 그 모양의 지금 수치는 `sort_nk_leaf ()` 주석 쪽 인라인에 적었습니다.
```

### Inline Comments

#### 1. `src/storage/external_sort.c:2100` (`side: "RIGHT"`)

````text
`sort_nk_sort ()`는 묶음이 8바이트 창을 다 공유하면 기수 분배 경로에서는 `span = SORT_NK_SPAN_NEXT (span)`으로 넓혀 다음 창을 만드는데, 3분할 경로는 같은 창을 공유하는 부분(`part_d[1] = win + SORT_NK_PFX_SIZE`)을 여기와 바로 위 재귀에서 `span = 0`으로 넘깁니다. 그래서 1,024개(`SORT_NK_RADIX_MIN`)보다 작은 묶음은 `sort_nk_reload ()`가 늘 `sort_nk_load ()`로 8바이트씩, 그때마다 그 창이 걸친 키의 처음부터 다시 인코딩합니다. release SA, 100,000행, `sort_buffer_size=2M`의 행당 정렬 명령어가 develop -> 이 PR로 아래처럼 나왔고, URL형은 `perf record`에서 `lang_sort_key_put`이 54.04%입니다. 묶음 전체가 접두를 공유하는 URL형(`'https://www.example.com/' || repeat('path/', 15) || md5(k)`)은 21,499 -> 15,197이니 차이는 묶음 크기에서만 납니다.

```sql
-- 17,029 -> 33,945 (+99.3%): 도메인 30개로 나뉜 URL
'https://www.site' || mod(k * 7, 30) || '.com/' || repeat('path/', 15) || md5(cast(k as varchar))
-- 16,685 -> 31,449 (+88.5%), 같은 꼴 300종은 12,973 -> 31,316 (+141.4%)
lpad(cast(mod(k * 7, 30) as varchar), 4, '0') || repeat('/', 96) || md5(cast(k as varchar))
```

3분할에서 창 전체가 피벗과 같아 넘어가는 부분도 기수 분배가 실패한 경우와 같은 상태이니, 여기서도 `SORT_NK_SPAN_NEXT (span)`을 넘겨야 하지 않나요?
````

#### 2. `src/storage/external_sort.c:2209` (`side: "RIGHT"`)

````text
`sort_nk_run_sort ()`는 런마다 모든 레코드의 8바이트 창을 먼저 만들고 나서 오름차순·역순을 검사하고, 창이 이웃을 가르지 못하면 비교 함수도 부릅니다. develop의 `sort_run_find ()`는 이미 정렬된 입력을 비교 n-1번으로 끝내니, 정렬된 입력에서는 창을 만든 만큼 develop보다 더 듭니다. release SA, 100,000행, `sort_buffer_size=2M` 행당 정렬 명령어 develop -> 이 PR이 `lpad(k, 12, '0')`(삽입 순서) 3,879 -> 4,641(+19.6%), 그 역순 3,768 -> 4,515(+19.8%), `k / 100.0` NUMERIC(12,2) 3,945 -> 4,311(+9.3%)이었고, 버퍼 안 비교 호출은 두 빌드 모두 질의당 99,996번으로 같았습니다. 비교 함수로 이웃을 먼저 보다가 순서가 처음 깨질 때 창을 만들면, 정렬된 입력은 develop과 같은 비용으로 끝나고 무작위 입력은 비교 몇 번만 더 들지 않을까요?
````

#### 3. `src/storage/external_sort.c:1722` (`side: "RIGHT"`)

````text
`sort_nk_merge_sort ()`는 절반을 고정 위치에서 나누는 병합이라, 입력에 이미 오름차순 구간이 있으면 `sort_run_find ()`처럼 그 구간을 런으로 쓰지 못합니다. 2차 표의 245바이트 모양(`repeat('a', 245) || lpad(mod(k * 7919, 1000003), 9, '0')`, 정규화 키 240바이트까지 같고 약 126행마다 오름차순 구간)에서 100,000행 질의 하나의 버퍼 안 비교 호출이 develop 685,070번 -> 이 PR 1,085,337번(+58.4%)이고, 행당 정렬 명령어는 31,916 -> 46,344(+45.2%)입니다. 이 주석과 PR 본문의 "비교 함수 호출 수를 `sort_run_sort ()`와 비슷하게"는 무작위 입력(`order by s_low, u_gen` 10,917 -> 10,668)에서는 맞지만 이런 입력에서는 맞지 않으니, 비교 함수 구간도 자연 런을 먼저 찾거나 주석의 범위를 좁히는 것은 어떨까요?
````

#### 4. `src/storage/external_sort.c:76` (`side: "RIGHT"`)

````text
병합 입력을 8개로 올렸지만 `sort_exphase_merge ()`는 다음 머리를 `sr_list`에 선형으로 끼우는 방식 그대로라, 병합 단계의 비교 호출이 늘었습니다. lineitem 600만 행(release SA, `sort_buffer_size=2M`)에서 `sort_run_sort ()` 밖 비교 호출이 행당 develop -> 이 PR INT 6.43 -> 7.71, NUMERIC 7.41 -> 9.42, VARCHAR 8.42 -> 10.45입니다. INT는 정규화 키를 쓰지 않아 버퍼 안 호출이 86,939,184번으로 같으니 전체가 20.91 -> 22.19(+6.1%)로 늘었고, CBRD-28358 AC의 "레코드 비교 함수 호출이 줄어듦(행당 21~22번)"과 어긋납니다. 행당 정렬 명령어(5,281 -> 5,235)와 trace `page`(115,125 -> 87,132)는 줄었으니, AC나 Specification Changes에 INT 정렬은 비교 호출이 늘 수 있다고 적어 두는 것은 어떨까요?
````

---

## TC PR: `CUBRID/cubrid-testcases#4667`

- 2차 이후 변경 없음(`dd3c2d215a`), 2차 Approve 유지 -> 새 리뷰 없음. head optdebug 빌드로 `cbrd_28360`을 다시 돌려 통과했다.
- 2차 `NIT`(`t_rep` 선행 drop)는 답이 없다. 같은 지적을 다시 게시하지 않는다.

---

## TC PR: `CUBRID/cubrid-testcases-private-ex#5379`

- 변경 파일 없음(빈 draft) -> 리뷰 생략.
