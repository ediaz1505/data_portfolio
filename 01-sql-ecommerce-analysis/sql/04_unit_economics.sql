-- =============================================================================
-- 04_unit_economics.sql
-- Question: What is an order and a customer worth, and how much of each
--           sale goes to shipping?
-- Run     : duckdb olist.duckdb < sql/04_unit_economics.sql
-- Needs   : v_orders, v_order_lines (built in 01_data_quality.sql)
-- Notes   : Revenue = item price + freight (what the customer paid for the
--           basket). Olist does not publish costs or margins, so "CLV" here
--           is historical revenue per customer, not profit.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. Headline unit economics
-- -----------------------------------------------------------------------------
SELECT
    COUNT(*)                                                  AS orders,
    COUNT(DISTINCT customer_unique_id)                        AS customers,
    ROUND(SUM(order_revenue), 0)                              AS revenue,
    ROUND(AVG(order_revenue), 2)                              AS aov,              -- average order value
    ROUND(MEDIAN(order_revenue), 2)                           AS median_order_value,
    ROUND(AVG(n_items), 2)                                    AS items_per_order,
    ROUND(100.0 * SUM(freight_value) / SUM(order_revenue), 2) AS freight_pct_of_revenue,
    ROUND(COUNT(*) / COUNT(DISTINCT customer_unique_id), 3)   AS orders_per_customer,
    ROUND(SUM(order_revenue) / COUNT(DISTINCT customer_unique_id), 2) AS revenue_per_customer
FROM v_orders;


-- -----------------------------------------------------------------------------
-- 2. Monthly trend with month-over-month growth (LAG) and a running total
--    Starts in Jan 2017: the 2016 months have almost no orders (see 01,
--    section 4) and would produce meaningless growth rates.
-- -----------------------------------------------------------------------------
WITH monthly AS (
    SELECT
        purchase_month,
        COUNT(*)                         AS orders,
        SUM(order_revenue)               AS revenue,
        SUM(freight_value)               AS freight
    FROM v_orders
    WHERE purchase_month >= DATE '2017-01-01'
    GROUP BY purchase_month
)
SELECT
    purchase_month,
    orders,
    ROUND(revenue, 0)                                                   AS revenue,
    ROUND(revenue / orders, 2)                                          AS aov,
    ROUND(100.0 * freight / revenue, 2)                                 AS freight_pct,
    ROUND(100.0 * (revenue - LAG(revenue) OVER w) / LAG(revenue) OVER w, 1) AS revenue_mom_pct,
    ROUND(SUM(revenue) OVER (w ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 0) AS cumulative_revenue,
    -- 3-month moving average smooths out the seasonal spikes (e.g. Black Friday)
    ROUND(AVG(revenue) OVER (w ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 0) AS revenue_3m_avg
FROM monthly
WINDOW w AS (ORDER BY purchase_month)
ORDER BY purchase_month;


-- -----------------------------------------------------------------------------
-- 3. Freight burden by category
--    Categories where shipping is a large share of the basket are the ones
--    where customers feel delivery cost most. Minimum 500 order lines.
-- -----------------------------------------------------------------------------
SELECT
    category,
    COUNT(*)                                                         AS order_lines,
    ROUND(AVG(price), 2)                                             AS avg_item_price,
    ROUND(AVG(freight_value), 2)                                     AS avg_freight,
    ROUND(100.0 * SUM(freight_value) / SUM(price + freight_value), 2) AS freight_pct_of_revenue,
    RANK() OVER (ORDER BY SUM(freight_value) / SUM(price + freight_value) DESC) AS freight_burden_rank
FROM v_order_lines
GROUP BY category
HAVING COUNT(*) >= 500
ORDER BY freight_burden_rank;


-- -----------------------------------------------------------------------------
-- 4. Freight % by order size: is shipping a bigger problem for small orders?
-- -----------------------------------------------------------------------------
SELECT
    CASE
        WHEN items_value <  50 THEN '1: under 50'
        WHEN items_value < 100 THEN '2: 50–100'
        WHEN items_value < 200 THEN '3: 100–200'
        WHEN items_value < 500 THEN '4: 200–500'
        ELSE                        '5: 500+'
    END                                                       AS basket_size_brl,
    COUNT(*)                                                  AS orders,
    ROUND(AVG(freight_value), 2)                              AS avg_freight,
    ROUND(100.0 * SUM(freight_value) / SUM(order_revenue), 2) AS freight_pct_of_revenue
FROM v_orders
GROUP BY ALL
ORDER BY basket_size_brl;


-- -----------------------------------------------------------------------------
-- 5. Customer lifetime value (historical, revenue-based)
--    Simple formula: CLV = AOV x orders per customer.
--    Shown overall and by customer state, so differences in value per
--    customer across regions are visible.
-- -----------------------------------------------------------------------------
WITH per_customer AS (
    SELECT
        customer_unique_id,
        -- a customer's state = the state on their first order
        arg_min(customer_state, purchased_at) AS customer_state,
        COUNT(*)                              AS orders,
        SUM(order_revenue)                    AS lifetime_revenue
    FROM v_orders
    GROUP BY customer_unique_id
)
SELECT
    COALESCE(customer_state, 'ALL')                         AS customer_state,
    COUNT(*)                                                AS customers,
    ROUND(SUM(lifetime_revenue) / SUM(orders), 2)           AS aov,
    ROUND(SUM(orders) / COUNT(*), 3)                        AS orders_per_customer,
    ROUND(AVG(lifetime_revenue), 2)                         AS clv,
    ROUND(MEDIAN(lifetime_revenue), 2)                      AS median_clv
FROM per_customer
GROUP BY ROLLUP (customer_state)                            -- ROLLUP adds the 'ALL' total row
HAVING COUNT(*) >= 1000 OR customer_state IS NULL
ORDER BY GROUPING(customer_state) DESC, clv DESC;           -- total row first, then states


-- -----------------------------------------------------------------------------
-- 6. CLV of one-time vs. repeat customers: the value of a second order
-- -----------------------------------------------------------------------------
WITH per_customer AS (
    SELECT customer_unique_id, COUNT(*) AS orders, SUM(order_revenue) AS lifetime_revenue
    FROM v_orders
    GROUP BY customer_unique_id
)
SELECT
    CASE WHEN orders = 1 THEN 'one-time' ELSE 'repeat' END   AS customer_type,
    COUNT(*)                                                 AS customers,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2)       AS pct_customers,
    ROUND(AVG(lifetime_revenue), 2)                          AS avg_clv,
    ROUND(100.0 * SUM(lifetime_revenue) / SUM(SUM(lifetime_revenue)) OVER (), 2) AS pct_revenue
FROM per_customer
GROUP BY ALL
ORDER BY customer_type;
