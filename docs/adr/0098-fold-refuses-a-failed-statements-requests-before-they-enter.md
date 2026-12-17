---
status: accepted
date: 2026-12-17
---

# 폴드 세션은 실패한 문장의 요청을 서버에 들어가기 전에 거절하고, 문장은 요청이 돌아올 때의 오류로만 표시한다

CBRD-27549(develop `7722adcd0c`)는 문장에 표시를 남긴다. 문장의 서버 요청이 인터럽트, lock timeout 또는 deadlock으로 돌아오면 표시된다. 클라이언트가 그 오류를 지워도 문장은 그 오류로 실패하고, 표시된 문장이 보내는 요청은 정리 요청 20개(abort, query end, 세션 끝 등)를 빼고 거절된다. develop CS 클라이언트는 이 검사를 요청을 보내는 공통 함수(`network_cl.c`의 `net_client_request` 계열, `net_client_check_stmt_fail`)에서 한다. 폴드(CBRD-27430)의 client 절반은 요청을 보내지 않는다. 래퍼가 `enter_server ()`와 `exit_server ()` 사이에서 서버 함수를 직접 부른다. 그래서 #744가 develop을 머지한 뒤 폴드 세션에는 거절이 없었다([#747](https://github.com/xmilex-git/workspace/issues/747)). 표시는 남았지만 잘못된 자리에서 남았다. 서버 절반이 같은 스레드에서 `er_set ()`한 오류가 문장에 표시되었다.

fold base `2496eb7a4c` optdebug에서 재현했다. 행을 다른 세션이 잡고 있고 자동 커밋이 꺼져 있을 때 `set transaction lock timeout 1; select incr (c) from t where id = 1;`을 실행했다.

| 빌드 | 결과 |
|---|---|
| develop `7722adcd0c` CS | 0 rows, 오류 없음, c = 0(서버가 click counter의 lock timeout을 스스로 무시한다) |
| fold base | -73(lock timeout)으로 문장 실패 |

## 결정

1. **거절은 래퍼마다 `enter_server ()` 앞에서 한다.** `enter_server ()` 안에서 거절하면 `exit_server ()`가 표시된 오류를 보고 `abort_tran_on_error`를 다시 돈다(deadlock 표시라면 일방적 abort가 두 번 일어난다). 래퍼는 160개다. 각 래퍼는 develop CS에서 실패한 요청이 그 래퍼에 돌려주는 값과 출력(copy area NULL, OID NULL, 플래그)을 그대로 돌려준다. 대조표는 #747 해결 댓글에 있다. 빠뜨린 래퍼는 debug 빌드의 `enter_server ()` assert가 잡는다. 래퍼가 검사를 물은 요청 코드와 들어가는 요청이 같아야 하며, 정리 요청은 assert에서 빠진다.
2. **검사는 표시가 없을 때 thread_local 하나를 읽는 분기다.** `er_stmt_fail_blocks_request ()`는 `er_Stmt_fail_mark.err_id`만 읽는 inline이다. 표시는 문장 범위 안에서만 생기므로 깊이를 볼 필요가 없다. 거절 쪽은 `unlikely`다.
3. **문장은 요청이 돌아올 때 남은 오류로만 표시된다.** `enter_server ()`가 서버 절반의 깊이를 올리고, 깊이가 0이 아니면 `er_stmt_fail_note ()`는 표시하지 않는다. 가장 바깥 `exit_server ()`가 `abort_tran_on_error` 뒤에 그때의 오류를 표시한다. CS 클라이언트가 응답에 실려 온 오류를 표시하는 것과 같다. 서버 절반 안에서 도는 PL 콜백 문장은 자기 범위를 열 때 깊이를 0부터 센다(`er_stmt_fail_begin ()`이 바깥 깊이를 저장하고 `er_stmt_fail_end ()`가 되돌린다).
4. **thin csql과 관리 유틸리티의 요청(`CAS_FC_CSQL_REQUEST`)에는 CAS가 문장 범위를 열지 않는다.** 그 요청 안에서 도는 것은 클라이언트 프로그램 자체다. develop CS의 csql은 문장마다 범위를 열고 유틸리티는 열지 않으므로, 폴드에서도 프로그램이 여는 범위만 있다.
5. **SA는 develop SA 그대로 둔다.** develop SA 클라이언트에는 요청이 없으므로 거절도 없다.
6. **develop과 다른 점은 둘이다.** `locator_find_lockhint_class_oids`의 거절은 `tm_Tran_rep_read_lock`을 세우지 않는다(요청이 서버에 가지 않았으므로 락도 없다). develop `pl_call`이 실패할 때 초기화되지 않은 `error_code`를 돌려주는 UB는 따르지 않는다.

착지: 엔진 fork `cas-fold-v2` `f3af0c6aa1`, `df623a1d87`(base `3dd812c5d4`). 검증: 엔진 fork의 `unit_tests/fold/test_fold_stmt_fail.cpp` 항목과 `_mc` 쌍둥이, 160개 래퍼의 거절 요청 코드가 `enter_server ()`의 코드와 develop CS 래퍼의 `net_client_request*` 코드와 같다는 기계적 검사(불일치 0, #747 해결 댓글), private-ex `shell/_40_guava/cbrd_27430/cbrd_27430_stmt_fail`, private-ex develop의 `cbrd_27549_lock`(develop과 같이 18/18). 지워진 오류는 debug 전용 fault injection `FI_TEST_QMGR_EXECUTE_INTERRUPT_CLEARED`(1100000)로 만든다. client 절반이 query 실행 요청 직전에 인터럽트를 설정하고 지운다.

## Considered Options

- **`enter_server ()` 하나에서 거절**: 기각. 결정 1의 이중 abort가 생기고, 래퍼마다 다른 실패 값(`LC_ERROR`, `BTREE_ERROR_OCCURRED`, `0`, NULL)을 한 자리에서 돌려줄 수 없다.
- **서버 절반의 `er_set ()`도 표시하고, 서버가 무시하는 자리만 지움**: 기각. 서버가 오류를 스스로 무시하는 자리(click counter, 락 재시도, 백그라운드 경로)를 모두 찾아야 하고, 새 자리가 생기면 또 깨진다. 돌아올 때 표시하면 CS의 경계와 같아진다.
- **CSQL_REQUEST에도 CAS 범위를 유지**: 기각. 유틸리티가 develop에 없는 문장 실패를 겪는다(unloaddb가 지운 인터럽트 뒤 실패).

## Consequences

- 요청이 표시를 남기는 자리는 하나(가장 바깥 `exit_server ()`)다. 서버 절반에 오류 무시 자리를 더해도 거절에 영향이 없다.
- 새 래퍼는 `RETURN_IF_STMT_FAIL_REFUSED`나 `STMT_FAIL_REFUSES`를 `enter_server ()` 앞에 두어야 한다. 빠뜨리면 debug 빌드의 첫 호출에서 assert가 난다.
