# PR-9209 post-ready comments

## CUBRID/cubrid#9209 (head 73f883eefcd0e89399f9f06799d971187485f527)

event: APPROVE

### top-level body

버퍼마다 이웃 쌍을 표본으로 뽑아 긴 구간 몇 개면 정규화 키 정렬 대신 `sort_run_sort ()`의 구간 병합으로 넘기는 변경을 확인했습니다. 보고자 질의(`NO_HASH_AGGREGATE` COUNT(*))는 release SA instructions:u가 16bb2dccd 4.761G, develop(d6a50b1963) 5.550G, 이 PR 4.515G입니다. 부분 해시 대조 질의는 세 빌드가 같았습니다. callgrind로 보면 이 PR은 이 질의의 버퍼 47개를 모두 구간 병합으로 넘깁니다(`sort_nk_sort ()` 0회, develop 131,795회). optdebug CS 서버에서 정렬 질의 14개(정렬된 구간과 섞인 구간이 버퍼마다 번갈아 오는 40만 행 포함, parallel workers 4/2)의 결과가 develop과 같았습니다. `_36_guava/cbrd_27801/27802/27806/27807`, `_37_huckleberry/cbrd_28360`도 이 PR optdebug 빌드의 CTP에서 6/6 통과했습니다.

인라인 코멘트의 150만 행 측정은 아래 테이블과 질의로 했습니다(release SA, parallelism=1, 빌드를 번갈아 2회).

```sql
CREATE TABLE t_cyc3 (k INT, v VARCHAR(12), grp INT);
INSERT INTO t_cyc3 SELECT CAST(FLOOR(MOD(i, 60000) / 3) AS INT) + 1, 'ü' || SUBSTR(MD5(CAST(MOD(i, 4999) AS VARCHAR)), 1, 11), MOD(i, 4) + 1
  FROM (SELECT a.n * 1500 + b.n AS i FROM seq1500 a, seq1500 b WHERE a.n < 1000) x ORDER BY i;
SELECT k, GROUP_CONCAT(DISTINCT v) AS gc FROM t_cyc3 GROUP BY k ORDER BY k LIMIT 1900, 100;   -- 6.716G -> 6.760G
select count(*), sum(cast(rn as bigint) * grp) from (select rownum rn, grp from (select grp from t_cyc3 order by k limit 10000000) y) x;   -- 9.759G -> 9.803G
SELECT /*+ NO_HASH_AGGREGATE */ k, COUNT(*) AS cnt FROM t_cyc3 GROUP BY k ORDER BY k LIMIT 1900, 100;   -- 4.727G -> 4.636G
```

(`seq1500`은 JIRA Repro의 테이블입니다.)

### inline: src/storage/external_sort.c:3448 (RIGHT)

`sort_run_find ()`는 첫 쌍의 비교가 0이면 `cmp > 0`이 아니라서 오름차순 구간으로 잡습니다. 슬롯은 들어온 역순이라, 키가 오름차순으로 들어오면서 같은 키가 이어지면 슬롯에서 `5,5,5,4,4,4,...`가 되고, 같은 키 묶음마다 구간이 하나씩 생깁니다. 그런데 표본에는 내려가는 쌍과 같은 쌍만 보여서 `sort_nk_few_runs ()`는 true를 냅니다.
TC Case 3(`t_dup`, 12만 행, 키당 3행) GROUP BY를 release SA callgrind로 돌리면, 이 PR은 `sort_run_find ()` 37,062회, 비교 함수 646,833회입니다. develop은 `sort_nk_sort ()` 3,851회, 비교 함수 212,411회입니다.
같은 모양의 150만 행에서는 develop 대비 instructions:u가 `GROUP_CONCAT(DISTINCT v)` +0.66%, `ORDER BY k` +0.44%였습니다(본문의 SQL).
영향은 작지만 주석의 "equal keys end neither"가 `sort_run_find ()`의 동작과 다릅니다. `sort_run_find ()`가 앞쪽의 같은 키를 건너뛴 뒤 방향을 정하게 하거나, 표본에서 이 경우를 구간이 끊기는 쌍으로 세는 것은 어떨까요?

## CUBRID/cubrid-testcases#5036 (head 5545cb7383f7631fc4301629f9c1ce20f0e3bfe2)

event: APPROVE

### top-level body

Case 1, 2, 5, 7은 이 PR 엔진에서 버퍼가 모두 구간 병합으로 넘어가고(release SA callgrind에서 `sort_nk_sort ()` 0회), Case 4는 develop과 같은 정규화 키 경로를 지나는 것을 확인했습니다.

## CUBRID/cubrid-testcases-private-ex#5787

변경 없는 draft라 리뷰하지 않음.
