-- =====================================================================
-- Synthetic load: simulates 5M agentic micro-transactions over 7 days
-- with realistic skew — a small set of "hot" customers (heavy AI-agent
-- users, e.g. subscription/auto-reorder agents) generate disproportionate
-- velocity, which is exactly the pattern that makes flat indexes bloat.
-- =====================================================================

-- 5,000,000 rows, spread across last 7 days, 200k distinct customers,
-- Zipf-like skew via power-law random() transform so ~5% of customers
-- own ~40% of the traffic (mirrors real agent/subscription concentration).

INSERT INTO tx_monolith (customer_id, agent_id, amount_cents, merchant_cat, created_at, risk_score)
SELECT
    (1 + floor(200000 * power(random(), 3)))::bigint AS customer_id,
    (1 + floor(random()*50000))::bigint              AS agent_id,
    (50 + floor(random()*250000))::bigint             AS amount_cents,
    (1 + floor(random()*40))::smallint                AS merchant_cat,
    now() - (random() * INTERVAL '7 days')            AS created_at,
    random()::real                                     AS risk_score
FROM generate_series(1, 5000000);

INSERT INTO tx_partitioned (customer_id, agent_id, amount_cents, merchant_cat, created_at, risk_score)
SELECT customer_id, agent_id, amount_cents, merchant_cat, created_at, risk_score
FROM tx_monolith;

ANALYZE tx_monolith;
ANALYZE tx_partitioned;
