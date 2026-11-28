-- =============================================================================
-- 03_rfm_segments.sql
-- Question: Which customers are worth keeping? Score every customer on
--           Recency, Frequency and Monetary value, then group them into
--           segments a marketing team could act on.
-- Run     : duckdb olist.duckdb < sql/03_rfm_segments.sql
-- Needs   : v_orders (built in 01_data_quality.sql)
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. RFM scores, saved as a view
--    * Snapshot date = the day after the last order in the data, so recency
--      is measured as if we were running this analysis on that day.
--    * R and M use NTILE(5): customers are split into 5 equal-sized buckets.
--      Recency is ordered DESC so the most recent buyers get a 5.
--    * F does NOT use NTILE. Most Olist customers buy exactly once, so NTILE
--      would put identical one-time buyers into different buckets at random.
--      A rule-based score keeps ties together.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_rfm AS
WITH snapshot AS (
    SELECT MAX(purchased_at)::DATE + 1 AS snapshot_date FROM v_orders
),
customer_stats AS (
    SELECT
        o.customer_unique_id,
        date_diff('day', MAX(o.purchased_at)::DATE, s.snapshot_date) AS recency_days,
        COUNT(DISTINCT o.order_id)                                  AS frequency,
        SUM(o.order_revenue)                                        AS monetary
    FROM v_orders o
    CROSS JOIN snapshot s
    GROUP BY o.customer_unique_id, s.snapshot_date
),
scored AS (
    SELECT
        *,
        NTILE(5) OVER (ORDER BY recency_days DESC) AS r_score,   -- fewer days = higher score
        CASE
            WHEN frequency >= 4 THEN 5
            WHEN frequency  = 3 THEN 4
            WHEN frequency  = 2 THEN 3
            ELSE 1
        END                                        AS f_score,
        NTILE(5) OVER (ORDER BY monetary)          AS m_score
    FROM customer_stats
)
SELECT
    *,
    r_score::VARCHAR || f_score::VARCHAR || m_score::VARCHAR AS rfm_code,
    CASE
        WHEN f_score >= 3 AND r_score >= 4 AND m_score >= 4 THEN 'Champions'
        WHEN f_score >= 3 AND r_score >= 3                  THEN 'Loyal'
        WHEN f_score >= 3                                   THEN 'At-risk repeat buyers'
        WHEN r_score >= 4 AND m_score >= 4                  THEN 'New high spenders'
        WHEN r_score >= 4                                   THEN 'New customers'
        WHEN r_score  = 3                                   THEN 'Cooling off'
        WHEN m_score >= 4                                   THEN 'Lost big spenders'
        ELSE                                                     'Lost'
    END AS segment
FROM scored;


-- -----------------------------------------------------------------------------
-- 2. Check the score cut-offs: what does each R and M bucket actually mean?
-- -----------------------------------------------------------------------------
SELECT
    r_score,
    COUNT(*)            AS customers,
    MIN(recency_days)   AS min_recency_days,
    MAX(recency_days)   AS max_recency_days
FROM v_rfm
GROUP BY r_score
ORDER BY r_score DESC;

SELECT
    m_score,
    COUNT(*)                    AS customers,
    ROUND(MIN(monetary), 2)     AS min_spend,
    ROUND(MAX(monetary), 2)     AS max_spend
FROM v_rfm
GROUP BY m_score
ORDER BY m_score DESC;


-- -----------------------------------------------------------------------------
-- 3. Segment summary: size, value, and share of total revenue
-- -----------------------------------------------------------------------------
SELECT
    segment,
    COUNT(*)                                                        AS customers,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2)              AS pct_customers,
    ROUND(SUM(monetary), 0)                                         AS revenue,
    ROUND(100.0 * SUM(monetary) / SUM(SUM(monetary)) OVER (), 2)    AS pct_revenue,
    ROUND(AVG(monetary), 2)                                         AS avg_spend,
    ROUND(AVG(frequency), 2)                                        AS avg_orders,
    ROUND(AVG(recency_days), 0)                                     AS avg_recency_days
FROM v_rfm
GROUP BY segment
ORDER BY revenue DESC;


-- -----------------------------------------------------------------------------
-- 4. Revenue concentration: what share of revenue comes from the top X% of
--    customers? Running total over customers sorted by spend.
-- -----------------------------------------------------------------------------
WITH ranked AS (
    SELECT
        monetary,
        ROW_NUMBER() OVER (ORDER BY monetary DESC)               AS spend_rank,
        COUNT(*)     OVER ()                                     AS n_customers,
        SUM(monetary) OVER (ORDER BY monetary DESC
                            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS running_revenue,
        SUM(monetary) OVER ()                                    AS total_revenue
    FROM v_rfm
)
SELECT
    pct_of_customers,
    ROUND(100.0 * MAX(running_revenue / total_revenue), 2) AS pct_of_revenue
FROM ranked
CROSS JOIN (VALUES (1), (5), (10), (20), (50)) AS t(pct_of_customers)
WHERE spend_rank <= n_customers * pct_of_customers / 100.0
GROUP BY pct_of_customers
ORDER BY pct_of_customers;
