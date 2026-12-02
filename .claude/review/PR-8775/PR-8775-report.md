# PR #8775 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8775](https://github.com/CUBRID/cubrid/pull/8775)
**제목:** [CBRD-28250] Compute a generic step once per execution over a kernel that only converts or combines values of the execution
**작성자:** soheejung-cs
**HEAD SHA:** `ce3de4d62f` (develop merge-base `36a047bebd`)
**JIRA:** CBRD-28250 (Improve Function/Performance, Confirmed) / 연관: CBRD-28120 (Resolved/Fixed)
**TC PR:** CUBRID/cubrid-testcases#4498 (빈 draft, `tc/pr-8775` `3c2c09c545`) / CUBRID/cubrid-testcases-private-ex#5193 (`tc/pr-8775` `4c170c0866`)
**리뷰 일시:** 2026-11-30
**리뷰 결정:** 엔진 PR #8775 Approve (인라인 제안 1건) / TC PR #5193 Approve (public TC PR #4498 빈 draft 생략)

> **TL;DR** (Non-blocking): 머지를 막는 결함은 없다. `expr_cell_once_value()`가 순수 변환/산술 커널의 입력 셀을 메모이제이션으로 추적해 `generic step`(전용 커널이 없는 연산자를 인터프리터 본문으로 실행하는 스텝)의 실행당 1회 계산을 이어 주며, 우변이 실패할 수 있는 지연 `NVL`만 `EXPR_KID_jump_notnull_nvl`에 막혀 행마다 계산으로 남는다.

## Summary

- **변경 요약**: `expr_generic_operand_fixed()`에 셀별 메모이제이션을 둔 `expr_cell_once_value()`를 추가해 26개 순수 커널 위의 `generic step`도 실행당 한 번 계산하도록 확장
- **주요 이슈**: `src/query/expr_compile.c:5362-5369`에서 `EXPR_KID_jump_notnull_nvl`이 `alias_of == -1`로 앞에 놓여 지연 `NVL`이 `case EXPR_KID_nvl:`에 닿지 못함 (Non-blocking)
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

- `src/query/expr_compile.c:5362-5369` — `expr_cell_once_value()`가 `alias_of < 0`(다른 스텝의 슬롯을 빌려 쓰는 스텝은 `alias_of >= 0`에 원본 인덱스를 기록함)인 첫 스텝을 생산자로 택하는데, 우변이 실패할 수 있는 `NVL`은 `expr_compile_node_arith()`(`src/query/expr_compile.c:6127`)가 슬롯 없는 `EXPR_KID_jump_notnull_nvl`을 `alias_of == -1`로 `EXPR_KID_nvl` 앞에 끼우므로 지연 `NVL` 위 `generic step`은 `case EXPR_KID_nvl:`에 닿지 못하고 행마다 계산된다. `optdebug`(어설션이 켜진 최적화 디버그 빌드) CS(클라이언트-서버 모드) 실측에서 `CONCAT(CAST(NVL(CAST(NULLIF(?, '') AS INT), 1) AS VARCHAR(20)), '_1')`은 `once per execution`이 붙고 `CONCAT(CAST(NVL(CAST(NULLIF(?, '') AS INT), 10 / ?) AS VARCHAR(20)), '_1')`은 붙지 않으며, 같은 꼴의 지연 `NULLIF`와 지연 `+`는 `alias_of >= 0`이라 붙는다.
  ```c
  for (j = 0; j < bctx->n_steps; j++)
    {
      if ((intptr_t) bctx->steps[j].out_cell == c && bctx->steps[j].alias_of < 0)
        {
          step = &bctx->steps[j];
          break;
        }
    }
  ```

## JIRA -> Engine PR

CBRD-28250에는 첨부 문서(`design.md`, `test.md`)가 없고 이슈 본문의 Acceptance Criteria 3건이 기준이다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC 1: 재현 질의의 `CONCAT`과 `LIKE` 경계 2개가 실행당 1회 계산 | `ce3de4d62f` trace에서 4개 스텝 모두 `(slot, once per execution)` 확인(CI 45936349680, 로컬 CTP `cbrd_28250` c1a-c1c) | 충족 |
| AC 2: 결과/오류가 develop과 일치(CS/SA, NULL -> 값 재실행) | `cbrd_28250` CS/SA 21/21 통과, live CS `optdebug` 대조 136행 0 diff(직렬, 병렬 4 workers, `use_system_malloc=yes`) | 충족 |
| AC 3: 같은 꼴의 시간 측정 기록 | PR Remarks에 200만 행 REF(`f58282341`) vs NEW 직렬/병렬 표 기재(이슈 꼴 2.30 -> 0.75 s / 0.61 -> 0.19 s) | 충족 |

