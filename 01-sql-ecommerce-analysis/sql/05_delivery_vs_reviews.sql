-- =============================================================================
-- 05_delivery_vs_reviews.sql
-- Question: How much do late deliveries hurt review scores, and does a bad
--           experience stop customers from coming back?
-- Run     : duckdb olist.duckdb < sql/05_delivery_vs_reviews.sql
-- Needs   : v_orders (built in 01_data_quality.sql)
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. One row per delivered order with delivery timing and its review
--    Some orders have several reviews (see 01, section 3b). ROW_NUMBER keeps
--    the most recently answered one so each order counts once.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_delivery_reviews AS
WITH latest_review AS (
    SELECT order_id, review_score
    FROM (
        SELECT
            order_id,
            review_score,
            ROW_NUMBER() OVER (
                PARTITION BY order_id
                ORDER BY review_answer_timestamp DESC, review_creation_date DESC
            ) AS rn
        FROM reviews
    )
    WHERE rn = 1
)
SELECT
    o.order_id,
    o.customer_unique_id,
    o.customer_state,
    o.purchased_at,
    date_diff('day', o.purchased_at, o.delivered_at)                 AS days_to_deliver,
    -- positive = arrived after the promised date, negative = early
    date_diff('day', o.estimated_at::DATE, o.delivered_at::DATE)     AS days_late,
    o.delivered_at::DATE > o.estimated_at::DATE                      AS is_late,
    r.review_score
FROM v_orders o
LEFT JOIN latest_review r USING (order_id);


-- -----------------------------------------------------------------------------
-- 2. Headline: on-time vs. late
-- -----------------------------------------------------------------------------
SELECT
    CASE WHEN is_late THEN 'late' ELSE 'on time / early' END        AS delivery,
    COUNT(*)                                                        AS orders,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2)              AS pct_orders,
    ROUND(AVG(review_score), 2)                                     AS avg_review,
    ROUND(100.0 * AVG(CASE WHEN review_score <= 2 THEN 1 ELSE 0 END), 2) AS pct_1_2_star,
    ROUND(100.0 * AVG(CASE WHEN review_score  = 5 THEN 1 ELSE 0 END), 2) AS pct_5_star
FROM v_delivery_reviews
WHERE review_score IS NOT NULL
GROUP BY ALL
ORDER BY delivery;


-- -----------------------------------------------------------------------------
-- 3. Dose–response: review score by how early/late the order arrived
-- -----------------------------------------------------------------------------
SELECT
    CASE
        WHEN days_late <= -15 THEN '01: 15+ days early'
        WHEN days_late <=  -8 THEN '02: 8–14 days early'
        WHEN days_late <=  -1 THEN '03: 1–7 days early'
        WHEN days_late  =   0 THEN '04: on the day'
        WHEN days_late <=   3 THEN '05: 1–3 days late'
        WHEN days_late <=   7 THEN '06: 4–7 days late'
        WHEN days_late <=  14 THEN '07: 8–14 days late'
        ELSE                       '08: 15+ days late'
    END                                                             AS delivery_bucket,
    COUNT(*)                                                        AS orders,
    ROUND(AVG(review_score), 2)                                     AS avg_review,
    ROUND(100.0 * AVG(CASE WHEN review_score <= 2 THEN 1 ELSE 0 END), 2) AS pct_1_2_star
FROM v_delivery_reviews
WHERE review_score IS NOT NULL
GROUP BY ALL
ORDER BY delivery_bucket;

-- Correlation between lateness and score (Pearson; review_score is ordinal,
-- so treat this as a direction-and-strength summary, not a precise measure)
SELECT
    ROUND(corr(days_late, review_score), 3)       AS corr_days_late_vs_score,
    ROUND(corr(days_to_deliver, review_score), 3) AS corr_delivery_time_vs_score
FROM v_delivery_reviews
WHERE review_score IS NOT NULL;


-- -----------------------------------------------------------------------------
-- 4. Late-delivery rate by customer state (where is the problem?)
-- -----------------------------------------------------------------------------
SELECT
    customer_state,
    COUNT(*)                                                    AS orders,
    ROUND(AVG(days_to_deliver), 1)                              AS avg_days_to_deliver,
    ROUND(100.0 * AVG(is_late::INT), 2)                         AS pct_late,
    ROUND(AVG(review_score), 2)                                 AS avg_review,
    RANK() OVER (ORDER BY AVG(is_late::INT) DESC)               AS late_rank
FROM v_delivery_reviews
GROUP BY customer_state
HAVING COUNT(*) >= 300
ORDER BY late_rank;


-- -----------------------------------------------------------------------------
-- 5. Does the FIRST experience predict whether a customer comes back?
--    ROW_NUMBER picks each customer's first order; we then check whether a
--    later order exists.
-- -----------------------------------------------------------------------------
WITH numbered AS (
    SELECT
        *,
        ROW_NUMBER() OVER (PARTITION BY customer_unique_id ORDER BY purchased_at) AS order_seq,
        COUNT(*)     OVER (PARTITION BY customer_unique_id)                       AS total_orders
    FROM v_delivery_reviews
),
first_orders AS (
    SELECT * FROM numbered WHERE order_seq = 1
)
SELECT
    CASE WHEN is_late THEN 'late' ELSE 'on time / early' END     AS first_order_delivery,
    CASE WHEN review_score <= 2 THEN '1–2 stars'
         WHEN review_score =  3 THEN '3 stars'
         WHEN review_score >= 4 THEN '4–5 stars'
         ELSE 'no review' END                                    AS first_order_review,
    COUNT(*)                                                     AS customers,
    ROUND(100.0 * AVG(CASE WHEN total_orders > 1 THEN 1 ELSE 0 END), 2) AS pct_returned
FROM first_orders
GROUP BY ALL
ORDER BY first_order_delivery, first_order_review;
