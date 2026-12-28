# PR #8906 게시용 리뷰 코멘트 (2차)

---

## Engine PR: `CUBRID/cubrid#8906`

- **Review Event:** `REQUEST_CHANGES`
- **Commit ID:** `b937995495c19f2db06638495d42042c08a35975`

### Top-level Comment Body

```text
1차 리뷰에서 말씀드린 임시 페이지 증가, 기수 분배, 스택 프레임, `otherbase` 겹쳐 쓰기, zeros 루프 상한, include 위치, 상수 이름, CBRD-28359와 JIRA 스펙 문구, 그리고 jongmin-won님, youngjinj님 지적까지 모두 반영해 주신 것을 확인했습니다. 8만 행 외부 정렬(`sort_buffer_size=2M`, 직렬)의 `SHOW TRACE` `ORDERBY page`는 develop보다 줄었습니다(2,660 -> 1,500, 2,326 -> 1,166, 2,010 -> 1,006). optdebug CS 서버 차분 43질의(base 9f39f237da, head b937995495)에서 결과 집합은 같았고, `use_system_malloc=yes`, `MALLOC_CHECK_=3`, `parallelism=4` 검사에서도 크래시나 assert가 없었습니다.

그런데 `96ff59f25e`가 정규화 키를 레코드에 두지 않고 8바이트 창마다 다시 만들게 한 뒤로, 공통 접두가 긴 문자열 정렬과 비교 함수가 필요한 묶음 정렬이 develop보다 느려졌습니다. 수치는 인라인에 적었습니다.

gha-ci run `47473171036`의 `test_shell` 실패 3건(`cbrd_27494.sh`, `cbrd_28270.sh`, `cbrd_27179.sh`)은 develop이나 다른 PR run에서도 실패하는 케이스라, `/run rerun 47473171036`으로 다시 확인 부탁드립니다.
```

### Inline Comments

#### 1. `src/storage/external_sort.c:1287` (`side: "RIGHT"`)

````text
`sort_nk_load ()`는 묶음이 8바이트 창을 다 쓰면, 그 창이 걸친 키를 처음부터 다시 인코딩합니다. 그래서 공통 접두가 L바이트인 문자열이면 레코드 하나를 L/8번 다시 인코딩하고, 그때마다 앞의 L바이트를 다시 훑습니다. 255바이트 이상 압축 문자열은 `qfile_sort_rec_nk ()`가 창마다 `db_private_alloc` 후 문자열 전체를 다시 풉니다(`list_file.c:3669`). 공통 접두가 240바이트를 넘으면 30번 다시 만든 뒤 결국 묶음 전체를 비교 함수로 정렬합니다.

release SA, 100,000행, `sort_buffer_size=2M`, `order by <컬럼>`의 행당 정렬 명령어(`perf stat instructions:u`)입니다. 컬럼 값은 `repeat('x', N) || md5(k)` 꼴입니다.

| 공통 접두 | develop | 이 PR |
|---|---|---|
| 32바이트 | 11,606 | 10,567 (-9.0%) |
| 48바이트 | 13,830 | 14,247 (+3.0%) |
| 64바이트 | 15,959 | 18,888 (+18.4%) |
| 99바이트 (`'https://www.example.com/' \|\| repeat('path/', 15) \|\| md5(k)`) | 21,496 | 30,914 (+43.8%) |
| 245바이트 | 31,915 | 165,168 (+417.5%) |

300바이트 접두 뒤에 md5가 붙은 압축 문자열 키는 +213.7%였고, 99바이트 경우 `perf record`에서 `lang_sort_key_put`이 명령어의 47.35%를 차지합니다. 1차 HEAD(`e423ca470c`)는 키를 한 번만 만들었으니 `96ff59f25e`에서 생긴 차이입니다. URL이나 경로처럼 앞부분이 같은 문자열 키에서 develop보다 느려지지 않도록 창을 다시 만드는 비용을 손봐야 하지 않나요?
````

#### 2. `src/storage/external_sort.c:1426` (`side: "RIGHT"`)

