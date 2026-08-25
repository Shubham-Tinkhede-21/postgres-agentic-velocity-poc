# PostgreSQL Hot-Tier Partitioning POC

> **Sub-Millisecond Velocity Checks & High-Frequency Write Performance for AI Agent Micro-Transactions**

This Proof-of-Concept (POC) benchmarks and compares two database architectures in **PostgreSQL 16** designed to serve real-time behavioral velocity checks under heavy write workloads.

---

## 📌 Problem Statement

As **Agentic Commerce** grows, autonomous AI agents execute micro-transactions at speeds and volumes far exceeding traditional human payment habits. 

Key challenges for payment authorization pipelines:
- Serving behavioral velocity checks within a **<15 ms SLA**.
- Preventing **B-Tree index bloat** caused by continuous high-frequency writes.
- Managing data retention without causing table lock contention or accumulating millions of dead tuples during `DELETE` operations.

---

## 🏗️ Architecture Comparison

This POC tests two identical **5,000,000 transaction** datasets across **200,000 customers** (using Zipf-skewed random distribution where ~5% of users generate ~40% of transaction traffic over a 7-day window):

1. **Monolithic Baseline (`tx_monolith`)**: 
   - Single flat table.
   - Composite B-Tree index on `(customer_id, created_at DESC)`.
2. **Hot-Tier Partitioned (`tx_partitioned`)**:
   - **Daily RANGE partitioning** by `created_at`.
   - **HASH sub-partitioning** (8 sub-partition shards per day) by `customer_id`.
   - **BRIN index** on `created_at` (append-only time axis).
   - Targeted local B-Tree index per shard on `(customer_id, created_at DESC)`.

---

## 📊 Benchmark Results

| Metric / Operation | Monolith (`tx_monolith`) | Partitioned (`tx_partitioned`) | Key Insight |
| :--- | :--- | :--- | :--- |
| **Index Footprint** | **192 MB** (B-Tree) | **1.9 MB** (BRIN) | **~100x smaller** index size for append-only logs. |
| **Partition Pruning** | N/A | **64 / 70 sub-partitions discarded** | Planner skips old historical data automatically. |
| **1M Row History Purge** | **3,457 ms** | **6 ms** | Partition `DROP` is metadata-only vs. slow table `DELETE`. |
| **Dead Tuples After Purge** | **995,657 dead tuples** | **0 dead tuples** | Sidesteps autovacuum bloat and I/O contention. |

---

## 🚀 How to Run locally

### Prerequisites
- PostgreSQL 16+ (or any modern PostgreSQL version)
- `psql` command-line tool

### Steps

1. **Clone the repository:**
   ```bash
   git clone https://github.com/YOUR_USERNAME/postgres-agentic-velocity-poc.git
   cd postgres-agentic-velocity-poc
   ```

2. **Create the Schema:**
   ```bash
   psql -U postgres -d postgres -f 01_schema.sql
   ```

3. **Generate & Load Synthetic Data (5M rows):**
   ```bash
   psql -U postgres -d postgres -f 02_load_data.sql
   ```

4. **Run Benchmark:**
   ```bash
   psql -U postgres -d postgres -f 03_benchmark.sql
   ```

---

## 📂 Repository Structure

- [`01_schema.sql`](01_schema.sql): Table definitions, partitioning logic, and indexes.
- [`02_load_data.sql`](02_load_data.sql): Synthetic data generator (5M rows, power-law distribution).
- [`03_benchmark.sql`](03_benchmark.sql): Execution timer, query planner analysis (`EXPLAIN ANALYZE`), and index footprint queries.
- [`RESULTS.md`](RESULTS.md): Detailed analytical breakdown of findings.

---

## 📄 License
MIT License