연관 이슈: `CBRD-28120`(PR #8623, Resolved/Fixed)의 후속 작업이며 동일 결함 중복 이슈는 없다.

## TC PRs

시나리오는 PR 본문 검증 항목과 `CUBRID/cubrid-testcases-private-ex#5193`(`shell/_40_guava/cbrd_28250/cases/cbrd_28250.sh`) 기준이다. `CUBRID/cubrid-testcases#4498`은 변경 파일이 없는 빈 draft로 별도 리뷰가 필요 없다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| c1a `payload LIKE CONCAT(NULLIF(?, ''), '%')` trace 4 step | #5193 `c1a`, merge-base NOK / head OK | 통과 |
| c1b CAST 두 겹 trace 4 step | #5193 `c1b`, merge-base NOK / head OK | 통과 |
| c1c `note = CONCAT(LOWER(NULLIF(?, '')), '_1')` trace 2 step | #5193 `c1c`, merge-base NOK / head OK | 통과 |
| c2/c3 준비문 재실행(`''`/값/`NULL`/값, CS + `SA_MODE`(단독 실행 빌드 모드)) | #5193 `c2a-e`, `c3a-b`, CS/SA OK | 통과 |
| c4 CAST 실패(`'abc'`) 뒤 `'7'` 재실행(CS + SA) | #5193 `c4a-b`, CS/SA OK | 통과 |

TC 파일 검토: `cbrd_28250.sh`(147줄)는 21개 체크를 `write_ok`/`write_nok`로 판정하고 `abort()` 및 종료부에서 서버 중지, DB 삭제, 임시 파일 정리를 마친다. PR 본문의 수정 전 NOK 3 / OK 18, 수정 후 OK 21 주장이 로컬 컨테이너 CTP 실측과 일치한다. 판정: #5193 Approve 권고.

## TLA+ Verification

- 판정: 생략 (사용자 요청: TLA+ 제외)
- 모델/trace 실행 없음.

## Runtime Verification

- CI (`gha-ci` run `45936349680`, engine `ce3de4d62f`, `tc/pr-8775` public `3c2c09c545` / private `4c170c0866`): `build (debug)`(optdebug), `build (release)`, `test_sql`(17923, optdebug), `test_sql_by_cci`(17923, release), `test_medium`(975, optdebug), `test_shell`(3724, optdebug; shard 10에서 `cbrd_28250.sh` 9.1s 통과) 전체 pass.
- 로컬 컨테이너 CTP (`just ctp shell _40_guava/cbrd_28250`, `PR=8775` `4c170c0866`, optdebug CI 타볼 3종, core 0건):
  - merge-base `36a047bebd` (`libcubrid.so` `23b2d87b`): FAILED (NOK 3: c1a/c1b/c1c found 0, OK 18) — fail-before 재현.
  - PR head `ce3de4d62f` (`libcubrid.so` `e6b12d9c`): PASSED (OK 21/21) — pass-after 확인.
  - 최신 develop `b57d4f7bfc` (`libcubrid.so` `f38d4b79`, PR #8660 `2f1e842b09` 포함): FAILED (NOK 3: c1a/c1b/c1c, OK 18). `git merge-tree`로 `origin/develop`과 PR head의 충돌 없음 확인, PR #8660의 `expr_scan_side_once_step()`이 `n == 1` 단건 스텝만 페이지 배치(힙 페이지 단위 벡터 실행 경로) leaf로 허용하므로 커널 스텝을 낀 식은 배치에 잘못 오르지 않음 확인.
- 로컬 live CS `optdebug` 대조 (`36a047bebd` vs `ce3de4d62f`, `en_US.utf8`, `data_buffer_size=512M`, `parallelism=4`, `b28250` 2,000행 + `MD5` 채운 `bigp` 20,000행):
  - 전체 136행 결과 대조 BASE vs HEAD 0 diff. 병렬 스캔(`SHOW TRACE`에서 `parallel workers: 4` 확인), `relabel`(`COLLATE`), `extract_date`, `add_numeric`, 다이아몬드 산술, `CAST` 실패 뒤 재실행, `RAND()`/`@v`/컬럼의 비캐시 유지 모두 기대와 일치. 지연 `NVL` 1건만 `once per execution` 미적용 재현.
  - 메모리 검증: `ce3de4d62f` 복사본에 `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`로 동일 136행 CS 실행 — 0 diff, 어설션/크래시/누수 0건.
