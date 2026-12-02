# PR #5246 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#5246](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5246)
**제목:** [CBRD-28032] Revise cbrd_26722 shell_perf testcase for the parallel bitmap heap lookup
**작성자:** ssihil
**HEAD SHA:** `5767eb428` (develop merge-base `9534367b8`)
**JIRA:** CBRD-28032 (Improve Function/Performance, Resolved; 엔진 PR CUBRID/cubrid#8627, `59e357e08` 머지 완료) / 대상 TC 이슈: CBRD-26722 (엔진 PR #7062, 기존 TC #4724)
**TC PR:** 이 PR 자체가 TC 수정 PR (`shell_perf/_40_guava/cbrd_26722/cases/cbrd_26722.sh` 1개 파일, +49/-18)
**리뷰 일시:** 2026-11-30
**리뷰 결정:** `CUBRID/cubrid-testcases-private-ex#5246` Approve (인라인 제안 1건: `cbrd_26722.sh:224-233`), 엔진 PR 리뷰 없음(머지 완료)

> **TL;DR** (Non-blocking): `lookup` 정확성 검사(case 9)에 `heap` 허용 인자를 더해 CBRD-28032의 병렬 bitmap heap scan trace를 통과시키고 `per_ratio_index`를 `0.65`(2.86배)로 완화한 수정은 둘 다 타당하다. 다만 `index` 비율이 `5.81x`에서 `4.24x`로 내려간 이유를 주석이 `qa13` 장비의 병렬화 저하로 돌리지만, 실측상 원인은 직렬 커버링 인덱스 스캔을 35.9% 줄인 `CBRD-28031`과 `CBRD-28141`이며 `4.00x`와 `4.07x`의 비교 방향(`above`)도 뒤집혀 있어 주석 정정을 권한다.

## Summary

- **변경 요약**: `shell_perf/_40_guava/cbrd_26722/cases/cbrd_26722.sh`에서 `lookup` 형태가 `bitmap heap lookup`(인덱스로 모은 행 위치를 파일 순서로 한 번씩 읽는 힙 조회)의 `heap` 병렬 라인을 허용하도록 `check_correct`/`measure_shape`에 5번째/8번째 선택 인자를 추가하고, `per_ratio_index`를 `0.75`(4.00배)에서 `0.65`(2.86배)로 완화한다.
- **주요 이슈**: `index` 비율 하락 원인의 주석 오기(`host-calibration change` -> 실제로는 `CBRD-28031`+`CBRD-28141`의 직렬 경로 가속) 및 같은 문단의 비교 방향 오기(`above` -> `below`, 209행 소제목 참조) 1건.
- **확인 필요 사항**: 없음.

---

## Findings

### Non-blocking (should consider)

- `shell_perf/_40_guava/cbrd_26722/cases/cbrd_26722.sh:201-209, 224-233` -- 주석이 `index` 비율 하락(`11.5.0.2834-e98bdd8` 5.43x~6.19x -> `11.5.0.3116-509ca2c` 4.07x~4.36x)을 `qa13` 장비의 병렬화 저하(`host-calibration change`)로 적었다. 같은 호스트에서 1,000,000행(`col1 <= 500000`, 500,000키) 5회 `perf stat -e instructions:u`로 release 빌드를 재면, `CBRD-28031`(`6a1bb273ff`, `qexec_covered_visit`(커버링 인덱스 행을 중간 리스트 없이 B-tree 리프 래치 아래서 바로 집계하는 경로), `use_desc_index` 제외)이 직렬 `idx_ser`를 `8,214M -> 5,829M`(-29.0%)으로 줄이고 `CBRD-28141`(`a617e19b79`, 리프 단위 상한 키 비교, 병렬 스캔 미변경)이 `5,829M -> 5,302M`(-9.0%)으로 더 줄여 `e98bdd8` 대비 `idx_ser`가 -35.9%(`8,267M -> 5,302M`) 준 반면 `idx_par`는 -7.6%(`7,672M -> 7,087M`)만 줄었다(`desc_ser`는 `7,713M -> 7,729M`으로 변동 없음). `per_ratio_index=0.65` 완화 자체는 `heap` 항목(`CBRD-27361`, lines 211-216)과 같은 구조로 타당하지만, 주석이 장비 탓으로 남으면 추후 재보정 시 실제 엔진 변화와 `index`/`desc` 차이를 가린다. 같은 문단 227-228행의 `the old 4.00x bar sat 1.8 per cent above the slowest ratio`도 최솟값 `4.07x`보다 아래(`below`, 1.7%)가 맞고 209행의 `see "The index threshold" below`도 아래에 대응 소제목이 없어 함께 정정하는 편이 명확하다.
  ```bash
  # On the daily-regression host (qa13, 32 cores) the covering index scan parallelizes
  # less: on 11.5.0.3116-509ca2c seven cold repetitions of 5 runs each ran 4.07x
  # to 4.36x (min 4.07, mean 4.24, spread 7.0%), so the old 4.00x bar sat 1.8 per
  # cent above the slowest ratio ... so this is a host-calibration change, not a regression.
  ```

## JIRA -> Engine PR

엔진 PR #8627(CBRD-28032, `59e357e08`, 2026-11-26)과 #7062(CBRD-26722, `0c6088ab3`, 2026-05-27)는 모두 `develop`에 머지됐다. 이 PR은 데일리 리그레션 NOK를 반영하는 TC 수정 PR이므로 엔진 PR 구현 판정은 이번 범위에 들지 않는다.

| 항목 (CBRD-28032 / CBRD-26722 관련 범위) | 상태 (`develop` `b57d4f7bfc` + PR #5246) | 판정 |
|---|---|---|
| CBRD-28032 trace 변경 대응 (`SCAN (bitmap heap lookup: ...)` 아래 `(parallel workers: N, heap time: ...)`) | `check_correct` 5번째 인자 `allow="heap"` 추가, `lookup` case 9 통과 (`w=8`, `other=0`, `serpar=0`) | 충족 |
| CBRD-26722 기존 가드 유지 (인덱스 병렬 중단·예상외 kind·직렬 병렬·값 오류 검출) | 실제 trace 기반 음성 대조 4종 모두 기존과 동일하게 검출 확인 | 충족 |
| case 6 `per_ratio_index` 완화 (`0.75 -> 0.65`, 2.86x) | `CBRD-28031`+`CBRD-28141`로 `idx_ser` -35.9% 가속 확인; 임계값 자체는 타당, 주석 사유·문구는 Finding 1 | 부분 (Non-blocking 1건) |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| case 9 (`lookup` 정확성): `index`+`heap` 병렬 라인 허용, 직렬 0줄, 5회 값 `[500000 24750000]` 일치 | `develop` `b57d4f7bfc` release 컨테이너 CTP `cbrd_26722-9 : OK` (`actual workers=[8], other=0, serpar=0`); 기존 스크립트는 같은 trace에서 `other=1` NOK 확인 | 통과 |
| 음성 대조: `index` 병렬 누락 / `temp` 추가 / `index` 형태에 `heap` 출현 | 실제 `lookup` trace 변조 검증: 각각 `w=none` / `other=1` / `other=1`로 NOK 분기 도달 확인 | 통과 |
| case 6 (`index` 비율): `per_ratio_index=0.65` (2.86x) | 작성자 qa13 7회 4.07x~4.36x; 공유 호스트는 2.43x NOK(장비 부하 차이, 임계값 기준 아님) | 통과 (주석 수정 권장) |
| debug 빌드 자가 스킵 | `develop` `b57d4f7bfc` `optdebug`(assert를 켠 디버그 빌드) 컨테이너 CTP `1/1 OK` (`cbrd_26722-1 : OK`, 1s, 코어 0개) | 통과 |
| 동반 TC 무영향 확인 (`sql/_36_guava/cbrd_26722`, `shell/_40_guava/cbrd_26722`) | `sql`은 PR #4318에서 기반영; `shell/_40_guava/cbrd_26722/cases/cbrd_26722.sh`는 `other` 가드 없음 확인 | 통과 |

TC 파일 검토:
- `bash -n` 통과, 판정 수 14개 유지(`.result` 14줄 + CTP 타임스탬프 1줄 = 15줄), `local` 변수(`allow`, `kinds`) 선언 및 `[ ]` 진입 전 변수 할당 준수.
- `write_nok` 인자에 새 glob 문자 없음(`|`는 glob 문자가 아니며, `[${expect}]`는 기존 유지).
- PR 제목(`[CBRD-28032] ...`), 본문 첫 줄 JIRA 링크, 커밋 메시지 형식(`Revise ...`) 모두 `shell/AGENTS.md` 규칙과 일치.
- 판정: 승인 가능(Approve 또는 주석 수정 요청 후 Approve).

## TLA+ Verification

- 판정: 면제 (TC 전용 PR로 엔진 실행 구문 변경 없음; 사용자 요청으로 TLA+ 검증 제외)

## Runtime Verification

| 실행 | 빌드 (SHA, `libcubrid.so` sha256 앞 16자) | 종류 | TC ref | 결과 |
|---|---|---|---|---|
| 로컬 컨테이너 CTP (`just ctp shell_perf _40_guava/cbrd_26722`, pin `data_buffer_size=512M,parallelism=4,max_parallel_workers=100`) | `b57d4f7bfc` (`f38d4b794403757f`) | `optdebug` | `refs/pull/5246/head` (`5767eb428f21`) | **1/1 PASSED** (`cbrd_26722-1 : OK`, 자가 스킵 1s), 코어 0개 |
| 로컬 컨테이너 CTP (`just ctp shell_perf _40_guava/cbrd_26722`, 동일 pin, 공유 32코어 호스트) | `b57d4f7bfc` (`159754aa67af42b3`) | `release` | `refs/pull/5246/head` (`5767eb428f21`) | 11/14 OK / 3 NOK (case 6 `index` 2.43x, case 12·13 heap 절대 기준값; 공유 호스트 한계), case 9 `lookup` OK (`3.29x`, `workers=8`, `other=0`), 코어 0개, 329s |
| 작성자 검증 (PR 본문, qa13 32코어) | `11.5.0.3116-509ca2c` | `release` / `debug` | `5767eb428f21` | `release` 14/14 OK (미수정본 case 9 `other=1` NOK), `debug` 1 OK |

`index` 비율 하락 원인 대조 (`perf stat -e instructions:u`, CS 모드 release, `tbl` 1,000,000행, `col1 <= 500000` 5회 합계, `cubrid.conf` 기본값 + `data_buffer_size=512M`):

| 빌드 (`release`) | `idx_ser` | `idx_par` | `desc_ser` | `desc_par` | `lkp_ser` | `lkp_par` |
|---|---:|---:|---:|---:|---:|---:|
| `e98bdd885a` (`11.5.0.2834`, 기준선) | 8,267M | 7,672M | 7,713M | 7,695M | 12,135M | 12,706M |
| `1c4b5e3cf0` (`CBRD-28031` 직전) | 8,214M | 7,675M | 7,661M | 7,702M | 12,129M | 12,741M |
| `6a1bb273ff` (`CBRD-28031`, `qexec_covered_visit`) | 5,829M (-29.0%) | 7,079M (-7.8%) | 7,662M (0.0%) | 7,113M | 12,214M | 12,681M |
| `131af8f86e` (`CBRD-28141` 직전) | 5,829M | 7,086M | 7,661M | 7,120M | 12,148M | 12,627M |
| `a617e19b79` (`CBRD-28141`, 리프 상한 비교) | 5,302M (-9.0%) | 7,087M (0.0%) | 7,661M (0.0%) | 7,120M | 11,621M | 12,628M |
| `b57d4f7bfc` (최신 `develop`) | 5,302M (-35.9%) | 7,087M (-7.6%) | 7,729M | 7,116M | 10,034M (-17.3%) | 10,676M (-16.0%) |
