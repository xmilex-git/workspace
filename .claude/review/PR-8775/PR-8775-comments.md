# PR #8775 게시용 리뷰 코멘트

아래 코멘트는 `voice-guide.md` 기준으로 작성했으며, 사용자 승인 전까지 GitHub에 게시하지 않습니다.

---

## 1. Engine PR: CUBRID/cubrid#8775

- **Review Event:** `APPROVE`
- **HEAD SHA (`commit_id`):** `ce3de4d62f35d21244648effba0687f00b321c37`

### Top-level body

`expr_cell_once_value ()` 가 26개 커널의 입력 셀을 메모이제이션으로 따라가면서 순환 없이 종료하고, 커널 스텝은 제자리에서 행마다 돌아 필터 공유 계약이 깨지지 않는 것을 확인했습니다. `optdebug` CS 빌드에서 `merge-base`(`36a047bebd`)와 이 PR(`ce3de4d62f`)을 대조해 직렬, 병렬(`parallel workers: 4`), `use_system_malloc=yes` 환경 모두 결과 136행이 같고 `RAND ()`/세션 변수/컬럼 위 `CAST` 는 캐시하지 않는 것도 확인했습니다. 최신 `develop`(`b57d4f7bfc`, PR #8660 포함)과도 충돌 없이 합쳐지며, 지연 `NVL` 한 건만 인라인으로 남겼습니다.

### Inline comment 1

- **Target:** `src/query/expr_compile.c:5364` (`side: "RIGHT"`)

이 루프는 `alias_of < 0` 인 첫 스텝을 셀 생산자로 잡아 `jump_null_arith` 나 `jump_null_nullif` 같은 체크 스텝(`alias_of >= 0`)을 건너뜁니다. 그런데 우변이 실패할 수 있는 `NVL` 은 `expr_compile_node_arith ()` 에서 `EXPR_KID_jump_notnull_nvl` 을 `alias_of == -1` 로 `EXPR_KID_nvl` 앞에 끼워서, 루프가 체크 스텝에서 멈추고 `case EXPR_KID_nvl:` 에 닿지 못합니다. `optdebug` CS 빌드에서 `CONCAT (CAST (NVL (CAST (NULLIF (?, '') AS INT), 10 / ?) AS VARCHAR (20)), '_1')` 을 돌려보면 지연 `NULLIF` 나 `+` 와 달리 `T_CONCAT` 이 행마다 계산으로 남습니다. 조건에서 `EXPR_KID_jump_notnull_nvl` 도 함께 건너뛰거나, 지연 `NVL` 을 의도적으로 뺀 것이라면 주석에 적어 두는 것은 어떨까요?

---

## 2. Private TC PR: CUBRID/cubrid-testcases-private-ex#5193

- **Review Event:** `APPROVE`
- **HEAD SHA (`commit_id`):** `4c170c086653920139dd1a2f37d0a780bec0e22e`

### Top-level body

`optdebug` 컨테이너 CTP 로 `shell/_40_guava/cbrd_28250` 을 돌려 `merge-base`(`36a047bebd`)와 최신 `develop`(`b57d4f7bfc`)에서 NOK 3(c1a, c1b, c1c) / OK 18, PR head(`ce3de4d62f`)에서 OK 21/21 로 본문과 같은 결과를 확인했습니다. CS/SA 재실행과 `CAST` 실패 뒤 재실행, 종료부 정리까지 빠진 부분이 없습니다.

---

## 3. Public TC PR: CUBRID/cubrid-testcases#4498

- **Review Event:** 생략 (변경 파일 없는 빈 draft PR)
