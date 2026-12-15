# PR-9209 post-ready comments (r2)

## CUBRID/cubrid#9209 (head f013921e9d8ff84849f170b3b4cbbfbe826f093b)

event: APPROVE

### top-level body

f013921e9d의 `sort_run_find ()` 변경을 확인했습니다. 구간 첫 키와 같은 키를 흡수하는 루프는 중복 제거(`SORT_ELIM_DUP`)와 중복 연결(`SORT_DUP`) 모두에서 NULL 표시, 오른쪽 몰기, 뒤집기가 기존 구간과 같게 맞고, 버퍼 끝에서 같은 키로 끝나는 경우도 마지막 쌍을 한 번 더 확인합니다.

성능 서버(perf-node0)에서 release CI 빌드 세 개를 wall time으로 쟀습니다. 조건은 보고자와 같은 `sort_buffer_size=2M`, `parallelism=1`이고, CS 서버에서 질의마다 워밍업 1회 뒤 5회, 빌드 순서를 바꾼 4세션의 중앙값입니다. 보고자 테이블의 `NO_HASH_AGGREGATE` COUNT(*)는 16bb2dccd 0.716 s, develop(3e155bab9e) 0.844 s, 이 PR 0.684 s이고, GROUP_CONCAT(DISTINCT v)는 1.149 / 1.298 / 1.106 s입니다. r1에서 말씀드린 키당 3행 테이블(`t_cyc3`)은 develop 대비 COUNT(*) -2.4%, GROUP_CONCAT(DISTINCT v) -1.5%, ORDER BY +0.2%였습니다.

작은 값과 큰 값이 번갈아 나오는 테이블은 develop 대비 COUNT(*) +1.6%, ORDER BY +1.7%, 무작위 순서 테이블은 +0.7%, +1.2%였습니다. 같은 노드에서 `perf stat`으로 따로 재면 이 질의들의 instructions:u는 두 빌드가 0.003% 안으로 같고(교대 COUNT(*) 5회 25.863G 대 25.864G) cycles만 다릅니다. 같은 명령을 실행하므로 판정 로직이 아니라 코드 배치 차이로 봤습니다.

```sql
-- seq1500 은 JIRA Repro 의 테이블입니다. 아래 테이블은 모두 150만 행입니다.
CREATE TABLE t_alt (k INT, v VARCHAR(12), grp INT);
INSERT INTO t_alt SELECT CASE WHEN MOD(i, 2) = 0 THEN MOD(i, 20000) + 1 ELSE 20000 + MOD(i, 20000) END, 'ü' || SUBSTR(MD5(CAST(MOD(i, 4999) AS VARCHAR)), 1, 11), MOD(i, 4) + 1
  FROM (SELECT a.n * 1500 + b.n AS i FROM seq1500 a, seq1500 b WHERE a.n < 1000) x ORDER BY i;
CREATE TABLE t_shuf (k INT, v VARCHAR(12), grp INT);
INSERT INTO t_shuf SELECT MOD(i, 20000) + 1, 'ü' || SUBSTR(MD5(CAST(MOD(i, 4999) AS VARCHAR)), 1, 11), MOD(i, 4) + 1
  FROM (SELECT a.n * 1500 + b.n AS i FROM seq1500 a, seq1500 b WHERE a.n < 1000) x ORDER BY MD5(CAST(i AS VARCHAR));
SELECT /*+ NO_HASH_AGGREGATE */ k, COUNT(*) AS cnt FROM t_alt GROUP BY k ORDER BY k LIMIT 1900, 100;
SELECT COUNT(*), SUM(CAST(rn AS BIGINT) * grp) FROM (SELECT ROWNUM rn, grp FROM (SELECT grp FROM t_alt ORDER BY k LIMIT 10000000) y) x;
```

결과는 optdebug CS 서버에서 40만 행 테이블 4종(키당 3행 오름차순, 오름·내림 블록 교대, 정렬 블록과 무작위 블록 교대, 같은 키가 점점 길어지는 입력)에 GROUP BY, DISTINCT, UNION, ORDER BY, 분석 함수, GROUP_CONCAT(DISTINCT) 40개 질의를 parallelism 1과 8로 돌려 develop과 같았고, assert와 core는 없었습니다. 이 PR optdebug 빌드에서 `_13_issues/_26_2h`(cbrd_28866 포함), `_36_guava/cbrd_27801/27802/27806/27807`, `_37_huckleberry/cbrd_28360`도 287개 모두 통과했습니다.

### reply on 4909740301 (src/storage/external_sort.c, r1 inline)

확인했습니다. 같은 모양의 `t_cyc3`(150만 행)을 성능 서버에서 wall time으로 재면 develop 대비 COUNT(*) 0.691 -> 0.675 s, GROUP_CONCAT(DISTINCT v) 1.091 -> 1.075 s, ORDER BY 1.526 -> 1.529 s입니다(release, 4세션 중앙값). optdebug에서 같은 키가 이어지는 입력의 DISTINCT, UNION, GROUP BY 결과도 develop과 같았습니다.

## CUBRID/cubrid-testcases#5036 (head 5ff733e126263e35840c41176803f0d548377510)

게시 없음. r1 Approve(5545cb7383) 이후 리베이스만 있었고 두 파일의 내용은 같습니다. 새 엔진 head optdebug에서 `cbrd_28866` 통과를 확인했습니다.

## CUBRID/cubrid-testcases-private-ex#5787

변경 없는 draft라 리뷰하지 않음.
