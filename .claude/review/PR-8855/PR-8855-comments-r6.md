# PR 8855 post-ready comments (round 6)

발견 사항 없음. work-session 규칙(목소리 가이드로 쓴 리뷰는 세션이 게시)에 따라 게시.

## CUBRID/cubrid#8855 (engine)

### reply on 4882012925

119ee54aa 빌드에서 확인했습니다. `select c4, id from t_ch where c4 = ? order by c4, id desc` 는 develop merge-base(2a67606f2)와 같이 `pk_t_ch_id (desc_index)` index scan + skip ORDER BY 이고, NCHAR, `iso88591_en_ci`, 파생 테이블도 정렬을 건너뜁니다. `c4 = ? and c8 = c4`, 조인 `j.c4 = m.c4` 도 develop 과 같은 플랜이고, 한 번 prepare 한 문장에 `'ABC'`, `'abc  '`, `'abcde'`, NULL, 12 를 넣어도 결과가 맞습니다. 파생 테이블 밖에서 `hex(d.c4) = hex('ABC ')` 를 보는 경우는 develop 0행, 이 PR 1행으로 맞게 나옵니다.

### review

- review event: APPROVE
- commit_id: 119ee54aa89bd947bb7e8207aa34e49cded03f4e
- 인라인 없음.

top-level:

119ee54aa 를 이 PR 빌드와 develop merge-base(2a67606f2) optdebug 에서 SA 로 돌려 봤고, 이 PR 빌드는 CS 서버에서도 같은 결과입니다. ci 콜레이션 CHAR 컬럼과 바인드의 등식에서 ORDER BY 생략과 같은 타입 컬럼 전파가 develop 과 같고, `hex()` 처럼 바이트를 보는 항은 develop 과 달리 맞는 행을 돌려줍니다.

## CUBRID/cubrid-testcases#4594 (TC)

- review event: APPROVE
- commit_id: fbde5e5ec8f6eea4ab7619dfa2fb3555948b81a7
- 인라인 없음.

top-level:

Case 28 을 확인했습니다. 엔진 c151de679 빌드에서는 Case 28 의 네 문장만 `temp(order by)` 로 답안과 다르고, 119ee54aa 빌드에서는 sql, sql_by_cci 모두 통과합니다.

## cubrid-testcases-private-ex#5302

리뷰 없음 (develop 대비 변경 파일 0).
