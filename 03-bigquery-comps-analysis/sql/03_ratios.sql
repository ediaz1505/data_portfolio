-- =============================================================================
-- 03_ratios.sql
-- Purpose : Compute growth, profitability, return, liquidity, leverage and
--           working-capital ratios for every company's latest fiscal year.
-- Run     : paste into the BigQuery console (it shows bytes processed), or
--           bq query --use_legacy_sql=false "$(cat sql/03_ratios.sql)"
-- Needs   : sec_fs.fin_annual (02_pivot_statements.sql)
-- Creates : sec_fs.ratios   one row per company
-- Rules   : * SAFE_DIVIDE returns NULL instead of failing on a zero denominator.
--           * Returns and turnover use the AVERAGE of opening and closing
--             balances, because income is earned over the whole year.
--           * ROE is left NULL when equity is negative or zero: a loss divided
--             by negative equity would show up as a healthy positive return.
--           * Only operating companies with at least $50M revenue are kept,
--             which drops shells, SPACs and funds that would distort the ranks.
-- =============================================================================


CREATE OR REPLACE TABLE sec_fs.ratios AS
WITH paired AS (
    -- Put each company's current year next to its prior year on one row
    SELECT
        cy.*,
        py.revenue      AS revenue_py,
        py.assets       AS assets_py,
        py.equity       AS equity_py,
        py.receivables  AS receivables_py,
        py.inventory    AS inventory_py
    FROM sec_fs.fin_annual cy
    LEFT JOIN sec_fs.fin_annual py
      ON py.cik = cy.cik AND py.fy_rank = 2
    WHERE cy.fy_rank = 1
),
averaged AS (
    SELECT
        *,
        -- Average balance if both years exist, otherwise fall back to year-end
        COALESCE((assets + assets_py) / 2,           assets)      AS avg_assets,
        COALESCE((equity + equity_py) / 2,           equity)      AS avg_equity,
        COALESCE((receivables + receivables_py) / 2, receivables) AS avg_receivables,
        COALESCE((inventory + inventory_py) / 2,     inventory)   AS avg_inventory
    FROM paired
)
SELECT
    cik,
    company,
    sic,
    fy_end,
    revenue,
    net_income,
    assets,

    -- Growth
    SAFE_DIVIDE(revenue - revenue_py, revenue_py)                  AS revenue_growth,

    -- Profitability (share of revenue)
    SAFE_DIVIDE(gross_profit, revenue)                             AS gross_margin,
    SAFE_DIVIDE(operating_income, revenue)                         AS operating_margin,
    SAFE_DIVIDE(net_income, revenue)                               AS net_margin,
    SAFE_DIVIDE(cfo - capex, revenue)                              AS fcf_margin,

    -- Returns
    IF(avg_equity > 0, SAFE_DIVIDE(net_income, avg_equity), NULL)  AS roe,
    SAFE_DIVIDE(net_income, avg_assets)                            AS roa,
    SAFE_DIVIDE(revenue, avg_assets)                               AS asset_turnover,

    -- Liquidity and leverage
    SAFE_DIVIDE(current_assets, current_liabilities)               AS current_ratio,
    IF(equity > 0, SAFE_DIVIDE(liabilities, equity), NULL)         AS liabilities_to_equity,

    -- Working capital, in days
    SAFE_DIVIDE(avg_receivables, revenue) * 365                    AS dso_days,
    SAFE_DIVIDE(avg_inventory, cogs) * 365                         AS dio_days
FROM averaged
WHERE revenue >= 50e6;


-- -----------------------------------------------------------------------------
-- Checks
-- -----------------------------------------------------------------------------
-- How many companies have each ratio?
SELECT
    COUNT(*)                         AS companies,
    COUNT(revenue_growth)            AS has_growth,
    COUNT(gross_margin)              AS has_gross_margin,
    COUNT(operating_margin)          AS has_operating_margin,
    COUNT(roe)                       AS has_roe,
    COUNT(current_ratio)             AS has_current_ratio,
    COUNT(liabilities_to_equity)     AS has_leverage,
    COUNT(dso_days)                  AS has_dso,
    COUNT(dio_days)                  AS has_dio
FROM sec_fs.ratios;

-- Distribution of each ratio across all companies (5th, 50th, 95th percentile).
-- Extreme tails come from tiny or distressed companies; 04 compares within
-- an industry, where the spread is much narrower.
SELECT
    metric,
    ROUND(q[OFFSET(1)], 3)  AS p05,
    ROUND(q[OFFSET(10)], 3) AS median,
    ROUND(q[OFFSET(19)], 3) AS p95
FROM (
    SELECT metric, APPROX_QUANTILES(value, 20) AS q
    FROM sec_fs.ratios
    UNPIVOT (value FOR metric IN (
        revenue_growth, gross_margin, operating_margin, net_margin, fcf_margin,
        roe, roa, asset_turnover, current_ratio, liabilities_to_equity,
        dso_days, dio_days))
    GROUP BY metric
)
ORDER BY metric;

-- The peer set
SELECT
    company,
    fy_end,
    ROUND(revenue / 1e9, 1)              AS revenue_bn,
    ROUND(100 * revenue_growth, 1)       AS rev_growth_pct,
    ROUND(100 * gross_margin, 1)         AS gross_margin_pct,
    ROUND(100 * operating_margin, 1)     AS op_margin_pct,
    ROUND(100 * roe, 1)                  AS roe_pct,
    ROUND(current_ratio, 2)              AS current_ratio,
    ROUND(liabilities_to_equity, 2)      AS liab_to_equity,
    ROUND(dio_days, 0)                   AS dio_days
FROM sec_fs.ratios
WHERE sic = 5331
ORDER BY revenue DESC;
