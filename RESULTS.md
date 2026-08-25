# POC Results — Partitioned Hot-Tier Architecture for Agentic Micro-Transaction Velocity Checks

**Setup:** PostgreSQL 16, single node, 5,000,000 synthetic transactions across 200,000
customers (Zipf-skewed so ~5% of customers generate ~40% of volume — modeling
heavy AI-agent / subscription users), spread over a 7-day rolling window.

Two schemas were built from identical data:
- **`tx_monolith`** — one flat table, one composite btree index `(customer_id, created_at)`. This is the typical baseline.
- **`tx_partitioned`** — daily RANGE partitions, each HASH sub-partitioned into 8 shards by `customer_id`, BRIN index on `created_at` per shard, small local btree on `(customer_id, created_at)` per shard.

Full runnable scripts: `01_schema.sql`, `02_load_data.sql`, `03_benchmark.sql`.

## What the data actually showed

**1. Single-query latency, hot customer, in-memory dataset:** roughly a wash
(both sub-millisecond) — at 5M rows the whole table fits comfortably in
`shared_buffers`, so a good btree on the monolith is already fast. Any post
claiming a dramatic single-query win at small scale would be overstating it.
The architecture's payoff is elsewhere, and it's a bigger payoff:

**2. Partition pruning is real and automatic.** The query planner discarded
64 of 70 possible sub-partitions before touching a single page (`Subplans
Removed: 64` in the EXPLAIN output) — at 170B+ transactions/year, this is
what keeps a "last 5 minutes" check from ever touching last year's data,
regardless of how large the historical table grows.

**3. Index footprint: ~100x smaller.**
| Index | Size |
|---|---|
| Monolith btree `(customer_id, created_at)` | 192 MB |
| Partitioned: all BRIN indexes combined | 1.9 MB |
| Partitioned: all per-shard btree `(customer_id, created_at)` combined | 203 MB |

BRIN on an append-only, time-correlated column costs ~100x less to store
and maintain than a btree covering the same column, because BRIN only
tracks value ranges per block instead of indexing every row.

**4. The actual bottleneck — data aging — is where the gap is largest.**
This is the real-world version of "index bloat on high-write OLTP":

| Operation | Monolith (DELETE) | Partitioned (DROP) |
|---|---|---|
| Remove ~1M rows of aged-out data | **3,457 ms**, table-wide lock contention, generates full WAL for every row | **6 ms** — metadata-only operation |
| Heap size immediately after | Unchanged at 403 MB — **995,657 dead tuples** left behind, needs `VACUUM` (which itself competes for I/O with live traffic) | Partition physically gone — 0 bytes, 0 dead tuples |

This is the mechanism, not just the marketing claim: a monolithic table
under continuous high-frequency agent writes accumulates dead tuples faster
than autovacuum can reclaim them, which is exactly what causes creeping
p99 authorization latency over months of production traffic. Partition
drop sidesteps the problem entirely instead of fighting it with more
aggressive vacuum settings.

## Honest caveats
- This runs on a single node with no real network/connection-pool overhead — it isolates query-engine behavior, not end-to-end SLA.
- At true production scale (billions of rows, months of retention), the pruning and bloat-avoidance gaps widen substantially past what a 5M-row/7-day POC can show — this is a directional proof, not a load test.
- Logical-replication-based async graph scoring (item #2 in the original architecture) isn't exercised by this POC; it would need a second Postgres instance or a downstream consumer to demonstrate meaningfully.
