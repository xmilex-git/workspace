# PR #8906 게시용 리뷰 코멘트 (6차, 증분 b63d1de855..0cc66236aa)

---

## Engine PR: `CUBRID/cubrid#8906`

- **Review Event:** `REQUEST_CHANGES` (P41: 아래 인라인 2건이 남음)
- **Commit ID:** `0cc66236aa1c7c0bf6facf4600e791997d90b025`
- **Inline Comments:** 2

### Top-level Comment Body

```text
3~5차에 남긴 항목과 hornetmj 님 코멘트를 0cc66236aa에서 다시 쟀습니다(release SA, `sort_buffer_size=2M`, instructions:u). 3차 three-way 경로의 span 리셋은 풀렸습니다. 100,000행 행당 정렬 명령어가 develop -> 이 PR로 도메인 30개로 나뉜 URL 꼴 17,029 -> 12,806, 앞 네 자리 값 30종 뒤 '/' 96개 꼴 16,684 -> 12,896, 300종 12,973 -> 12,808입니다. 정렬된 입력은 `lpad(k, 12, '0')` 3,885 -> 3,954(+1.8%), 그 역순 3,769 -> 3,838(+1.8%), `k / 100.0` 3,946 -> 3,763이고 질의당 런 4개, 병합 1번으로 develop과 같아졌습니다. 245바이트 공통 접두 꼴은 31,918 -> 29,227입니다. 모양별 질의는 3차 인라인과 같습니다.

600만 행 정렬은 아래와 같습니다. 정렬 몫은 `select count(*), max(k) from (select k from lineitem where l_orderkey <= 6000000 using index none order by k limit 100000000) t`(3컬럼은 키마다 `max`)의 명령어에서 `order by`만 뺀 같은 질의의 명령어를 빼고 6,001,215로 나눈 값이고, 비교 함수 호출은 `qfile_compare_all_sort_record` uprobe 계수(버퍼 안과 병합을 합친 값)입니다.

| k | 정렬 몫 develop -> 이 PR | 비교 함수 호출(행당) develop -> 이 PR |
|---|---|---|
| `l_partkey` | 5,281 -> 4,979 | 20.91 -> 0.90 |
| `l_extendedprice` | 11,193 -> 4,667 | 22.03 -> 0.87 |
| `l_comment` | 8,483 -> 8,168 | 22.79 -> 7.39 |
| `l_returnflag, l_linestatus, l_shipdate` | 9,197 -> 6,810 | 14.63 -> 0.21 |

INT, NUMERIC, 3컬럼은 비교 함수 호출이 행당 1번 아래로 내려갔습니다. 남은 두 가지(loser tree 경기 한 번의 비용, VARCHAR 창을 다시 만들 때의 인코딩)는 인라인에 달았습니다.

hornetmj 님이 4842409372에 적은 같은 키 255개 넘는 런의 영역 행은 0cc66236aa에서 고쳐진 것을 확인했습니다. e36fa3fd22 debug는 공통 접두 30바이트 키 2,000행, 같은 값 1,000행과 700행, 다른 키 2,000행의 `order by v`에서 `sort_nk_load ()` assert(`sort_nk_arena_reload ()` 경유)로 서버가 죽고, 0cc66236aa debug는 `sort_nk_arena_fill ()`이 `SORT_NK_EQ_PREV` 항목에도 앞 항목의 행을 복사해서 같은 질의가 develop과 같은 결과를 냅니다.

PR 본문 "단계별 비용"의 `sort_listfile` 아래 명령어는 잘린 콜체인으로 잰 값이라 병합의 트리 걸음이 빠지고, INT와 VARCHAR의 감소율이 크게 나옵니다. `perf record -e instructions:u -c 10000000 --call-graph dwarf,32768`로 잰 `sort_listfile` 안 몫은 develop -> 이 PR로 INT 3,679 -> 3,371(-8.4%, 본문 -19.7%), VARCHAR 6,825 -> 6,482(-5.0%, 본문 -15.2%), NUMERIC 10,405 -> 4,019, 3컬럼 6,845 -> 4,481입니다. 본문 표를 이 방법으로 다시 재고, 5차에 말씀드린 이 PR 기준 몫(정렬 몫 - 정렬 모듈 밖 - 출력 튜플)도 함께 적어 주시는 건 어떨까요? 정렬 모듈 밖 몫을 4차 값(1,611, 632, 1,624, 2,284)으로 두고 계산하면 INT 2,533, NUMERIC 3,170, VARCHAR 5,679, 3컬럼 3,486입니다.
```

