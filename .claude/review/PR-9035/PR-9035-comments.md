# PR-9035 post-ready comments

## CUBRID/cubrid#9035 (head 48196ccc559aceeec705eb8378c27c2639da8c22)

event: APPROVE

### top-level body

S_END 에서 리스트 스캔이 쥔 페이지를 놓는 분기를 확인했습니다. 끝까지 읽은 리스트 스캔은 `qfile_scan_next ()` 가 끝에서 이미 페이지를 놓으므로, 새 분기가 실제로 페이지를 놓는 것은 `QPROC_SINGLE_INNER`, `QPROC_SINGLE_OUTER`, `scan_immediately_stop` 로 S_ON 에서 멈춘 경우뿐이고, 세 경우 모두 다음 호출은 `single_fetched` 나 `scan_immediately_stop` 에서 막히고 `scan_reset_scan_block ()` 이 스캔을 다시 엽니다. merge-base `e0cedd824` optdebug 빌드에서는 JIRA Repro 와 TC 의 네 케이스를 각각 따로 돌렸을 때 모두 assert 로 서버가 죽고(Case 1, 2 와 Repro 는 `qmgr_get_page_type ()`, Case 3, 4 는 `pgbuf_dealloc_temp_page ()`), 이 PR optdebug 빌드에서는 Repro 가 SEMI 100, ANTI 0 을 내고 core 가 없습니다.

## CUBRID/cubrid-testcases#4835 (head 405fff2cd88ef7f81d8043acf8ee48305fb5293e)

event: APPROVE

### top-level body

merge-base `e0cedd824` optdebug 빌드에서 Case 1 ~ 4 를 하나씩 따로 돌리면 네 케이스 모두 서버가 죽고, Case 3, 4 는 디스크 임시 페이지를 돌려주는 `pgbuf_dealloc_temp_page ()` 의 assert 에 걸려 짝이 디스크 페이지에 있는 경우를 지나는 것을 확인했습니다. 엔진 PR head `48196ccc5` optdebug 빌드에서는 answer 와 같습니다.

## CUBRID/cubrid-testcases-private-ex#5565

변경 파일이 없는 draft 라 리뷰를 남기지 않는다.
