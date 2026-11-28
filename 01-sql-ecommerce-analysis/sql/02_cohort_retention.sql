-- =============================================================================
-- 02_cohort_retention.sql
-- Question: Of the customers who first bought in a given month, what share
--           came back to buy again 1, 2, 3 ... months later?
-- Run     : duckdb olist.duckdb < sql/02_cohort_retention.sql
-- Needs   : v_orders (built in 01_data_quality.sql)
-- Notes   : A "customer" is customer_unique_id. A cohort is the calendar month
--           of a customer's first delivered order.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. Cohort activity in long format, saved as a view for charting.
--    One row per (cohort_month, month_number) with active customers and the
--    retention rate relative to the cohort's starting size.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_cohort_retention AS
WITH first_purchase AS (
    -- Each customer's cohort = month of their first order
    SELECT
        customer_unique_id,
        MIN(purchase_month) AS cohort_month
    FROM v_orders
    GROUP BY customer_unique_id
),
activity AS (
    -- Every month in which each customer placed at least one order
    SELECT DISTINCT
        o.customer_unique_id,
        f.cohort_month,
        o.purchase_month,
        date_diff('month', f.cohort_month, o.purchase_month) AS month_number
    FROM v_orders o
    JOIN first_purchase f USING (customer_unique_id)
),
cohort_counts AS (
    SELECT
        cohort_month,
        month_number,
        COUNT(DISTINCT customer_unique_id) AS active_customers
    FROM activity
    GROUP BY cohort_month, month_number
)
SELECT
    cohort_month,
    month_number,
    active_customers,
    -- Month 0 is the cohort size; FIRST_VALUE carries it across the cohort's rows
    FIRST_VALUE(active_customers) OVER (
        PARTITION BY cohort_month ORDER BY month_number
    )                                                         AS cohort_size,
    ROUND(100.0 * active_customers / FIRST_VALUE(active_customers) OVER (
        PARTITION BY cohort_month ORDER BY month_number
    ), 2)                                                     AS retention_pct
FROM cohort_counts;


-- -----------------------------------------------------------------------------
-- 2. Classic retention triangle (cohorts as rows, months 1–6 as columns).
--    Conditional aggregation keeps it portable; DuckDB's PIVOT would also work.
--    A month the cohort has reached but where nobody came back shows 0;
--    a month the data doesn't reach yet stays NULL (the empty triangle corner).
--    Cohorts under 100 customers are dropped because their % are noise.
-- -----------------------------------------------------------------------------
WITH months_observable AS (
    SELECT
        cohort_month,
        MAX(cohort_size)                                                     AS cohort_size,
        date_diff('month', cohort_month, (SELECT MAX(purchase_month) FROM v_orders)) AS months_of_data
    FROM v_cohort_retention
    GROUP BY cohort_month
)
SELECT
    m.cohort_month,
    m.cohort_size,
    CASE WHEN m.months_of_data >= 1 THEN COALESCE(MAX(r.retention_pct) FILTER (WHERE r.month_number = 1), 0) END AS m1_pct,
    CASE WHEN m.months_of_data >= 2 THEN COALESCE(MAX(r.retention_pct) FILTER (WHERE r.month_number = 2), 0) END AS m2_pct,
    CASE WHEN m.months_of_data >= 3 THEN COALESCE(MAX(r.retention_pct) FILTER (WHERE r.month_number = 3), 0) END AS m3_pct,
    CASE WHEN m.months_of_data >= 4 THEN COALESCE(MAX(r.retention_pct) FILTER (WHERE r.month_number = 4), 0) END AS m4_pct,
    CASE WHEN m.months_of_data >= 5 THEN COALESCE(MAX(r.retention_pct) FILTER (WHERE r.month_number = 5), 0) END AS m5_pct,
    CASE WHEN m.months_of_data >= 6 THEN COALESCE(MAX(r.retention_pct) FILTER (WHERE r.month_number = 6), 0) END AS m6_pct
FROM months_observable m
JOIN v_cohort_retention r USING (cohort_month)
WHERE m.cohort_size >= 100
GROUP BY m.cohort_month, m.cohort_size, m.months_of_data
ORDER BY m.cohort_month;


-- -----------------------------------------------------------------------------
-- 3. Average retention curve across cohorts, weighted by cohort size.
--    Only cohorts old enough to have reached month N are counted for month N,
--    otherwise young cohorts drag the curve down with zeros they haven't
--    had time to fill.
-- -----------------------------------------------------------------------------
WITH last_month AS (
    SELECT MAX(purchase_month) AS max_month FROM v_orders
),
cohorts AS (
    SELECT DISTINCT cohort_month, cohort_size FROM v_cohort_retention
),
grid AS (
    -- every cohort x every month it could have been observed
    SELECT c.cohort_month, c.cohort_size, m.month_number
    FROM cohorts c
    CROSS JOIN range(0, 13) AS m(month_number)
    CROSS JOIN last_month l
    WHERE date_diff('month', c.cohort_month, l.max_month) >= m.month_number
)
SELECT
    g.month_number,
    COUNT(*)                                                  AS cohorts_observed,
    SUM(COALESCE(r.active_customers, 0))                      AS active_customers,
    SUM(g.cohort_size)                                        AS eligible_customers,
    ROUND(100.0 * SUM(COALESCE(r.active_customers, 0)) / SUM(g.cohort_size), 2) AS weighted_retention_pct
FROM grid g
LEFT JOIN v_cohort_retention r
       ON r.cohort_month = g.cohort_month
      AND r.month_number = g.month_number
GROUP BY g.month_number
ORDER BY g.month_number;


-- -----------------------------------------------------------------------------
-- 4. How many customers ever came back, and how long did it take?
--    LAG() looks at each customer's previous order to measure the gap.
-- -----------------------------------------------------------------------------
WITH ordered AS (
    SELECT
        customer_unique_id,
        purchased_at,
        ROW_NUMBER() OVER (PARTITION BY customer_unique_id ORDER BY purchased_at) AS order_seq,
        LAG(purchased_at) OVER (PARTITION BY customer_unique_id ORDER BY purchased_at) AS prev_purchased_at
    FROM v_orders
),
second_orders AS (
    SELECT
        customer_unique_id,
        date_diff('day', prev_purchased_at, purchased_at) AS days_to_second_order
    FROM ordered
    WHERE order_seq = 2
)
SELECT
    (SELECT COUNT(DISTINCT customer_unique_id) FROM v_orders)               AS customers,
    COUNT(*)                                                                AS repeat_customers,
    ROUND(100.0 * COUNT(*) / (SELECT COUNT(DISTINCT customer_unique_id) FROM v_orders), 2) AS repeat_rate_pct,
    -- Same-day "repeats" are usually one basket split into several orders
    COUNT(*) FILTER (WHERE days_to_second_order = 0)                        AS same_day_second_orders,
    MEDIAN(days_to_second_order) FILTER (WHERE days_to_second_order > 0)    AS median_days_to_return,
    ROUND(AVG(days_to_second_order) FILTER (WHERE days_to_second_order > 0), 1) AS avg_days_to_return
FROM second_orders;
