# PR #8440 / #4075 리뷰 코멘트 (5차 게시본)

## CUBRID/cubrid#8440 (`bf4eaa4b25459d74c2e9059954c34c2e07ebf80b`, `APPROVE`)

`8e2d969e0e`는 지난 리뷰의 `PT_TYPE_OBJECT` + analytic 컬럼 위치 보정과 `ORDER BY` 위치 키 복사 시 `item->next` 분리를 반영했고, `ea482f3e26`의 `mq_share_pass_view ()`도 단일 파생 테이블만 남는 병합 경로에 한해 `orig_view`를 넘기면서 기존 `mq_share_same_text ()` 비교를 거치는 것을 확인했습니다.

shparkcubrid님이 [이전 리뷰](https://github.com/CUBRID/cubrid/pull/8440#pullrequestreview-6106054560)에서 보고한 `use_hash` 4중 참조 뷰(`cv_lj`) 크래시는 원인을 확인해 `bf4eaa4b25`로 직접 수정해 올렸습니다. `arm1`의 `HASHJOIN` outer 스캔이 끝나면서 `qexec_clear_xasl_for_parallel_aptr ()`가 `XASL_LINK_TO_REGU_VARIABLE` 스칼라 부질의를 초기화하고 부모 블록이 이를 다시 실행할 때, `px_query_executor::run_jobs ()`가 첫 실행에서 세운 `m_has_job`을 내리지 않아 두 번째 실행에서 같은 `XASL_NODE`가 메인 스레드와 워커 스레드에 동시에 돌면서 `pgbuf_ordered_unfix_debug ()`의 `assert_release (holder != NULL)`를 밟고 있었습니다. `CTE_PROC` 자식 executor가 워커 task를 먼저 띄울 때 루트 executor가 워커의 `-539` 에러 대신 `-4`(`ER_INTERRUPTED`)를 돌려주고 `pl_session` 인터럽트를 남기는 경로도 `m_interrupt_p`/`m_error_messages_p`를 루트 소유 공유 상태로 묶어 함께 정리했습니다.

`bf4eaa4b25` 기준 optdebug/release 빌드에서 `cv_lj` 4중 참조 질의와 뷰 없는 동일 형태(각 2199행), 워커/CTE 에러 전파 케이스(`-539`), 4차 회귀 케이스(`use_system_malloc=yes`, `MALLOC_CHECK_=3`)와 `#4075`(`5a4ed4a343`) 기준 컨테이너 CTP `sql`(193/193), `sql_by_cci`(5/5) 통과를 확인했습니다.

## CUBRID/cubrid-testcases#4075 (`5a4ed4a343b94b082bb02e805180dce3a322a411`, `APPROVE`)

`fde2f9d57a`의 `R15`/`S24`와 `5a4ed4a343`의 `S25`~`S30`, `N13`~`N14` 추가분을 확인했습니다. 엔진 PR `bf4eaa4b25` optdebug 빌드에서 변경된 5개 디렉터리 대상 컨테이너 CTP `sql`(193/193)과 `cbrd_27351`·`cbrd_28126`·`cbrd_28390` 대상 `sql_by_cci`(5/5)가 모두 실패·코어 없이 통과합니다.
