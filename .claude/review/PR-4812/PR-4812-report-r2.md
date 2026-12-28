# PR #4812 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid-testcases#4812](https://github.com/CUBRID/cubrid-testcases/pull/4812)
**제목:** [CBRD-28627] Revise 12 isolation TCs to run sleep() in a correlated subquery so DML does not wait for a held heap page
**작성자:** zionyun
**HEAD SHA:** `b7ffd36125` (r1 `015c3e8269` + 1커밋, develop merge-base `ce80ba8367` = 현재 origin/develop, behind 0)
**JIRA:** CBRD-28627 (Resolved, 엔진 PR CUBRID/cubrid#8960 `87306c1252`)
**TC PR:** TC 전용 PR (isolation `.ctl` 12개, answer 변경 없음)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** #4812 APPROVE at `b7ffd36125` (오케스트레이터 확인 12-08), 게시 review 6233977452, 저장 본문 == 초안. 인라인 없음. JIRA 에는 쓰지 않음

> **TL;DR** (Non-blocking): r1 에서 요청한 같은 꼴 TC 5개가 `b7ffd3612` 에 r1 측정 때와 바이트 단위로 같은 상관 부질의 문장으로 들어왔습니다. r1 측정(87306c1 빌드에서 원래 문장 DML 대기 1.7~28.0초, 이 문장 0.0초, 값 차이 0줄)이 그대로 이 head 의 근거이고, 5개 모두 인덱스 스캔도 그대로입니다. 남은 지적이 없어 r1 에 적은 대로 승인을 권고합니다.

## Summary

- **변경 요약 (증분)**: `_01_ReadCommitted/` 의 insert_insert_lastinsertid_03, common_index 와 primary_key_column 의 update_select_11 / 13 에서 `sleep(N)` 을 `(select sleep(N) from db_root where coalesce(t1.id, 0) is not null)` 로 감싸고 앞 7개와 같은 이유 주석 2줄을 단 것. answer 변경 없음
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

r1 표 그대로입니다 (`PR-4812-report.md`). 증분은 엔진 동작에 관한 새 주장을 더하지 않습니다.

## TC PRs

기준: r1 과 같음. 증분 5개 TC 가 87306c1 이후 빌드에서 원래 시나리오대로 기다림 없이 돌고, 값과 인덱스 접근이 원래 문장과 같으면 통과.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| insert_insert_lastinsertid_03 (RC, C1 INSERT...SELECT 중 C2 INSERT) | 87306c1 원래 1.7초 -> 이 문장 0.0초, C1 결과와 `id > 7` 확인 값 차이 0줄, `u_t1_id` 인덱스 스캔 그대로 | 통과 |
| common_index update_select_11 (RC, 스캔 중 C1 UPDATE id=6) | 원래 28.0초 -> 0.0초, C2 6행과 최종 테이블 값 차이 0줄, `idx` 인덱스 스캔 그대로 | 통과 |
| common_index update_select_13 (RC, 스캔 중 C1 UPDATE id 5->6) | 원래 28.0초 -> 0.0초, 값 차이 0줄, `idx` 그대로 | 통과 |
| primary_key_column update_select_11 (RC) | 원래 28.0초 -> 0.0초, 값 차이 0줄, `pk_t1_id` 그대로 | 통과 |
| primary_key_column update_select_13 (RC, sleep(2)) | 원래 10.0초 -> 0.0초, 값 차이 0줄, `pk_t1_id` 그대로 | 통과 |
| r1 의 7개 | `015c3e8269..b7ffd36125` 에서 바뀌지 않음 (compare: 파일 5개만 변경) | 통과 (r1) |

TC 파일 검토: 증분 diff 는 `.ctl` 5개뿐이고 answer 는 그대로입니다. 바뀐 열 값은 원래와 같이 0 입니다. 새 주석 2줄에 `;` 이 없습니다. insert_insert_lastinsertid_03 의 머리말 25-26행 `;` 은 develop 부터 있던 줄이고 ctltool `parse.c` 가 `/* */` 안을 건너뛰어 이 PR 과 무관합니다. 본문 표와 검증 줄(3266 에서 5개 각 3/3 OK)이 증분과 맞습니다. 판정: **통과**.

## TLA+ Verification

해당 없음 -- 엔진 변경이 없는 TC 전용 PR 입니다. 증분 diff 는 `isolation/_01_ReadCommitted/**/*.ctl` 5개의 SELECT/INSERT 문장과 주석뿐입니다.

## Runtime Verification

- 기준선 재사용 (r1, 다시 돌리지 않음): `scratch/pr4812/smoke/cases/x08 x27 x28 x79 x80` 의 `c1r.sql` 이 이 PR head 의 새 문장과 바이트 단위로 같음 (`scratch/pr4812/r2/cmp.sh`, 5/5 identical). 그 문장의 두 세션 측정 `smoke/timing-extra-{pre,post}.txt`:
  - 빌드: gha-ci develop tarball debug 슬롯(optdebug) 11.5.0.3256-087079f (87306c1^) / 11.5.0.3257-87306c1, CS, `data_buffer_size=512M`
  - 3256: 원래/이 문장 모두 DML 0.0초. 3257: 원래 1.7 / 28.0 / 28.0 / 28.0 / 10.0초 (DML 이 SELECT 뒤에 끝남), 이 문장 5개 모두 0.0초 (SELECT 도중 끝남)
- 값 비교 (같은 출력, 시간 표기 제거 후 행 단위): 두 빌드 x 5개, 원래 vs 이 문장의 C1 결과 차이 0줄, 최종 테이블 확인 쿼리 차이 0줄
- 실행 계획 (r2 신규): optdebug 11.5.0.3258-38d40a8 (87306c1 이후, `~/optdebug/CUBRID-CBRD-28684`), SA 새 DB, 각 TC 준비 문장 뒤 `;plan simple`. 원래와 이 문장의 t1 접근이 같음: `Index scan(t1, u_t1_id, id=?)` (lastinsertid_03), `Index scan(t1, idx, id>?)` (common_index 2개), `Index scan(t1, pk_t1_id, id>?)` (primary_key_column 2개). 이 문장에는 `Sequential scan(db_root)` 만 더해짐 (`scratch/pr4812/r2/plan/`)
- ctltool 실행은 r1 과 같은 이유로 하지 않았습니다 (`just ctp` 에 isolation 스위트 없음, 호스트 `ctp.sh` 금지). 작성자 결과(WSL release 11.5.0.3266-d4aef36, 5개 각 3/3 OK)를 인용합니다.

## Existing Comments

- soheejung-cs: `b7ffd36125` 에 APPROVED (6233506035, 직접 실행 없음). zionyun 댓글 7504983826 이 5개 추가를 알림. 미해결 스레드 없음
