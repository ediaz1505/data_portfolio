-- =============================================================================
-- 04_peer_rank.sql
-- Question: How does Target stack up against its industry peers on growth,
--           profitability, returns, liquidity, leverage and working capital?
-- Run     : paste into the BigQuery console (it shows bytes processed), or
--           bq query --use_legacy_sql=false "$(cat sql/04_peer_rank.sql)"
-- Needs   : sec_fs.ratios (03_ratios.sql)
-- Creates : sec_fs.peer_ranks   one row per company per metric, with its
--                               percentile within its SIC code and the peer
--                               median
-- Method  : * Peers = companies with the same 4-digit SIC code (Target: 5331,
--             Retail - Variety Stores). SIC codes with fewer than 5 companies
--             reporting a metric get no rank for it.
--           * PERCENT_RANK puts the lowest value at 0 and the highest at 1.
--             For metrics where lower is better (leverage, DSO, DIO) the score
--             is flipped, so a score near 1 always means "better than peers".
--           * Change focal_cik to benchmark any other company (CIK is on
--             EDGAR; Walmart = 104169, Costco = 909832).
-- =============================================================================

DECLARE focal_cik INT64 DEFAULT 27419;   -- Target Corp


-- -----------------------------------------------------------------------------
-- 1. Percentile of every company on every metric, within its SIC code
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE sec_fs.peer_ranks AS
WITH long AS (
    -- UNPIVOT turns 12 ratio columns into rows, so one window function ranks
    -- them all. Rows with a NULL ratio are dropped automatically.
    SELECT cik, company, sic, metric, value
    FROM sec_fs.ratios
    UNPIVOT (value FOR metric IN (
        revenue_growth, gross_margin, operating_margin, net_margin, fcf_margin,
        roe, roa, asset_turnover, current_ratio, liabilities_to_equity,
        dso_days, dio_days))
),
ranked AS (
    SELECT
        *,
        COUNT(*)       OVER peers                       AS peer_n,
        PERCENT_RANK() OVER (peers ORDER BY value)      AS pct_rank,
        PERCENTILE_CONT(value, 0.5) OVER peers          AS peer_median
    FROM long
    WINDOW peers AS (PARTITION BY sic, metric)
)
SELECT
    cik,
    company,
    sic,
    metric,
    CASE
        WHEN metric IN ('revenue_growth', 'gross_margin', 'operating_margin',
                        'net_margin', 'fcf_margin')         THEN '1. Growth & margins'
        WHEN metric IN ('roe', 'roa', 'asset_turnover')     THEN '2. Returns'
        WHEN metric IN ('current_ratio', 'liabilities_to_equity')
                                                            THEN '3. Liquidity & leverage'
        ELSE                                                     '4. Working capital'
    END                                                     AS metric_group,
    value,
    peer_median,
    peer_n,
    IF(peer_n >= 5,
       IF(metric IN ('liabilities_to_equity', 'dso_days', 'dio_days'),
          1 - pct_rank, pct_rank),
       NULL)                                                AS score   -- 1 = best in group
FROM ranked;


-- -----------------------------------------------------------------------------
-- 2. Target's scorecard: value, peer median and percentile on each metric
-- -----------------------------------------------------------------------------
SELECT
    metric_group,
    metric,
    ROUND(value, 3)                 AS target,
    ROUND(peer_median, 3)           AS peer_median,
    ROUND(value - peer_median, 3)   AS gap_vs_median,
    peer_n,
    ROUND(100 * score)              AS percentile_score   -- 100 = best among peers
FROM sec_fs.peer_ranks
WHERE cik = focal_cik
ORDER BY metric_group, metric;


-- -----------------------------------------------------------------------------
-- 3. The whole peer group side by side, ordered by average score
--    A single "composite" score hides trade-offs (Costco's thin margins vs. its
--    fast asset turnover), so the per-metric columns stay in the output.
-- -----------------------------------------------------------------------------
SELECT
    company,
    ROUND(100 * AVG(score))                                                AS avg_score,
    ROUND(100 * MAX(IF(metric = 'revenue_growth',   value, NULL)), 1)      AS rev_growth_pct,
    ROUND(100 * MAX(IF(metric = 'gross_margin',     value, NULL)), 1)      AS gross_margin_pct,
    ROUND(100 * MAX(IF(metric = 'operating_margin', value, NULL)), 1)      AS op_margin_pct,
    ROUND(100 * MAX(IF(metric = 'roe',              value, NULL)), 1)      AS roe_pct,
    ROUND(      MAX(IF(metric = 'asset_turnover',   value, NULL)), 2)      AS asset_turnover,
    ROUND(      MAX(IF(metric = 'current_ratio',    value, NULL)), 2)      AS current_ratio,
    ROUND(      MAX(IF(metric = 'liabilities_to_equity', value, NULL)), 2) AS liab_to_equity,
    ROUND(      MAX(IF(metric = 'dio_days',         value, NULL)), 0)      AS dio_days
