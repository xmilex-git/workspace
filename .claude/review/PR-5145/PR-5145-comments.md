# PR-5145 post-ready comments

## CUBRID/cubrid-testcases#5145

- review event: APPROVE
- commit_id: 65bb469e3b6ba21ae0457229a967ab6ffc7e9578

### top-level body

케이스를 develop `5ec2446b1c` CI 빌드로 돌려 봤습니다. optdebug sql, release sql, optdebug sql_by_cci 모두 통과합니다.

수정 전 커밋 `b53085b45a`(CUBRID/cubrid#8058 머지 직전)를 optdebug 로 빌드해서 case 6, case 7 을 준비 문장과 함께 하나씩 떼어 돌렸습니다. 둘 다 첫 병렬 질의에서 서버가 `qfile_set_layout` assert 로 멈춥니다. 그래서 두 케이스는 case 1 이 없어도 각각 수정 전을 잡습니다.

헤더의 441 pages 와 test_mode 의 문턱 32 pages, tm 의 flag = 1 행 위치(rownum 100091~199991)도 확인했고 주석과 맞습니다.
