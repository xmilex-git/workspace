# PR #9465 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9465](https://github.com/CUBRID/cubrid/pull/9465)
**제목:** [CBRD-29312] Reserve less server memory up front, and stop comparing strings per row where a flag or a byte decides
**작성자:** soheejung-cs
**HEAD SHA:** `de6cfe8a0b` (develop merge-base `2d59fee350`). 첫 리뷰의 head 는 `f7b77e3e0c`
**JIRA:** CBRD-29312 (Improve, Open) / 연관: 없음
**TC PR:** CUBRID/cubrid-testcases#5369, CUBRID/cubrid-testcases-private-ex#6129 (둘 다 변경 없음)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 엔진 PR Approve ([두 번째 리뷰](https://github.com/CUBRID/cubrid/pull/9465#pullrequestreview-6494223183)), 첫 리뷰는 Comment ([6492719553](https://github.com/CUBRID/cubrid/pull/9465#pullrequestreview-6492719553)) / TC PR 리뷰 없음

> **TL;DR** (Non-blocking): 남은 지적이 없어 승인했습니다. 첫 리뷰에서 물은 `TIME_FORMAT ()` 의 `TIME` 과 문자열 분기도 이제 빨라졌고, 결과는 develop 과 같습니다. #9330 과는 파일 4개가 충돌합니다.

## Summary

- **변경 요약**: 서버가 미리 잡는 메모리를 줄이고, 행과 문장마다 하던 문자열 비교와 시각 변환을 줄임
- **주요 이슈**: 없음. 첫 리뷰의 지적은 `2df0a6aa7a` 에서 고쳐짐
- **확인 필요 사항**: #9330 과의 머지 순서

---

## Findings

없음

## 문제 판정

실제 문제. develop `6249fbd06d` release 에서 데이터 버퍼 16M 인 유휴 서버의 RssAnon(파일과 무관한 물리 메모리)이 187MB 입니다(3회 같은 값).

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 유휴 서버의 물리 메모리가 줄어든다 | 16M: 187 -> 102MB, 512M: 325 -> 265MB (3회 중앙값) | 충족 |
| 질의 결과와 오류가 전과 같다 | 3,094줄 SQL 의 출력 38,471줄 중 다른 줄 0, 오류 935개 포함 | 충족 |
| PK 조회, 스캔, 조인, 갱신이 같거나 빨라진다 | 명령어 수 PK -12.1%, UPDATE -8.9%, 조인 -3.0%, 스캔 -0.3% | 충족 |
| 숫자·날짜의 문자열 변환이 빨라진다 | 21~47% 빨라짐. `TIME` 과 문자열의 `TIME_FORMAT ()` 은 -53%, -45% | 충족 |
| CTP sql, medium, shell 통과 | `2840f7eb46`: sql, medium, sql_by_cci 통과, shell 2건 실패. `de6cfe8a0b`: 빌드 둘 통과, 나머지는 실행 중 | 충족 (2건은 알려진 실패) |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 스레드 항목의 사설 힙 | 기동할 때 전부 생성 | 처음 쓸 때 생성 | 예 |
| 2GB 미만 버퍼의 해시 표 | 2^20 칸 | 버퍼당 8칸 이상 | 예 |
| 스레드 항목 메모리 확보 실패 | 예외로 서버 종료 | `ER_OUT_OF_VIRTUAL_MEMORY` 를 남기고 종료 | 예 (`f7b77e3e0c`, 읽어서 확인) |

## TC PRs

두 TC PR 모두 바뀐 파일이 없습니다. 결과가 바뀌지 않는 변경이고, 위 비교와 CI 가 근거입니다.

## TLA+ Verification

해당 없음. 스레드가 함께 쓰는 상태의 순서가 바뀌지 않습니다. 사설 힙은 항목을 차지한 스레드가 자기 항목에 만들고(`claim_entry ()`), 해시 표의 크기는 기동할 때 한 번 정해지며, 지역 시각은 `thread_local` 입니다.

## Runtime Verification

### 두 번째 리뷰 (`de6cfe8a0b`)