FROM sec_fs.peer_ranks
WHERE sic = (SELECT sic FROM sec_fs.ratios WHERE cik = focal_cik)
GROUP BY company
ORDER BY avg_score DESC;


-- -----------------------------------------------------------------------------
-- 4. Where Target trails: metrics in its bottom half, with the dollar size of
--    the gap where it has one.
--    * Margins: (peer median - Target) x Target revenue = the extra profit or
--      cash Target would earn at the median margin.
--    * Growth: (peer median - Target) x last year's revenue = the extra sales
--      Target would have booked growing at the median rate.
-- -----------------------------------------------------------------------------
SELECT
    p.metric,
    ROUND(p.value, 4)                                         AS target,
    ROUND(p.peer_median, 4)                                   AS peer_median,
    ROUND(100 * p.score)                                      AS percentile_score,
    CASE
        WHEN p.metric IN ('gross_margin', 'operating_margin', 'net_margin', 'fcf_margin')
            THEN ROUND((p.peer_median - p.value) * r.revenue / 1e9, 2)
        WHEN p.metric = 'revenue_growth'
            THEN ROUND((p.peer_median - p.value) * r.revenue / (1 + p.value) / 1e9, 2)
    END                                                       AS gap_usd_bn
FROM sec_fs.peer_ranks p
JOIN sec_fs.ratios r USING (cik)
WHERE p.cik = focal_cik
  AND p.score < 0.5
ORDER BY p.score;


-- -----------------------------------------------------------------------------
-- 5. DuPont: where does each company's return on equity come from?
--    ROE = net margin x asset turnover x equity multiplier
--        = (NI / revenue) x (revenue / avg assets) x (avg assets / avg equity)
--    The same ROE can come from high margins (dollar stores), fast asset
--    turnover (warehouse clubs) or borrowed money (a high multiplier).
-- -----------------------------------------------------------------------------
SELECT
    company,
    ROUND(100 * roe, 1)                                  AS roe_pct,
    ROUND(100 * net_margin, 1)                           AS net_margin_pct,
    ROUND(asset_turnover, 2)                             AS asset_turnover,
    ROUND(SAFE_DIVIDE(roe, roa), 2)                      AS equity_multiplier,
    -- Check: the three parts multiply back to ROE
    ROUND(100 * net_margin * asset_turnover * SAFE_DIVIDE(roe, roa), 1) AS roe_rebuilt_pct
FROM sec_fs.ratios
WHERE sic = (SELECT sic FROM sec_fs.ratios WHERE cik = focal_cik)
ORDER BY equity_multiplier DESC;


-- -----------------------------------------------------------------------------
-- 6. Context: how does discount retail compare with the rest of retail?
--    Median ratios for every retail SIC code (5200-5999) with 5+ companies.
-- -----------------------------------------------------------------------------
SELECT
    sic,
    COUNT(*)                                                           AS companies,
    ROUND(100 * APPROX_QUANTILES(revenue_growth,   2)[OFFSET(1)], 1)   AS med_rev_growth_pct,
    ROUND(100 * APPROX_QUANTILES(gross_margin,     2)[OFFSET(1)], 1)   AS med_gross_margin_pct,
    ROUND(100 * APPROX_QUANTILES(operating_margin, 2)[OFFSET(1)], 1)   AS med_op_margin_pct,
    ROUND(100 * APPROX_QUANTILES(roe,              2)[OFFSET(1)], 1)   AS med_roe_pct,
    ROUND(      APPROX_QUANTILES(asset_turnover,   2)[OFFSET(1)], 2)   AS med_asset_turnover,
    ROUND(      APPROX_QUANTILES(dio_days,         2)[OFFSET(1)], 0)   AS med_dio_days
FROM sec_fs.ratios
WHERE sic BETWEEN 5200 AND 5999
GROUP BY sic
HAVING COUNT(*) >= 5
ORDER BY med_op_margin_pct DESC;
