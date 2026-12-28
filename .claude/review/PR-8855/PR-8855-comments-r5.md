# PR 8855 post-ready comments (round 5)

게시 전 확인 대기 (orchestrator 확인 요청).

## CUBRID/cubrid#8855 (engine)

- review event: APPROVE
- commit_id: c151de679167f052d7565a64260956b103e62a65

### top-level

추가된 c151de679 를 이 PR 빌드와 develop merge-base(03d0e4e6f) optdebug 에서 돌려 봤습니다. `sci = 'abc' and hex(sci) = hex('ABC')` 는 develop 0행, 이 PR 1행(id 2)이고, 파생 테이블 밖에서 `hex(d.sci)` 를 보는 경우도 같습니다. utf8_bin 컬럼에 `collate utf8_en_ci` 리터럴을 비교하는 경우, ci 컬럼과 bin 컬럼의 조인, utf8_bin CHAR 컬럼과 바인드의 비교는 develop 과 결과·플랜이 같습니다. TC cbrd_28449 는 develop 빌드에서 Case 20 이후가 답안과 다르고 이 PR 빌드에서는 통과합니다.

### src/optimizer/rewriter/query_rewrite_term.c:2801 (RIGHT)

`pad_domain != NULL` 이면 여기서 `continue` 하므로, ci 콜레이션 CHAR 컬럼과 바인드의 등식은 축약되지 않고 select list 의 상수 표시도 붙지 않습니다. 그래서 그 컬럼의 ORDER BY 는 develop 과 달리 정렬을 합니다(결과 3행은 두 빌드가 같습니다).
```sql
create table t_ch (id int primary key, c4 char(4) collate utf8_en_ci);
insert into t_ch values (1,'abc'),(2,'ABC'),(3,'abc');
prepare s from 'select c4, id from t_ch where c4 = ? order by c4, id desc'; execute s using 'abc';
-- develop: iscan pk_t_ch_id (desc_index), skip ORDER BY / 이 PR: temp(order by)
```
본문 동작 변경 표의 문자열 컬럼 행과 Remarks 의 "ORDER BY 생략 유지"와는 다른 경우라, 표에 CHAR 컬럼 + 바인드는 정렬이 남는다고 적거나, 이 경우에도 정렬을 건너뛰도록 하는 것은 어떨까요?

## CUBRID/cubrid-testcases#4594 (TC)

- review event: APPROVE
- commit_id: a7c331eb45ac67bef91737464a67592545baa2b4
- 인라인 없음.

### top-level

Case 20~27 을 확인했습니다. develop merge-base 빌드(03d0e4e6f, optdebug)에서는 Case 20 이후 44줄이 답안과 다르고, 엔진 PR 빌드(c151de679)에서는 sql, sql_by_cci 모두 통과합니다.

## cubrid-testcases-private-ex#5302

리뷰 없음 (develop 대비 변경 파일 0).

## 기존 스레드

- 4872092417 (작성자, 바인드 규칙 유지 + 표 반영): 답글 없음.
- 4837447808 (`i = '1.5'`): 작성자 답 없음, 다시 올리지 않음.
