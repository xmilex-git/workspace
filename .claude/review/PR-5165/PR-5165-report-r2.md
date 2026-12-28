# PR #5165 코드 리뷰 보고서 (2차, 증분)

**PR:** [CUBRID/cubrid-testcases#5165](https://github.com/CUBRID/cubrid-testcases/pull/5165)
**제목:** [CBRD-27094] Revise testcase for cbrd_24843_1
**작성자:** kiho-um
**HEAD SHA:** `09ed7137c323be40768fba0f4aa7808915874fc9` (develop merge-base `3381560207`)
**범위:** 1차 Approve(6385438971) 시점 `7b283601c`부터 head까지 커밋 5개
**JIRA:** CBRD-27094 / 엔진 PR CUBRID/cubrid#7622 머지 완료
**TC PR:** 이 PR 자체 (TC 전용 수정)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** TC PR #5165 Approve (본문만, 인라인 없음)

> **TL;DR** (Non-blocking): develop 병합에서 빠진 내용이 없고, 새 답지는 최신 develop의 optdebug와 release에서 통과한다. 지적 없음.

## Summary

- **변경 요약**: 정렬 키 `c.b, c.a`, comma 문법 라벨 추가, 라벨 1~12 재번호, recompile 이유 주석, develop 병합
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

엔진 코드 변경은 없다. 아래는 `7b283601c` 이후 답지 변경 전부다 (numstat +43/-19).

| 형태 | 커밋 | 줄 수 |
|---|---|---|
| rewritten query 끝 `order by ?` -> `order by ?, ?` | `eab9b0d00` | 12줄 교체 |
| comma 문법 질의의 라벨 블록 6개 | `ab6bf1655`, `bb43f7943` | 24줄 추가 |
| `(batch skipped: interpreted data filter)` (CBRD-28184) | `74cd77dde` | 2줄 교체 |
| 라벨 번호 | `09ed7137c` | 11줄 교체 (1차 답지 기준으로는 5줄) |

- 작성자의 "라벨 줄만 바뀌었다"는 `09ed7137c`에 대한 말이고 맞다.
- 병합 `74cd77dde`는 develop 부모 `3381560207`과 이 PR의 두 파일만 다르다. 그 부모가 답지에 넣은 2줄은 head에 그대로 있다.
- develop 답지(`3381560207`)와 비교: 결과 12블록 54행 같음, 블록마다 b 오름차순. SORT/ORDERBY 줄, `order by ?, ?`, 들여쓰기를 되돌리면 플랜과 trace 12블록의 차이 0줄.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| t_parent 유지 (Case 1~6, 9~12) | 답지의 rewritten query와 플랜이 develop 답지와 같음 | 충족 |
| t_parent 제거 (Case 7, 8) | rewritten query가 t_child 하나만 읽음 | 충족 |
| 행 순서 고정 | `c.a`가 PK라 `c.b`가 겹쳐도 순서가 하나로 정해짐 | 충족 |

- sjkimxxx 지적 2건 반영 확인: 라벨이 파일 순서로 1~12, recompile 이유가 44~46행 주석에 있음.
- 헤더 Coverage, `evaluate`, 답지의 라벨 12개 문구가 같다. 헤더에 `;` 없음. 두 파일 모두 ASCII, CR 0.
- recompile을 뺀 실행은 하지 않았다. 그 효과는 작성자 실험에 근거한다.

판정: Approve.

## TLA+ Verification

해당 없음: TC 저장소의 `.sql`/`.answer` 두 파일만 바꾼다.

## Runtime Verification

실행 디렉터리는 결과를 옮겨 적은 뒤 지웠다. testcase ref는 모두 `pull/5165/head` = `09ed7137c`, 빌드는 develop `6999c2b130` CI 타르볼 (11.5.0.3705), 대상은 `_13_issues/_23_1h`이다. PR head에는 SQL CI 결과가 없어 직접 돌렸다.

| 실행 | 빌드 | 결과 |
|---|---|---|
| `sql` | optdebug (`libcubrid.so` `edcd6c0452c7`) | 29/29, core 0 (`sql-20261223T152349Z-2554904`) |
| `sql_by_cci` | optdebug | 29/29, core 0 (`sql_by_cci-20261223T152548Z-2569620`) |
| `sql` | release (`b73c67f580ba`) | 29/29, core 0 (`sql-20261223T152755Z-2581734`) |