- 빌드: gha-ci run 51553878102 의 `a5f0795dbc`(이 PR 의 `de6cfe8a0b` + develop `4dbae440b4`)와 develop `4dbae440b4` 의 CI 빌드.
- 결과 비교(debug, 서버 모드): 첫 리뷰의 SQL 출력 38,471줄(오류 935개)과, `TIME`·문자열 값에 형식 24개를 준 SQL 출력 23,386줄(오류 1,083개)에서 다른 줄 0. 이 PR 쪽은 메모리 검사(`use_system_malloc=yes`, `MALLOC_CHECK_=3`, `MALLOC_PERTURB_=165`)를 켜고 돌렸고 assert 와 코어가 없습니다.
- 속도(release, 직렬, 50만 행, 7회 번갈아, 중앙값): `TIME` 2,003 -> 932ms, 문자열 2,002 -> 1,111ms, `DATETIME` 1,316 -> 815ms, `%TZR` 를 넣은 `TIME` 2,323 -> 2,270ms. load 가 약 160 이라 비율로만 봅니다.
- 병합 커밋: develop 을 뺀 PR 변경분은 병합 전과 같습니다. 충돌은 `access_spec.hpp` 하나이고 두 쪽 필드가 모두 남아 있습니다.
- 유휴 메모리와 `f7b77e3e0c` 의 기동 실패 경로는 다시 돌리지 않았습니다.

### 첫 리뷰

- 빌드: gha-ci run 51338114524 의 `8a9a9259f1`(이 PR 의 `2840f7eb46` + develop `6249fbd06d`)과 develop `6249fbd06d` 의 CI 빌드. 이후 커밋 `f7b77e3e0c` 는 `thread_manager.cpp` 의 실패 경로 15줄만 바꿔 다시 재지 않았습니다.
- 결과 비교(debug, 서버 모드): `TO_CHAR` 형식 36개와 `DATE_FORMAT` 형식 20개 x 타입 8개 x 시간대, 콜레이션 5종(`utf8_bin`, `utf8_en_ci`, `utf8_tr_cs`, `iso88591_bin`, `euckr_bin`), 빈 문자열, NULL, 날짜 0, 연도 1 과 9999, `string_max_size_bytes` 63~100, `ROLLUP`, `REPLACE`, `MERGE`. 두 빌드의 `checkdb` 정상. `utf8_de_exp_ai_ci` 는 CI 빌드에 없어 돌리지 못했습니다.
- 메모리 검사(debug, `use_system_malloc=yes`, `MALLOC_PERTURB_=165`): 같은 SQL 에서 assert 와 코어 없음.
- 속도(release, 직렬, 50만 행, CPU 4개를 고정하고 번갈아 5회, 중앙값):

| 질의 | develop | 이 PR | 시간 | 명령어 수 |
|---|---|---|---|---|
| `to_char (dt, 'YYYY-MM-DD HH24:MI:SS')` | 821ms | 433ms | -47% | -49% |
| `to_char (i, '999,999')` | 1,086ms | 787ms | -28% | -45% |
| `format (n, 2)` | 1,111ms | 673ms | -40% | -48% |
| `cast (n as varchar)` | 553ms | 434ms | -22% | -36% |
| `date_format (dt, '%Y-%m-%d')` | 637ms | 425ms | -33% | -31% |
| PK 조인 | 1,569ms | 1,437ms | -8% | -3% |
| PK 한 건 조회 1만 번 | 2,522ms | 2,556ms | +1% | -12% |

- `UPDATE` 4천 번의 시간은 디스크 때문에 같은 빌드에서도 11.5~30.5초로 흔들려 명령어 수로만 판단했습니다.
- shell 실패 2건: `check_option` 은 CBRD-28871, `_06_partition_extend` 는 CBRD-26787 로 이미 알려진 실패입니다.

## Existing Comments

없음. 작성자가 discussion_r5043467731 에 답하고 고쳤습니다. greptile 의 메모리 확보 실패 지적은 `f7b77e3e0c` 에서 고쳐지고 답이 달렸습니다.
