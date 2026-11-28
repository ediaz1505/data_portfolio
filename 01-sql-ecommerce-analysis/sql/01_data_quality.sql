-- =============================================================================
-- 01_data_quality.sql
-- Purpose : Profile the raw Olist tables before any analysis, then build the
--           clean views that every later script reads from.
-- Run     : duckdb olist.duckdb < sql/01_data_quality.sql   (after 00_load.sql)
-- Sections: 1. Row counts and grain      2. Nulls in key columns
--           3. Duplicates                4. Date ranges and order status
--           5. Referential integrity     6. Clean analysis views
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. Row counts and grain
--    Each table should have one row per its natural key. If n_rows and
--    n_distinct_keys differ, the table is not at the grain we expect.
-- -----------------------------------------------------------------------------
SELECT 'orders'      AS tbl, COUNT(*) AS n_rows, COUNT(DISTINCT order_id)                    AS n_distinct_keys, 'order_id'                 AS grain FROM orders
UNION ALL SELECT 'customers',   COUNT(*), COUNT(DISTINCT customer_id),                        'customer_id'              FROM customers
UNION ALL SELECT 'order_items', COUNT(*), COUNT(DISTINCT (order_id, order_item_id)),          'order_id + order_item_id' FROM order_items
UNION ALL SELECT 'payments',    COUNT(*), COUNT(DISTINCT (order_id, payment_sequential)),     'order_id + payment_seq'   FROM payments
UNION ALL SELECT 'reviews',     COUNT(*), COUNT(DISTINCT review_id),                          'review_id'                FROM reviews
UNION ALL SELECT 'products',    COUNT(*), COUNT(DISTINCT product_id),                         'product_id'               FROM products
UNION ALL SELECT 'sellers',     COUNT(*), COUNT(DISTINCT seller_id),                          'seller_id'                FROM sellers
ORDER BY tbl;

-- customer_id is created per ORDER in Olist; customer_unique_id is the real
-- person. This is why later scripts always group by customer_unique_id.
SELECT
    COUNT(DISTINCT customer_id)        AS customer_ids,
    COUNT(DISTINCT customer_unique_id) AS unique_customers,
    ROUND(COUNT(DISTINCT customer_id) / COUNT(DISTINCT customer_unique_id), 3) AS ids_per_person
FROM customers;


-- -----------------------------------------------------------------------------
-- 2. Nulls in the columns the analysis depends on
--    COUNT(*) - COUNT(col) = number of NULLs in col.
-- -----------------------------------------------------------------------------
SELECT
    COUNT(*)                                                    AS n_orders,
    COUNT(*) - COUNT(order_approved_at)                         AS null_approved_at,
    COUNT(*) - COUNT(order_delivered_carrier_date)              AS null_delivered_carrier,
    COUNT(*) - COUNT(order_delivered_customer_date)             AS null_delivered_customer,
    COUNT(*) - COUNT(order_estimated_delivery_date)             AS null_estimated_delivery,
    -- Delivered orders should always have a delivery date
    COUNT(*) FILTER (WHERE order_status = 'delivered'
                       AND order_delivered_customer_date IS NULL) AS delivered_but_no_date
FROM orders;

SELECT
    COUNT(*)                                     AS n_products,
    COUNT(*) - COUNT(product_category_name)      AS null_category,
    COUNT(*) - COUNT(product_weight_g)           AS null_weight
FROM products;

-- Categories with no English translation (they would drop out of an INNER JOIN)
SELECT DISTINCT p.product_category_name
FROM products p
LEFT JOIN category_translation t USING (product_category_name)
WHERE p.product_category_name IS NOT NULL
  AND t.product_category_name IS NULL;

SELECT
    COUNT(*)                                     AS n_reviews,
    COUNT(*) - COUNT(review_comment_message)     AS null_comment,
    ROUND(100.0 * (COUNT(*) - COUNT(review_comment_message)) / COUNT(*), 1) AS pct_no_comment
FROM reviews;


-- -----------------------------------------------------------------------------
-- 3. Duplicates
-- -----------------------------------------------------------------------------
-- 3a. review_id is not unique: the same review can be attached to several orders
SELECT COUNT(*) AS review_ids_used_more_than_once
FROM (SELECT review_id FROM reviews GROUP BY review_id HAVING COUNT(*) > 1);

-- 3b. Some orders have more than one review. Script 05 keeps only the latest.
SELECT n_reviews_on_order, COUNT(*) AS n_orders
FROM (SELECT order_id, COUNT(*) AS n_reviews_on_order FROM reviews GROUP BY order_id)
GROUP BY n_reviews_on_order
ORDER BY n_reviews_on_order;

-- 3c. Geolocation has many rows per zip prefix (one per lat/long sample)
SELECT
    COUNT(*)                                   AS n_rows,
    COUNT(DISTINCT geolocation_zip_code_prefix) AS n_zip_prefixes
FROM geolocation;


-- -----------------------------------------------------------------------------
-- 4. Date ranges and order status
-- -----------------------------------------------------------------------------
SELECT
    MIN(order_purchase_timestamp) AS first_purchase,
    MAX(order_purchase_timestamp) AS last_purchase,
    date_diff('day', MIN(order_purchase_timestamp), MAX(order_purchase_timestamp)) AS days_covered
FROM orders;