### Inline Comments

#### 1. `src/storage/external_sort.c:5314` (`side: "RIGHT"`)

```text
loser tree로 바꾼 뒤 병합의 비교 함수 몫은 크게 줄었는데, 경기 한 번을 가르는 이 걸음이 develop의 INT 비교 한 번보다 비쌉니다. `order by l_partkey`(600만 행, release SA, `sort_buffer_size=2M`)에서 uprobe로 센 경기(`sort_ovc_rebase ()` 호출)는 행당 7.64번, `sort_mt_next ()` 호출은 3.00번(병합 3단계)이고, `perf record --call-graph dwarf`로 본 행당 명령어는 `sort_mt_next` 자체 623, `sort_ovc_rebase` 125입니다. 경기 한 번에 (623 + 125) / 7.64 = 98 명령어로, develop 병합의 INT 비교 한 번(비교 함수 몫 400 / 행당 6.43번 = 62)보다 큽니다. 그래서 병합 단계(비교 함수 + 트리 걸음 + `sort_listfile` 자체 루프)가 INT develop 933 -> 이 PR 1,089, `order by l_comment`(경기 7.99번, `sort_mt_next` 723) 2,626 -> 2,760으로 develop보다 늘었고, NUMERIC(3,178 -> 1,263)과 3컬럼(1,451 -> 880)만 줄었습니다. 걸음은 단계마다 `gone[]` 두 번, 코드 종류 분기, 함수 호출인 `sort_ovc_rebase ()`를 지납니다. 경기 한 번의 비용을 develop INT 비교 한 번 아래로 내려서 INT와 VARCHAR에서도 병합 단계가 develop보다 줄게 해 주세요.
```

#### 2. `src/storage/external_sort.c:2784` (`side: "RIGHT"`)

```text
이 줄은 묶음의 각 항목을 depth가 든 키의 시작(`key`, `pos`)부터 depth + 32바이트까지 인코딩하고, `sort_nk_wide_order ()`의 다시 만들기도 cap 너머를 같은 키 시작부터 248바이트까지 만듭니다. `sort_nk_sort ()`는 영역(`SORT_NK_ARENA_COVERS`)이 depth를 덮지 못할 때만 여기로 오니, 문자열 키 하나면 영역에 이미 있는 앞 바이트까지 문자열 처음부터 `lang_sort_key_put`을 다시 돕니다. `order by l_comment`(600만 행, release SA, 2M)에서 버퍼 안 정렬의 키 만들기가 행당 b63d1de855의 846(`sort_nk_load`) -> 1,301(`sort_nk_wide` 500, `sort_nk_wide_order` 293, `sort_nk_arena_fill` 405, `sort_nk_load` 102)이고, 버퍼 안 정렬 전체가 1,725 -> 2,059, 정렬 몫이 8,069 -> 8,168로 b63d1de855보다 늘었습니다. 4차 :1292 답글에서 말씀하신 대로 이미 만든 바이트 뒤에서 이어 인코딩하도록 바꿔 주세요.
```

---

## TC PRs

- `CUBRID/cubrid-testcases#4667`: 2차 Approve 뒤 변경 없음(`dd3c2d215a`), 0cc66236aa optdebug에서 `cbrd_28360` PASS -> 새 리뷰 없음.
- `CUBRID/cubrid-testcases-private-ex#5379`: 빈 draft -> 리뷰 생략.

## Existing threads

- hornetmj 4842409372: 작성자 답글 없음. head에서 고쳐진 것을 top-level에 적었고 그 스레드에는 따로 달지 않음.
