-- =====================================================================
-- POC: Sub-millisecond Velocity Checks for Agentic Micro-Transactions
-- Compares a naive monolithic OLTP table vs. a partitioned hot-tier
-- architecture (daily RANGE partitions -> HASH sub-partitions by
-- customer_id) with BRIN indexing on the append-only log.
-- =====================================================================

DROP TABLE IF EXISTS tx_monolith CASCADE;
DROP TABLE IF EXISTS tx_partitioned CASCADE;

-- ---------------------------------------------------------------------
-- 1. BASELINE: single flat table, single btree index (typical legacy setup)
-- ---------------------------------------------------------------------
CREATE TABLE tx_monolith (
    tx_id        BIGSERIAL,
    customer_id  BIGINT       NOT NULL,
    agent_id     BIGINT       NOT NULL,
    amount_cents BIGINT       NOT NULL,
    merchant_cat SMALLINT     NOT NULL,
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT now(),
    risk_score   REAL,
    PRIMARY KEY (tx_id)
);
CREATE INDEX ix_mono_customer_time ON tx_monolith (customer_id, created_at DESC);

-- ---------------------------------------------------------------------
-- 2. HOT-TIER ARCHITECTURE: RANGE partition by day -> HASH sub-partition
--    by customer_id, BRIN index for the append-only time axis, and a
--    small partial btree only on the *live* partitions that actually
--    serve velocity checks.
-- ---------------------------------------------------------------------
CREATE TABLE tx_partitioned (
    tx_id        BIGSERIAL,
    customer_id  BIGINT       NOT NULL,
    agent_id     BIGINT       NOT NULL,
    amount_cents BIGINT       NOT NULL,
    merchant_cat SMALLINT     NOT NULL,
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT now(),
    risk_score   REAL,
    PRIMARY KEY (tx_id, created_at, customer_id)
) PARTITION BY RANGE (created_at);

-- Build 7 daily range partitions, each hash sub-partitioned into 8 buckets
-- by customer_id. 8 is illustrative; production would size to core count /
-- expected concurrent connection fan-out.
DO $$
DECLARE
    d date := CURRENT_DATE - INTERVAL '8 days';
    part_name text;
    sub_name text;
    i int;
BEGIN
    FOR i IN 0..9 LOOP
        part_name := format('tx_p_%s', to_char(d, 'YYYYMMDD'));
        EXECUTE format(
            'CREATE TABLE %I PARTITION OF tx_partitioned
               FOR VALUES FROM (%L) TO (%L)
               PARTITION BY HASH (customer_id);',
            part_name, d, d + INTERVAL '1 day'
        );
        FOR h IN 0..7 LOOP
            sub_name := format('%s_h%s', part_name, h);
            EXECUTE format(
                'CREATE TABLE %I PARTITION OF %I
                   FOR VALUES WITH (MODULUS 8, REMAINDER %s);',
                sub_name, part_name, h
            );
            -- BRIN on the append-only time axis: tiny, cheap, near-zero
            -- maintenance cost on a monotonically-inserting log.
            EXECUTE format(
                'CREATE INDEX %I ON %I USING BRIN (created_at) WITH (pages_per_range = 32);',
                sub_name || '_brin', sub_name
            );
            -- Targeted btree only on customer_id within the hot shard —
            -- small because each sub-partition only holds ~1/8th of one day.
            EXECUTE format(
                'CREATE INDEX %I ON %I (customer_id, created_at DESC);',
                sub_name || '_cust_ix', sub_name
            );
        END LOOP;
        d := d + INTERVAL '1 day';
    END LOOP;
END $$;
