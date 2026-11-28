-- =============================================================================
-- 06_seller_performance.sql
-- Question: Which sellers drive the marketplace, and which ones hurt the
--           customer experience?
-- Run     : duckdb olist.duckdb < sql/06_seller_performance.sql
-- Needs   : v_order_lines (01_data_quality.sql), v_delivery_reviews (05)
-- Notes   : Revenue is credited per order line, so an order with items from
--           two sellers is split between them. Delivery and review are
--           order-level, so they are shared by every seller on that order.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. Seller scorecard, saved as a view
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_seller_scorecard AS
WITH seller_orders AS (
    -- one row per (seller, order): revenue that seller earned on that order
    SELECT
        l.seller_id,
        l.order_id,
        SUM(l.price)                 AS items_value,
        SUM(l.freight_value)         AS freight_value,
        COUNT(*)                     AS n_items
    FROM v_order_lines l
    GROUP BY l.seller_id, l.order_id
)
SELECT
    so.seller_id,
    s.seller_state,
    s.seller_city,
    COUNT(*)                                             AS orders,
    SUM(so.n_items)                                      AS items_sold,
    ROUND(SUM(so.items_value), 2)                        AS revenue,         -- excludes freight
    ROUND(AVG(so.items_value), 2)                        AS avg_order_value,
    ROUND(AVG(dr.review_score), 2)                       AS avg_review,
    ROUND(100.0 * AVG(CASE WHEN dr.review_score <= 2 THEN 1 ELSE 0 END), 2) AS pct_1_2_star,
    ROUND(100.0 * AVG(dr.is_late::INT), 2)               AS pct_late,
    ROUND(AVG(dr.days_to_deliver), 1)                    AS avg_days_to_deliver
FROM seller_orders so
JOIN sellers s                USING (seller_id)
JOIN v_delivery_reviews dr    USING (order_id)
GROUP BY so.seller_id, s.seller_state, s.seller_city;


-- -----------------------------------------------------------------------------
-- 2. Top 20 sellers by revenue (30+ orders), with their rank on quality too
--    RANK vs DENSE_RANK vs ROW_NUMBER: RANK leaves gaps after ties,
--    DENSE_RANK doesn't, ROW_NUMBER breaks ties arbitrarily.
-- -----------------------------------------------------------------------------
WITH ranked AS (
    SELECT
        *,
        ROW_NUMBER() OVER (ORDER BY revenue DESC)                 AS revenue_rank,
        -- both ranks are among sellers with 30+ orders (enough to judge quality)
        RANK() OVER (ORDER BY avg_review DESC)                    AS review_rank,
        ROUND(100 * PERCENT_RANK() OVER (ORDER BY avg_review), 1) AS review_percentile
    FROM v_seller_scorecard
    WHERE orders >= 30
)
SELECT
    revenue_rank, seller_id, seller_state, orders, revenue,
    avg_review, review_rank, review_percentile, pct_late
FROM ranked
WHERE revenue_rank <= 20
ORDER BY revenue_rank;


-- -----------------------------------------------------------------------------
-- 3. Pareto: how concentrated is revenue across sellers?
--    Running total of revenue share, sellers sorted biggest first.
-- -----------------------------------------------------------------------------
WITH cumulative AS (
    SELECT
        seller_id,
        revenue,
        ROW_NUMBER() OVER (ORDER BY revenue DESC)       AS seller_rank,
        COUNT(*)     OVER ()                            AS n_sellers,
        SUM(revenue) OVER (ORDER BY revenue DESC
                           ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
            / SUM(revenue) OVER ()                      AS cum_revenue_share
    FROM v_seller_scorecard
)
SELECT
    MIN(seller_rank) FILTER (WHERE cum_revenue_share >= 0.5)  AS sellers_for_50pct_revenue,
    MIN(seller_rank) FILTER (WHERE cum_revenue_share >= 0.8)  AS sellers_for_80pct_revenue,
    MAX(n_sellers)                                            AS total_sellers,
    ROUND(100.0 * MIN(seller_rank) FILTER (WHERE cum_revenue_share >= 0.8)
                / MAX(n_sellers), 1)                          AS pct_sellers_for_80pct_revenue
FROM cumulative;


-- -----------------------------------------------------------------------------
-- 4. Best seller in each state (top state seller by revenue)
--    ROW_NUMBER partitioned by state, then keep rank 1.
--    DuckDB's QUALIFY filters on a window function without a subquery.
-- -----------------------------------------------------------------------------
SELECT
    seller_state,
    seller_id,
    seller_city,
    orders,
    revenue,
    avg_review,
    ROUND(100.0 * revenue / SUM(revenue) OVER (PARTITION BY seller_state), 1) AS pct_of_state_revenue
FROM v_seller_scorecard
QUALIFY ROW_NUMBER() OVER (PARTITION BY seller_state ORDER BY revenue DESC) = 1
ORDER BY revenue DESC;


-- -----------------------------------------------------------------------------
-- 5. Problem sellers: high volume but poor experience
--    Sellers with 50+ orders whose late rate or 1–2 star rate is in the
--    worst 10% of their peers. These are candidates for intervention.
-- -----------------------------------------------------------------------------
WITH peers AS (
    SELECT
        *,
        PERCENT_RANK() OVER (ORDER BY pct_late)      AS late_pctile,
        PERCENT_RANK() OVER (ORDER BY pct_1_2_star)  AS bad_review_pctile
    FROM v_seller_scorecard
    WHERE orders >= 50
)
SELECT
    seller_id, seller_state, orders, revenue,
    avg_review, pct_1_2_star, pct_late, avg_days_to_deliver
FROM peers
WHERE late_pctile >= 0.9 OR bad_review_pctile >= 0.9
ORDER BY revenue DESC
LIMIT 25;


-- -----------------------------------------------------------------------------
-- 6. Seller tiers: does size come with better or worse service?
-- -----------------------------------------------------------------------------
SELECT
    CASE
        WHEN orders >= 500 THEN '1: 500+ orders'
        WHEN orders >= 100 THEN '2: 100–499'
        WHEN orders >=  20 THEN '3: 20–99'
        ELSE                    '4: under 20'
    END                                                      AS seller_tier,
    COUNT(*)                                                 AS sellers,
    ROUND(100.0 * SUM(revenue) / SUM(SUM(revenue)) OVER (), 2) AS pct_revenue,
    -- weight by orders so a 1-order seller doesn't count as much as a 1,000-order one
    ROUND(SUM(avg_review * orders) / SUM(orders), 2)         AS avg_review,
    ROUND(SUM(pct_late  * orders) / SUM(orders), 2)          AS pct_late
FROM v_seller_scorecard
GROUP BY ALL
ORDER BY seller_tier;
