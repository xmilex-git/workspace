# PR #9482 게시용 코멘트 (3차)

## CUBRID/cubrid#9482
리뷰 이벤트(메타데이터): APPROVE, commit `1adb818718`

### 본문

`1adb81871` 의 CI debug 빌드를 `read_only=yes` 로 띄워 확인했습니다. 함수가 abort 하는 질의는 develop 과 같은 오류로 끝나고 서버가 계속 돕니다. 함수가 그 오류를 잡고 계속 가는 질의도 `412505acb` 에서는 서버가 멈추고, 이 커밋에서는 develop 과 같은 결과가 나옵니다.

코드로만 확인하셨다고 한 다시 잠그는 경우도 돌렸습니다. 아래 함수가 쉬는 동안 다른 세션(`csql --sysadm --write-on-standby`)이 `p` 의 분할 키를 바꿨습니다.

```sql
create or replace function g (i int) return int as
  v int;
begin
  begin
    select sr.next_value into v from db_root;
  exception when others then v := -1;
  end;
  select sleep (4) into v from db_root;
  select count (*) into v from p;
  return v;
end;
select /*+ ORDERED USE_NL(p) NO_PARALLEL_QUERY */ a.k, g (p.x) from a, p where p.k = a.k;
```

`412505acb` 는 잠금이 다시 있어 assert 를 지나가고, 이미 해제한 캐시 항목의 자리에 식을 넣었습니다. `1adb81871` 은 자리를 건드리지 않고 식을 해제합니다. 잠금만 확인했다면 이 경우가 남았을 것이라, 트랜잭션 번호까지 보는 것이 맞습니다.

## CUBRID/cubrid-testcases-private-ex#6147
리뷰 이벤트(메타데이터): APPROVE, commit `e0c0c4597a`

### 본문

`1adb81871` 의 CI debug, release 빌드에서 여섯 판정이 모두 OK 입니다. `412505acb` debug 에서는 `cub_server` 가 코어를 남기고 멈춥니다.
