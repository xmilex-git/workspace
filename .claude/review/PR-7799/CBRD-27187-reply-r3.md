# CBRD-27187 reply draft (r3, 2026-12-08) — answer to comment 4780615, JIRA wiki markup

- stance (user, 2026-12-08): 닫지 말고 이 PR 에서 고친다
- not posted; post with `cubrid-jira comment CBRD-27187 --body-file <this body> --yes` after approval

---

의견 주셔서 감사합니다. 닫지 말고 이 PR 에서 고치는 쪽이 좋겠습니다. LIMIT 이 없어도 skip 이 빠른 꼴이 있고, 지금 PR 은 그 꼴을 고르지 못하는 데다 develop 과 합치면 결과가 틀리는 경우가 있습니다. PR 에도 같은 내용으로 변경 요청 리뷰를 남겼습니다.

*측정 조건*
 * develop {{328cd2326e}}, PR 은 {{328cd2326e}} 에 head {{d10bb7d5b}} 를 합친 빌드입니다(release). 합칠 때 {{qo_search_planner ()}} 의 {{groupby_skip_join}} 블록이 CBRD-28111 블록과 충돌해서 손으로 풀었습니다.
 * 성능 서버 perf-node0 (8코어), TPC-H SF10 전체, data_buffer_size=12G 입니다. 쿼리마다 서버를 새로 띄워 cold 다음 warm 을 쟀고, 아래는 warm 입니다.
 * skip 은 아래 SQL 에 {{/*+ ORDERED USE_NL */}} 와 표의 FORCE INDEX 를 붙여 강제한 계획입니다. 결과는 모두 develop 과 같습니다.

{code:sql}
/* (1) 999,982 그룹, 그룹당 15행 */
SELECT COUNT(*), SUM(cnt) FROM (SELECT o.o_custkey, COUNT(*) cnt FROM orders o, nation n WHERE n.n_nationkey = 0 GROUP BY o.o_custkey) t;
/* (2) 15,000,000 그룹, 그룹당 4행 */
SELECT COUNT(*), SUM(cnt) FROM (SELECT l.l_orderkey, COUNT(*) cnt FROM lineitem l, nation n WHERE n.n_nationkey = 0 GROUP BY l.l_orderkey) t;
/* (3) 말씀하신 q2 */
SELECT COUNT(*) FROM (SELECT c.c_custkey, COUNT(*) FROM customer c, nation n WHERE n.n_nationkey = 0 GROUP BY c.c_custkey) t;
{code}
||SQL||강제 인덱스||parallelism=4, develop → skip||parallelism=1, develop → skip||
|(1)|orders o FORCE INDEX (fk_orders_customer)|4.46 → 1.96초|15.53 → 8.77초|
|(2)|lineitem l FORCE INDEX (pk_lineitem)|19.39 → 16.21초|58.68 → 46.86초|
|(3)|customer c FORCE INDEX (pk_customer)|0.83 → 1.30초|1.63 → 1.43초|
|Q13|customer FORCE INDEX (pk_customer) left outer join orders|5.96 → 27.96초|17.66 → 28.31초|

(1), (2) 는 outer skip 인덱스 스캔을 워커 4개가 나눠 읽어서 develop 의 병렬 스캔 + 정렬보다 빠릅니다. (3) 과 Q13 은 그룹당 1행인 covered skip 이라 {{QO_PARALLEL_GROUPBY_SKIP_MIN_ROWS_PER_GROUP}} 에 걸려 직렬로 돌고, 병렬을 쓸 수 없는 parallelism=1 에서만 (3) 이 빠릅니다. 힌트가 없으면 PR 도 네 SQL 모두 develop 과 같은 계획을 고릅니다. Q13 에 {{/*+ USE_NL NO_PARALLEL_SCAN */}} 를 주면 PR 은 skip 을 고르고 28.02초(develop 같은 힌트 32.20초)입니다.

이 PR 에서 같이 고쳤으면 하는 것은 세 가지입니다.

*1. 병렬 skip 조인에서 inner 가 heap 을 읽으면 그룹 수가 틀립니다*
{code:sql}
SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL */ ps.ps_partkey, COUNT(*) cnt
  FROM partsupp ps FORCE INDEX (pk_partsupp), supplier s
  WHERE ps.ps_suppkey = s.s_suppkey AND s.s_acctbal > -100000 GROUP BY ps.ps_partkey) t;
/* parallelism=4: 1999804 / 1999840 / 1999840, SUM 8000000
   NO_PARALLEL_SCAN 이나 LIMIT 3000000 을 붙이면 2000000, develop 도 2000000 */
{code}
{{s.s_nationkey = 3}} 으로 바꿔도 305,242 ~ 305,245 가 나옵니다(정답 305,247). SUM 이 맞으니 행은 다 세고 그룹 경계만 사라집니다. inner 가 covered 인 (1), (2) 는 맞습니다.
develop 의 {{qexec_nl_batch_arm ()}} 은 첫 스캔이 group by skip 이면 다음 스캔의 배치 조인을 끕니다. 그런데 병렬 워커가 부르는 {{qexec_nl_batch_arm_worker ()}} 는 이 예외를 거치지 않습니다. 배치가 heap 조회 행을 쥐고 있는 사이에 키 시작 표시({{key_start}})가 다른 행에서 소비되는 것이 원인 후보입니다(계측으로 확인하지는 않았습니다).
이 배치 조인은 11-26 에 develop 에 들어온 CBRD-28032 코드라서 PR head 에는 없고, develop 과 합치면 만나게 됩니다.

*2. skip 조인 비용에 병렬 스캔과 GROUP BY 정렬이 반영되지 않습니다*
(1) 의 parallelism=4 정렬 계획은 2,138,231 이고, skip 계획은 3,975,002 입니다.
 * 정렬 계획의 nl-join 은 outer 가 heap 순차 스캔이라 {{qo_parallel_cost_divisor ()}} 로 반이 됩니다.
 * skip 조인은 outer 가 인덱스 스캔이라 {{qo_scan_runs_parallel ()}} 이 false 를 돌려줘서 할인을 받지 못합니다. 실제로는 그 스캔을 워커 4개가 돌립니다.
 * 아끼는 GROUP BY 정렬은 1,500만 행에 52,153 으로만 매겨집니다(CBRD-27728).

skip 인덱스 스캔이 병렬로 돌 때는 같은 할인을 주고, 정렬도 행 수에 맞게 매겨야 (1), (2) 를 고를 수 있을 것 같습니다.

*3. parallelism=1 에서 PR 자신의 비용으로도 skip 이 더 싼데 정렬 계획을 고릅니다*
{{;plan detail}} 로 본 정렬 계획과 강제한 skip 계획의 비용은 아래와 같습니다.
 * (1): 4,224,306 과 3,975,002
 * (2): 16,969,499 와 15,896,306
 * (3): 428,313 과 397,502

힌트가 없으면 skip 조인이 비교에 올라오지 못하는 것 같은데, 어디서 빠지는지 봐 주실 수 있을까요?
