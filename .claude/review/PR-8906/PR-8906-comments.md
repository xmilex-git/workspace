# PR #8906 게시용 리뷰 코멘트

---

## Engine PR: `CUBRID/cubrid#8906`

- **Review Event:** `REQUEST_CHANGES`
- **Commit ID:** `e423ca470cb622243fb449783a1d9e22e29162cf`

### Top-level Comment Body

```text
정규화 키 생성·비교(CBRD-28356, CBRD-28357)와 버퍼 내 슬롯 예약(a1d4298ae7)의 정확성은 optdebug 차분 25질의(base 9f39f237da vs head e423ca470c, 0 diff)와 system malloc 검사(`use_system_malloc=yes`, `MALLOC_CHECK_=3`, `parallelism=4`)에서 크래시나 누수 없이 일치하는 것을 확인했습니다. 다만 CBRD-28358과 CBRD-28359 스펙 충족 여부와 외부 정렬 임시 페이지 증가, 스택 프레임 크기 쪽에서 몇 가지 확인과 수정이 필요해 보입니다.

확인 부탁드립니다:
- CBRD-28359의 병합 입력 상한을 4로 유지한다면 이번 PR 범위에서 CBRD-28359를 분리해 별도 후속으로 남길 계획이신지, CBRD-28360 JIRA 코멘트(2026-12-03)의 "입력을 8개까지 받습니다" 문구도 함께 정정하실지 확인 부탁드립니다.
- CBRD-28360/28357/28358 JIRA 본문에는 "동률 행 순서 불변"과 "정규화 불가 키 전체 폴백"이 적혀 있는데, PR 구현(부분 정규화, 240바이트 절단, 다중 런 동률 순서 변경 수용)에 맞춰 JIRA Specification Changes를 갱신할 계획이신지 확인 부탁드립니다.
- CBRD-28358/28360 Acceptance Criteria에 있는 600만 행 비교 함수 호출 수 감소(기준 행당 22번)와, PR Remarks에서 TPC-H Q20이 +2.0% 늘어난 원인도 확인해 주시면 좋겠습니다.
- gha-ci run `47114526411`의 `test_shell` 실패 2건(`cbrd_27494.sh`, `cbrd_28270.sh`)은 heartbeat/연결 분배 쪽이라 정렬과 무관해 보이는데, `/run rerun 47114526411`로 재확인 부탁드립니다.
```

### Inline Comments

#### 1. `src/storage/external_sort.c:81` (`side: "RIGHT"`)

```text
`SORT_MAX_HALF_FILES`를 4로 되돌리면서 CBRD-28359의 병합 입력 수 상향, 승자 트리, 임시 페이지 감소 스펙이 이번 PR에서 빠졌습니다. 그런데 정규화 키와 레코드당 `SORT_NK_RESERVED_SLOTS`(32바이트) 예약 때문에 버퍼당 런 크기가 줄어, 8만 행 외부 정렬(`sort_buffer_size=2M`, 직렬)의 `SHOW TRACE`에서 `ORDERBY page`가 develop 대비 +60.2%~+81.7% 늘었습니다(`k_int, k_str` 2,660 -> 4,260, `k_num desc, k_str` 2,326 -> 4,226, `DISTINCT k_str` 2,010 -> 3,452). CBRD-28359를 이 PR에서 분리하거나 임시 페이지 증가를 상쇄할 방안이 필요해 보입니다.
```

#### 2. `src/storage/external_sort.c:1413` (`side: "RIGHT"`)

```text
`n >= SORT_NK_RADIX_MIN`(1024)인 기수 분배가 `e[i].pfx`(8바이트 키 캐시)를 쓰지 않고 매 바이트마다 `SORT_NK_KEY (ctx, &e[i])[depth]`로 레코드를 두 번 따라갑니다. non-NULL 키는 `depth = 0`이 전부 `0x01` 마커여서 전 레코드를 한 바퀴 훑고 `depth++`만 하고 버립니다. 또 `n < 1024` 세 갈래 분할이 `<`/`>` 구간의 공통 접두 길이를 추적하지 않아 공통 접두가 늘어도 기수 분배로 넘어가지 않습니다. PR 실측에서도 `l_partkey INT` 정렬 몫이 16.0G -> 15.8G(-1.3%)에 머물고 `l_comment`가 행당 약 5,032 명령어여서, `pfx` 캐시 활용과 공통 접두 추적·전환을 보완해야 하는 것으로 보입니다.
```

#### 3. `src/storage/external_sort.c:1407` (`side: "RIGHT"`)

