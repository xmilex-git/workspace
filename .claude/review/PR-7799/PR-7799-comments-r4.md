# PR-7799 post-ready comments (r4)

## CUBRID/cubrid#7799 (engine)

- event: APPROVE (draft라 API가 거절하면 COMMENT로 올리고 본문은 그대로)
- commit_id: dbdbbed58d7be42b7625cb716c7111193685c7ba
- inline: 없음. 정렬 비용 질문은 기존 스레드 4868030344에 답글로 단다(아래).

### top-level body

r3 에서 말씀드린 세 가지가 모두 반영된 것을 확인했습니다.

`dbdbbed58d` 와 develop `dd84074ab8` 를 release 로 빌드해서 성능 서버(8코어, `data_buffer_size=12G`)의 TPC-H SF10 에서 쟀습니다. 쿼리마다 서버를 다시 띄웠고, develop 과 PR 을 번갈아 3벌 돌린 warm 6번의 중앙값입니다. 힌트는 없고, 결과는 모두 develop 과 같습니다.

| SQL | parallelism=4, develop → PR | parallelism=1, develop → PR |
|---|---|---|
| (1) | 4.57 → 1.94초 (skip) | 15.76 → 8.88초 (skip) |
| (2) | 19.48 → 13.03초 (skip) | 58.66 → 41.05초 (skip) |
| (3) | 0.83 → 0.82초 (둘 다 정렬) | 1.66 → 1.43초 (skip) |

```sql
-- (1)
SELECT COUNT(*), SUM(cnt) FROM (SELECT o.o_custkey, COUNT(*) cnt FROM orders o, nation n WHERE n.n_nationkey = 0 GROUP BY o.o_custkey) t;
-- (2)
SELECT COUNT(*), SUM(cnt) FROM (SELECT l.l_orderkey, COUNT(*) cnt FROM lineitem l, nation n WHERE n.n_nationkey = 0 GROUP BY l.l_orderkey) t;
-- (3)
SELECT COUNT(*) FROM (SELECT c.c_custkey, COUNT(*) FROM customer c, nation n WHERE n.n_nationkey = 0 GROUP BY c.c_custkey) t;
```

TPC-H Q15 를 뺀 21개는 parallelism 4, 1 모두 develop 과 계획이 같았습니다(Q15 는 view 를 만들어야 해서 보지 않았습니다). r3 의 틀린 결과 SQL 도 parallelism=4 에서 dheap 2,000,000, s_nationkey=3 꼴 305,247 로 맞게 나옵니다. nation 까지 heap 으로 읽는 3중 조인도 2,000,000 입니다.

추가로 논의가 필요해 보이는 항목
- `34b71ff81` 이 고친 경우는 작은 표에서도 재현됩니다. CTP test_mode 가 서버에 거는 `parallel_scan_page_threshold=32` 에서 아래 SQL 이 워커 2개로 돌고, `34b71ff81` 을 뺀 빌드에서는 5번 모두 49,913~49,924 가 나옵니다(정답 50,001). 지금 TC 의 case 들은 병렬로 돌지 않으니, 이 꼴을 `cbrd_27187` TC 에 넣는 것은 어떨까요?
  ```sql
  CREATE TABLE ta (id INT PRIMARY KEY, k INT NOT NULL, bid INT NOT NULL);
  CREATE INDEX idx_k ON ta (k);
  CREATE TABLE tb (id INT PRIMARY KEY, x VARCHAR(40));
  INSERT INTO tb SELECT ROWNUM, MD5(ROWNUM) FROM db_class c1, db_class c2 LIMIT 2000;
  INSERT INTO ta SELECT ROWNUM, ROWNUM / 4, MOD(ROWNUM * 7, 2000) + 1 FROM db_class c1, db_class c2, db_class c3 LIMIT 200000;
  UPDATE STATISTICS ON ta, tb WITH FULLSCAN;
  SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL PARALLEL(4) */ a.k, COUNT(*) cnt
    FROM ta a FORCE INDEX (idx_k), tb b WHERE b.id = a.bid AND b.x <> 'z' GROUP BY a.k) t;
  ```
- JIRA 본문의 Implementation 에는 아직 "실행기와 XASL 생성 경로는 변경하지 않는다" 로 되어 있습니다. 실행기의 배치 조인 수정과 병렬 skip 스캔 비용 할인도 본문에 적어 주실 수 있을까요?

### reply to 4868030344 (r3 #2 thread)

네, 정렬 비용은 이 PR 에서 바꾸지 않는 데 동의합니다. 병렬 할인과 `fd155ed62` 만으로 (1), (2) 는 parallelism 4, 1 모두 skip 을, (3) 은 4 에서 정렬, 1 에서 skip 을 골랐고, 셋 다 develop 보다 빠르거나 같았습니다(본문 표). 말씀대로 `qo_sort_cost ()` 를 바꾸면 GROUP BY 가 있는 모든 정렬 계획이 움직이니, 필요해지면 따로 이슈로 보면 좋겠습니다.

## CUBRID/cubrid-testcases#3358

- event: COMMENT
- commit_id: 3c121dd5f71660696d548671bf9aed83893d50f7
- 근거: 사용자 결정 12-10 (P19 예외)

엔진 PR CUBRID/cubrid#7799 의 `34b71ff81` 이 고친 경우(병렬 GROUP BY skip 조인에서 inner 가 heap 을 읽으면 그룹 수가 틀림)는 지금 case 들로는 잡히지 않습니다. case 들이 병렬로 돌지 않기 때문입니다.

아래 SQL 은 CTP test_mode 가 서버에 거는 `parallel_scan_page_threshold=32` 에서 워커 2개로 돕니다. `34b71ff81` 을 뺀 빌드에서는 5번 모두 49,913~49,924 가 나오고, 엔진 PR head `dbdbbed58d` 에서는 50,001 이 나옵니다. `join_groupby_skip.sql` 에 한 case 로 넣는 것은 어떨까요?

```sql
CREATE TABLE ta (id INT PRIMARY KEY, k INT NOT NULL, bid INT NOT NULL);
CREATE INDEX idx_k ON ta (k);
CREATE TABLE tb (id INT PRIMARY KEY, x VARCHAR(40));
INSERT INTO tb SELECT ROWNUM, MD5(ROWNUM) FROM db_class c1, db_class c2 LIMIT 2000;
INSERT INTO ta SELECT ROWNUM, ROWNUM / 4, MOD(ROWNUM * 7, 2000) + 1 FROM db_class c1, db_class c2, db_class c3 LIMIT 200000;
UPDATE STATISTICS ON ta, tb WITH FULLSCAN;
SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL PARALLEL(4) */ a.k, COUNT(*) cnt
  FROM ta a FORCE INDEX (idx_k), tb b WHERE b.id = a.bid AND b.x <> 'z' GROUP BY a.k) t;
```

## CUBRID/cubrid-testcases-private-ex#3995

- 변경 파일 없음. 리뷰 없음.
