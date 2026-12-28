# CUBRID/cubrid#9471 (event: APPROVE, head 92deffd8fe)

`COUNT(*)` 가 두 배로 나오던 문제가 `92deffd8fe` 에서 고쳐진 것을 확인했습니다. 100,000행 테이블에서 네 세션이 `insert ... limit 600; rollback;` 을 되풀이하는 동안, 저장된 플랜으로 아래 질의를 40초씩 돌렸습니다. 포기한 실행은 모두 병렬 스캔으로 넘어갔습니다.

| 질의 (release) | `6efac17a61`: 포기 / 틀림 | `92deffd8fe`: 포기 / 틀림 |
|---|---|---|
| `select max(a), count(*)`, 파티션 없음 | 962 / 962 | 917 / 0 |
| `select max(a), count(b)`, 파티션 없음 | 949 / 949 | 923 / 0 |
| `select max(a), count(*)`, 파티션 3개 | 621 / 621 | 657 / 0 |
| `select max(a), count(b)`, 파티션 3개 | 633 / 633 | 670 / 0 |

`b` 는 NOT NULL 열입니다. debug 빌드에서는 직렬 스캔을 섞어 포기 44번이 모두 맞았고 assert 가 없었습니다. JIRA 본문도 확인했습니다. 빠르게 고쳐 주셔서 감사합니다.

# CUBRID/cubrid-testcases#5375 (event: APPROVE, head 53ba0ff8c9)

Case 9 가 수정 전을 잡아내는 것을 CTP 로 확인했습니다. CUBRID/cubrid#9471 의 `6efac17a61` 에서는 release 와 debug 모두 Case 9 의 네 질의만 120000 으로 틀리고, `92deffd8fe` release 에서는 통과합니다. `92deffd8fe` debug 는 csql 로 돌렸고 Case 7~9 의 값이 답안과 같습니다.
