# PR #8746 Review Comments (Post-Ready Drafts — Round 2)

> 본 문서는 사용자 승인 후 GitHub API로 게시할 Round 2 리뷰 메타데이터 및 코멘트 본문 초안입니다. 코멘트 본문은 코드 블록(` ```markdown ... ``` `) 안에 분리되어 있습니다.

---

## 1. CUBRID/cubrid#8746

- **repo**: `CUBRID/cubrid`
- **pr_number**: `8746`
- **commit_id**: `debc9b9061014ab5403be9a23c4a94ee282d53bc`
- **event**: `APPROVE`

### Top-level Review Body (`body`)

```markdown
`debc9b906`에서 `qexec_start_class_spec_scan`이 `qexec_next_scan_block`의 클래스 진입과 전환 때마다 `S_INDX_SCAN`에 `scan_reset_scan_block`을 호출하도록 고친 부분 확인했습니다.
`optdebug` 빌드에서 앞서 `SIGABRT`가 나던 비커버링 `NO_COVERING_IDX` 재스캔과 커버링 `SEMI`/`ANTI` 케이스를 다시 돌려 보니 모두 `USE_HASH` 결과와 일치합니다.
PR 본문 Remarks의 `PARALLEL(4)` 직렬 실행 설명 정정도 확인했습니다.
```

---

## 2. CUBRID/cubrid-testcases#4455

- **repo**: `CUBRID/cubrid-testcases`
- **pr_number**: `4455`
- **commit_id**: `fb19633024bcfed9d280d2fd080584e72d2487bd`
- **event**: `APPROVE`

### Top-level Review Body (`body`)

```markdown
`fb1963302`에서 Case 3 설명 정정과 함께 Case 8에 커버링·비커버링(`i.v = 3`, `NO_COVERING_IDX`) 및 `SEMI` 뒤 조인 인덱스 스캔 케이스와 `--@queryplan`을 추가한 부분 확인했습니다.
`optdebug` 빌드에서 Case 1~8 전체 실행과 `.answer` 일치 확인했습니다.
```

---

## 3. CUBRID/cubrid-testcases-private-ex#5156

- **status**: skipped (변경 파일 0건, empty draft)