```text
`long count[257], start[257]`(4,112바이트)이 재귀 함수 `sort_nk_sort ()` 안에 들어 있어, `n < 1024` 분할이나 `sort_nk_sort_equal ()` 재귀에서도 프레임마다 스택을 4,240바이트씩 잡습니다(release/optdebug `objdump -d` 기준 `sub $0x1058, %rsp`). 240바이트 공통 접두 입력은 `sort_nk_sort_equal` 30단계만으로 127 KB 이상을 쓰므로, 기수 분배를 `noinline` 헬퍼로 빼고 `int` 배열을 쓰며 `sort_nk_sort_equal`을 루프로 바꾸는 편은 어떨까요?
```

#### 4. `src/storage/external_sort.c:1558` (`side: "RIGHT"`)

```text
`sort_nk_run_sort ()`에서 `otherbase`의 `n`슬롯(레코드당 8바이트)은 정렬이 끝난 뒤 `otherbase[m++] = head`를 채울 때까지 비어 있습니다. `SORT_NK_RESERVED_SLOTS`(4슬롯, 32바이트) 중 1슬롯을 `otherbase`와 겹쳐 쓰면 버퍼 수용량 감소와 위에서 말씀드린 외부 정렬 임시 페이지 증가(+60~82%)를 줄일 수 있지 않나요?
```

#### 5. `src/base/language_support.c:6798` (`side: "RIGHT"`)

```text
`LANG_SORT_KEY_UTF8`의 바깥 `while`은 `pos < limit`에서 멈추지만, 안쪽 `for (; zeros > 0; zeros--)` 루프에는 `pos < limit` 검사가 없습니다. `ignore_trailing_space = true`에서 긴 공백 뒤에 비공백 문자가 오면 `limit`(241)을 넘긴 뒤에도 남은 공백 수만큼 계속 돌게 되니, `for (; zeros > 0 && pos < limit; zeros--)`로 상한을 맞춰 주는 편은 어떨까요?
```

#### 6. `src/query/list_file.c:56` (`side: "RIGHT"`)

```text
`language_support.h`, `numeric_opfunc.h`, `system_parameter.h`가 `#if defined (SERVER_MODE)` 안에 들어 있는데, `qfile_sort_nk_*`는 `SA_MODE`에서도 `lang_sort_key_kind ()`, `numeric_repr_read_disk ()`, `prm_get_bool_value ()`를 직접 호출합니다. 지금은 다른 헤더의 간접 include로 컴파일되고 있으니 `#if defined (SERVER_MODE)` 밖으로 빼 두는 것이 좋겠습니다.
```

#### 7. `src/query/list_file.c:3599` (`side: "RIGHT"`)

```text
NIT: 여기 `19`, 3603행의 `0x8000`, 그리고 `external_sort.c:1407`의 기수 버킷 수 `257`은 이름 있는 상수로 두면 읽기 더 편해 보입니다.
```

---

## TC PR: `CUBRID/cubrid-testcases#4667`

- **Review Event:** `REQUEST_CHANGES`
- **Commit ID:** `cb2e7d015f0fdd5ef75fcc0bb0451f177675d39b`

*(참고: `soheejung-cs`님이 남긴 기존 리뷰 6건은 중복 게시하지 않고 기존 스레드에서 답변·반영하도록 안내합니다.)*

### Top-level Comment Body

```text
`sql/_36_guava/cbrd_28360/cases/cbrd_28360.sql`과 `.answer`/`.answer_cci`를 `just ctp sql`로 확인해 통과하는 것을 봤습니다. 기존 `soheejung-cs`님 리뷰 6건과 함께 아래 두 가지도 반영해 주시면 좋겠습니다.

- 엔진에서 새로 들어간 `SORT_ELIM_DUP` 버퍼 재사용 경로(`sort_numrecs > 0`으로 `sort_nk_run_sort ()`에 다시 들어가는 경우)와 `utf8_tr_cs`·`binary` 콜레이션, `TIMESTAMP WITH TIME ZONE` / `DATETIME WITH TIME ZONE` 케이스가 빠져 있어 추가하는 편이 좋아 보입니다.
```

### Inline Comments

#### 1. `sql/_36_guava/cbrd_28360/cases/cbrd_28360.sql:1` (`side: "RIGHT"`)

```text
1행 주석에 `;`가 들어가 있습니다. CTP는 `;`를 문장 구분자로 보므로 헤더 주석에서 `;`를 빼야 합니다. 또한 엔진 HEAD(`e423ca470c`)에서 `SORT_MAX_HALF_FILES`가 4로 유지되므로 `merge up to 8 runs (CBRD-28359)` 문구도 현재 동작에 맞춰 정리해야 하는 것으로 보입니다.
```

---

## TC PR: `CUBRID/cubrid-testcases-private-ex#5379`

- 변경 파일 없음(빈 draft) -> 리뷰 생략.
