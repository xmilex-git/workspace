# PR-8848 post-ready comments (r2)

## CUBRID/cubrid#8848 (engine) -- event: APPROVE, commit_id a02cc9a6ede6948244b08adb98c62bb17600d139

### top-level

r1 에 남긴 두 건은 `3e9917bb9f` 에서 확인했습니다. release SA에서 OOS가 없는 `t_plain` 2M행의 `SELECT COUNT(*) FROM t_plain WHERE name LIKE '%zz%'` 5회 instructions:u 가 develop(3d41155f12) 5.111G, 이 PR 5.114G 이고, `t_oos` 의 `name` 조건도 develop 과 같습니다. optdebug CS(버퍼 16M)에서 r1 의 14개 쿼리는 read-ahead 가 18,684페이지를 힌트하는 동안 develop 과 결과가 같았고, 동시 UPDATE 를 겹쳐도, `use_system_malloc=yes` 와 `MALLOC_CHECK_=3` 으로 돌려도 같았습니다.

OS 캐시에만 있는 경우의 손해는 cold 이득과 맞바꿀 만하다고 봅니다. perf 서버(release, `data_buffer_size=256M`)에서 fixture 의 `SELECT COUNT(*) FROM perf_overflow_22000 WHERE cold_1 = CAST(REPEAT(X'AA', 7000) AS BIT VARYING)` 가 cold 에서 develop 32.89s, 이 PR 3.68s 이고, OS 캐시에 있을 때는 1.775s 에서 1.91s 입니다. 다만 읽을 OOS 페이지가 이어져 있는 표에서는 cold 에서도 손해가 나서 인라인으로 남겼습니다.

### src/storage/heap_oos.cpp:2266

window 에서 모은 OOS 페이지가 한 구간으로 이어져 있으면 develop 에서도 커널 readahead 가 그 페이지를 읽습니다. 그런데 지금은 그 구간에도 힌트를 내고, `pgbuf_read_ahead` 가 0이 아닌 값을 돌려주니 window 가 쉬지도 않아서 선행 탐색 비용만 남습니다.
perf 서버(release, `data_buffer_size=256M`)에서 OOS 컬럼 하나를 행 순서대로 넣은 `t_oos(id INT, name VARCHAR(64), pad BIT VARYING, doc BIT VARYING)` 20만 행(doc 5000바이트)의 `SELECT COUNT(*) FROM t_oos WHERE doc = CAST(REPEAT(X'AA', 5000) AS BIT VARYING)` cold 가 develop 2.62s, 이 PR 2.77s, `oos_read_ahead_pages=0` 2.60s 입니다.
아래처럼 한 구간이면 0을 돌려주게 바꿔 같은 조건에서 재 보면 이 쿼리 cold 는 2.63s, OS 캐시에 있을 때 `SELECT SUM(CAST(BIT_LENGTH(doc) AS BIGINT)) FROM t_oos` 는 0.925s 에서 0.87s(off 0.87s)로 내려오고, 위 `perf_overflow_22000` 쿼리 cold 는 3.64s(이 PR 3.63s, off 28.3s)로 이득이 그대로입니다. 이렇게 바꾸는 것은 어떨까요?
```suggestion
  int n = (int) (end - vpids);
  if (vpids[0].volid == vpids[n - 1].volid && vpids[n - 1].pageid - vpids[0].pageid == n - 1)
    {
      /* one contiguous run: the kernel's own readahead reads it, so no hint and the window counts as idle */
      return 0;
    }
  return pgbuf_read_ahead (thread_p, vpids, n);
```

## TC PRs #4587 / #5287 -- no review (no changed files)

## Existing comments
- vimkim 4959070473 (OS 캐시 손해가 cold 이득과 맞바꿀 만한지): answered in the top-level body.
- greptile 4915023258: resolved by the author and greptile; nothing to add.
- hornetmj 4922996973 / 4925807096: hornetmj's threads, not re-posted.
