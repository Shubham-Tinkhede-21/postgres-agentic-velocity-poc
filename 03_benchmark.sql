\timing on

DROP TABLE IF EXISTS hot_customer;
CREATE TEMP TABLE hot_customer AS
SELECT customer_id FROM tx_monolith GROUP BY customer_id ORDER BY count(*) DESC LIMIT 1;

\echo '=== [1] MONOLITHIC TABLE: single velocity check (last 5 min), hot customer ==='
EXPLAIN (ANALYZE, BUFFERS, TIMING)
SELECT count(*), coalesce(sum(amount_cents),0)
FROM tx_monolith
WHERE customer_id = (SELECT customer_id FROM hot_customer)
  AND created_at > now() - INTERVAL '5 minutes';

\echo '=== [2] PARTITIONED (RANGE+HASH+BRIN): single velocity check (last 5 min), same customer ==='
EXPLAIN (ANALYZE, BUFFERS, TIMING)
SELECT count(*), coalesce(sum(amount_cents),0)
FROM tx_partitioned
WHERE customer_id = (SELECT customer_id FROM hot_customer)
  AND created_at > now() - INTERVAL '5 minutes';

\echo '=== [3] MONOLITHIC TABLE: 1000x simulated authorization calls, timed wall clock ==='
\o /dev/null
SELECT clock_timestamp() AS t_start \gset
SELECT count(*) FROM generate_series(1,1000) i,
  LATERAL (
    SELECT count(*) FROM tx_monolith
    WHERE customer_id = (SELECT customer_id FROM hot_customer)
      AND created_at > now() - INTERVAL '30 seconds'
  ) x;
SELECT clock_timestamp() AS t_end \gset
\o
SELECT round(extract(epoch FROM (:'t_end'::timestamptz - :'t_start'::timestamptz)) * 1000.0 / 1000.0, 4) AS avg_ms_per_call_monolith;

\echo '=== [4] PARTITIONED: 1000x simulated authorization calls, timed wall clock ==='
\o /dev/null
SELECT clock_timestamp() AS t_start \gset
SELECT count(*) FROM generate_series(1,1000) i,
  LATERAL (
    SELECT count(*) FROM tx_partitioned
    WHERE customer_id = (SELECT customer_id FROM hot_customer)
      AND created_at > now() - INTERVAL '30 seconds'
  ) x;
SELECT clock_timestamp() AS t_end \gset
\o
SELECT round(extract(epoch FROM (:'t_end'::timestamptz - :'t_start'::timestamptz)) * 1000.0 / 1000.0, 4) AS avg_ms_per_call_partitioned;

\echo '=== [5] INDEX FOOTPRINT COMPARISON ==='
SELECT 'monolith btree (customer_id, created_at)' AS index_desc,
       pg_size_pretty(pg_relation_size('ix_mono_customer_time')) AS size;

SELECT 'partitioned: sum of all BRIN indexes' AS index_desc,
       pg_size_pretty(sum(pg_relation_size(indexrelid))) AS size
FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
WHERE c.relname LIKE '%_brin';

SELECT 'partitioned: sum of all per-shard btree(customer_id) indexes' AS index_desc,
       pg_size_pretty(sum(pg_relation_size(indexrelid))) AS size
FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
WHERE c.relname LIKE '%_cust_ix';

SELECT 'monolith heap size' AS d, pg_size_pretty(pg_relation_size('tx_monolith')) AS size
UNION ALL
SELECT 'partitioned total size (all shards)', pg_size_pretty(pg_total_relation_size('tx_partitioned'));