-- Orders per month: the first and last few months are very thin, which matters
-- for cohort and trend charts (partial months look like crashes).
SELECT
    date_trunc('month', order_purchase_timestamp)::DATE AS purchase_month,
    COUNT(*)                                            AS n_orders
FROM orders
GROUP BY ALL
ORDER BY purchase_month;

SELECT
    order_status,
    COUNT(*)                                           AS n_orders,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_orders   -- window over the grouped result
FROM orders
GROUP BY order_status
ORDER BY n_orders DESC;

-- Impossible sequences: delivered before purchase, or approved before purchase
SELECT
    COUNT(*) FILTER (WHERE order_delivered_customer_date < order_purchase_timestamp) AS delivered_before_purchase,
    COUNT(*) FILTER (WHERE order_approved_at            < order_purchase_timestamp) AS approved_before_purchase,
    COUNT(*) FILTER (WHERE order_delivered_customer_date < order_delivered_carrier_date) AS customer_before_carrier
FROM orders;


-- -----------------------------------------------------------------------------
-- 5. Referential integrity (anti-joins)
-- -----------------------------------------------------------------------------
SELECT 'orders without items'      AS check_name, COUNT(*) AS n FROM orders o      WHERE NOT EXISTS (SELECT 1 FROM order_items i WHERE i.order_id = o.order_id)
UNION ALL
SELECT 'orders without payments',          COUNT(*)      FROM orders o      WHERE NOT EXISTS (SELECT 1 FROM payments p    WHERE p.order_id = o.order_id)
UNION ALL
SELECT 'orders without a customer',        COUNT(*)      FROM orders o      WHERE NOT EXISTS (SELECT 1 FROM customers c   WHERE c.customer_id = o.customer_id)
UNION ALL
SELECT 'items with unknown product',       COUNT(*)      FROM order_items i WHERE NOT EXISTS (SELECT 1 FROM products p    WHERE p.product_id = i.product_id)
UNION ALL
SELECT 'items with unknown seller',        COUNT(*)      FROM order_items i WHERE NOT EXISTS (SELECT 1 FROM sellers s     WHERE s.seller_id = i.seller_id);

-- Item totals (price + freight) vs. what was actually paid. Small gaps are
-- normal (vouchers, installment interest); large gaps are worth knowing about.
WITH item_totals AS (
    SELECT order_id, SUM(price + freight_value) AS items_total
    FROM order_items GROUP BY order_id
),
pay_totals AS (
    SELECT order_id, SUM(payment_value) AS paid_total
    FROM payments GROUP BY order_id
)
SELECT
    COUNT(*)                                                   AS orders_compared,
    COUNT(*) FILTER (WHERE ABS(items_total - paid_total) > 1)  AS orders_off_by_more_than_1_brl,
    ROUND(SUM(items_total), 2)                                 AS total_items_value,
    ROUND(SUM(paid_total), 2)                                  AS total_paid
FROM item_totals JOIN pay_totals USING (order_id);


-- =============================================================================
-- 6. Clean analysis views
--    Decisions taken from the checks above, written once and reused by
--    scripts 02–06:
--      * Analyse delivered orders only (cancelled/unavailable orders have no
--        complete revenue or delivery story).
--      * Identify people by customer_unique_id, not customer_id.
--      * Revenue = item price + freight from order_items (payments include
--        installment interest and vouchers, so they are not "sales").
-- =============================================================================

-- One row per delivered order, with the real customer and order-level money.
CREATE OR REPLACE VIEW v_orders AS
WITH items AS (
    SELECT
        order_id,
        COUNT(*)                 AS n_items,
        SUM(price)               AS items_value,
        SUM(freight_value)       AS freight_value
    FROM order_items
    GROUP BY order_id
)
SELECT
    o.order_id,
    c.customer_unique_id,
    c.customer_state,
    o.order_purchase_timestamp                         AS purchased_at,
    date_trunc('month', o.order_purchase_timestamp)::DATE AS purchase_month,
    o.order_delivered_customer_date                    AS delivered_at,
    o.order_estimated_delivery_date                    AS estimated_at,
    i.n_items,
    i.items_value,
    i.freight_value,
    i.items_value + i.freight_value                    AS order_revenue
FROM orders o
JOIN customers c USING (customer_id)
JOIN items     i USING (order_id)          -- drops the few orders with no items
WHERE o.order_status = 'delivered'
  AND o.order_delivered_customer_date IS NOT NULL;

-- One row per order line, with English category names and seller.
CREATE OR REPLACE VIEW v_order_lines AS
SELECT
    i.order_id,
    i.order_item_id,
    i.product_id,
    i.seller_id,
    COALESCE(t.product_category_name_english,
             p.product_category_name,
             'unknown')                 AS category,
    i.price,
    i.freight_value
FROM order_items i
JOIN v_orders            o USING (order_id)   -- inherit the delivered-only filter
LEFT JOIN products       p USING (product_id)
LEFT JOIN category_translation t USING (product_category_name);

-- Sanity check on the views
SELECT
    (SELECT COUNT(*) FROM v_orders)                         AS delivered_orders,
    (SELECT COUNT(DISTINCT customer_unique_id) FROM v_orders) AS customers,
    (SELECT COUNT(*) FROM v_order_lines)                    AS order_lines;
