# PR 8855 post-ready comments (round 3)

grill 확정 2026-12-07 (Q1 = a, Q2~Q6 = 예). 남의 PR 의 CI 통과 여부는 리뷰 항목이 아니므로 CI 를 기다리지 않고 게시 (사용자 지시 12-07).

## CUBRID/cubrid#8855 (engine)

- review event: APPROVE
- commit_id: 1508a43ba240b2911945f1c076bf111509bad504

### top-level

지난 리뷰의 두 건과 jongmin-won 님이 남긴 두 건을 이 PR 빌드(1508a43ba, optdebug, CS 모드)와 develop merge-base(03d0e4e6f) 에서 다시 돌려 봤습니다. `p.a = 7.0`, `p.a = cast(7 as numeric(1,0))`, 그리고 부모 키에 7.0, 7e0, '7' 을 바인드한 경우 모두 develop 처럼 부모 조인 없이 `c.fk_t_child_p_a_p_b` 인덱스 스캔 하나로 실행되고, `p.a = 7.5` 는 0행입니다. FLOAT 열에 7e0, '7', INT 열에 7e0, NUMERIC(10,2) 열에 INT 를 바인드한 `order by` 와 NUMERIC(15,0) 열의 `cast(… as double)` 도 develop 과 같이 정렬을 건너뜁니다. `x = 5e0 and x = 6e0` 은 스캔하지 않고, `x = 1000 and x > 3` 은 선택도 1 의 항으로 남습니다. 리터럴만 다른 문장을 순서를 바꿔 이어 실행해도(세션 변수, BETWEEN, IN 목록, OR 이 섞인 경우 포함) 각 문장이 자기 행을 돌려줍니다. TC 디렉터리(_13_issues/_26_2h, _23_1h, 1002, cbrd_26353)는 develop 빌드에서 cbrd_28449, 1002 가 답안과 다르고, 이 PR 빌드에서는 cbrd_24843_2, cbrd_26353 까지 답안 그대로 통과합니다.

### src/optimizer/rewriter/query_rewrite_term.c:2218 (RIGHT)

산술 안의 치환 CAST 는 접지 않으니, 정수 열을 다른 타입 리터럴과 비교하면 `i * i` 가 실행 때 열 타입으로 계산됩니다. develop 은 NUMERIC 리터럴을 그대로 넣어 NUMERIC 으로 계산했기 때문에, develop 에서 행이 나오던 문장이 이 PR 에서는 에러로 끝납니다.
```sql
create table ta (id int primary key, i int); insert into ta values (3, 2000000000);
select id from ta where i = 2000000000.0 and i * i > 0;
-- develop: 1행 (id 3) / 이 PR: ERROR: Overflow occurred in multiplication context
```
`i + 0 = 2000000000.0` 은 두 빌드 모두 같은 에러라 쓴 그대로의 의미를 따르는 쪽으로 이해하고 있는데, SMALLINT·BIGINT 열도 같으니 본문 동작 변경 표에 적어 두는 것은 어떨까요?
한 가지 더, `i = 2000000000` 처럼 INT 리터럴이 들어가면 두 빌드 모두 1행이고 `i = 5 and i / 2 = 2` 도 맞게 나옵니다. 정수 열에는 CAST 대신 변환한 정수 값을 리터럴로 넣으면 develop 결과와 나눗셈을 함께 지킬 수 있지 않을까 싶은데, 이 방식은 직접 돌려 보지는 못했습니다.

## CUBRID/cubrid-testcases#4594 (TC)

- review event: APPROVE
- commit_id: 558b3133192353afa3312f0703f648d032586d24
- 인라인 없음.

### top-level

Case 17~19 가 들어가고 Case 7 과 1002 답안 4곳이 develop 으로 돌아간 것을 확인했습니다. develop merge-base 빌드(03d0e4e6f, optdebug)에서 cbrd_28449 는 답안과 214줄, 1002 는 22줄 다르고, 엔진 PR 빌드(1508a43ba)에서는 둘 다 통과합니다. 1002 의 develop 대비 차이는 INT, NUMERIC(10,4) 의 `cast(2 as float)` 두 문장뿐입니다.

## cubrid-testcases-private-ex#5302

리뷰 없음 (develop 대비 변경 파일 0).

## 기존 스레드

jongmin-won 님 스레드 4781796393, 4781796617 과 지난 인라인 4809934084 에는 따로 답글을 달지 않고 top-level 로 갈음.