````text
`sort_nk_leaf ()`는 17개 이상 묶음을 heap sort로 정렬합니다. 정규화 키가 모두 같아 비교 함수로 정렬하는 묶음(정규화 키가 앞 키에서 끝나는 정렬, 240바이트까지 같은 키)에서는 `sort_nk_sift_down ()`이 힙 한 단계마다 비교를 두 번 해서, develop의 병합보다 비교 함수를 많이 부릅니다. release SA, 100,000행, `sort_buffer_size=2M`에서 아래 질의의 정렬 몫이 1,091.4M -> 1,521.5M 명령어(+39.4%)로 늘었고, `perf record`에서는 `mr_data_cmpdisk_string` 13.82%, `qfile_compare_partial_sort_record` 12.96%, `sort_nk_sift_down` 6.47%가 위로 올라옵니다.

```sql
-- s_low varchar collate utf8_bin: 'g' || mod(k * 7, 4) (값 4개)
-- u_gen varchar collate euckr_bin: md5(k * 3)
select count(*), max(id) from (select s_low, u_gen, id from t_pf order by s_low, u_gen limit 100000000) x;
```

1차 HEAD의 병합 정렬(`5249d6c6f7`)을 `96ff59f25e`에서 heap sort로 바꾸셨는데, 레코드당 예약 슬롯이 하나로 줄어 작업 공간 없이 정렬하려고 고르신 것인지 궁금합니다. 비교 함수가 필요한 묶음만이라도 비교 횟수가 적은 방법으로 정렬할 수 없을까요?
````

#### 3. `src/storage/external_sort.c:1190` (`side: "RIGHT"`)

````text
이 주석과 CBRD-28358/28359/28360 본문, PR Remarks에 적힌 "한 런 안의 결과는 `sort_run_sort ()`와 같다"는 문구가 실제 동작과 다릅니다. `sort_buffer_size=64M`(런 하나) optdebug CS 서버에서 아래 `DISTINCT`는 develop에서 `'abc7'`, 이 PR에서 `'Abc7'`을 남깁니다. 같은 키 블록이 떨어져 반복되는 입력의 `ORDER BY`와 역순 입력의 동률 순서도 develop과 다르게 나왔습니다.

```sql
create table m1 (id int, gci varchar(20) collate utf8_en_ci);
insert into m1 select k, case mod(k, 3) when 0 then 'ABC' when 1 then 'abc' else 'Abc' end || mod(k, 11)
  from (select rownum - 1 as k from db_class a, db_class b, db_class c limit 1000) x;
select gci from (select distinct gci from (select gci, id from m1 order by gci, id limit 100000000) a) x order by lower(gci);
```

SQL은 동률 순서와 `DISTINCT` 대표값을 정하지 않으니 동작 자체는 괜찮아 보입니다. 다만 주석과 스펙 문구는 "한 런 안에서도 동률 순서와 대표값이 바뀔 수 있다"로 고쳐 두는 것이 좋겠습니다.
````

---

## TC PR: `CUBRID/cubrid-testcases#4667`

- **Review Event:** `APPROVE`
- **Commit ID:** `dd3c2d215aea5373c314856058a8187f9128c874`

### Top-level Comment Body

```text
1차에서 말씀드린 헤더 주석의 `;`, 병합 입력 문구, 빠진 케이스(`SORT_ELIM_DUP` 버퍼 재사용, `utf8_tr_cs`·`binary` 콜레이션, TZ 타입)와 `soheejung-cs`님 리뷰 6건을 모두 반영해 주신 것을 확인했습니다. CI run `47473171036`에서 `test_sql`과 `test_sql_by_cci`가 `dd3c2d215a`로 통과했습니다.
```

### Inline Comments

#### 1. `sql/_37_huckleberry/cbrd_28360/cases/cbrd_28360.sql:194` (`side: "RIGHT"`)

```text
NIT: 25행의 `drop table if exists t_nk, t_runs;`에 `t_rep`이 빠져 있어서, 앞선 실행이 중간에 끊겨 `t_rep`이 남아 있으면 여기 `create table`이 실패합니다. `drop table if exists t_nk, t_runs, t_rep;`으로 맞춰 두는 것은 어떨까요?
```

---

## TC PR: `CUBRID/cubrid-testcases-private-ex#5379`

- 변경 파일 없음(빈 draft) -> 리뷰 생략.
