-- =============================================================================
-- 02_pivot_statements.sql
-- Purpose : Turn the long num table (one row per reported number) into wide
--           statement rows: one row per company per fiscal year, with one
--           column per line item (revenue, net income, assets, ...).
-- Run     : paste into the BigQuery console (it shows bytes processed), or
--           bq query --use_legacy_sql=false "$(cat sql/02_pivot_statements.sql)"
-- Creates : sec_fs.latest_10k   the most recent original 10-K per company
--           sec_fs.fin_annual   2 rows per company: latest fiscal year (fy_rank
--                               = 1) and the year before (fy_rank = 2), both
--                               taken from the same 10-K so they are
--                               comparable
-- Method  : 1. Keep each company's latest 10-K (not amended, not superseded).
--           2. Keep consolidated USD numbers for the year-end date (balance
--              sheet, qtrs = 0) or the full year (income and cash flow,
--              qtrs = 4) of the current and prior fiscal year.
--           3. Map several XBRL tags to one line item with a priority order,
--              and keep the highest-priority tag each company reports.
--           4. PIVOT line items into columns.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. Latest original 10-K per company
--    * form = '10-K' drops amendments (10-K/A often restate only one section)
--      and foreign filers (20-F/40-F use IFRS tags).
--    * prevrpt = 0 drops filings a later one superseded.
--    * ROW_NUMBER keeps the newest period if a company filed twice in the
--      window (e.g. one 10-K in early 2025-Q4 and the next in 2026-Q3).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE sec_fs.latest_10k AS
SELECT
    adsh,
    cik,
    name                                AS company,
    sic,
    fye,
    PARSE_DATE('%Y%m%d', period)        AS period_end,
    PARSE_DATE('%Y%m%d', filed)         AS filed_date,
    _TABLE_SUFFIX                       AS source_quarter
FROM `sec_fs.sub_*`
WHERE form = '10-K'
  AND prevrpt = 0
  AND period IS NOT NULL
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY cik
    ORDER BY period DESC, filed DESC, adsh DESC
) = 1;


-- -----------------------------------------------------------------------------
-- 2. Line items, pivoted to one row per company per fiscal year
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE sec_fs.fin_annual AS
WITH tag_map AS (
    -- item: our column name | tag: XBRL tag | priority: 1 = preferred
    -- kind: 'flow' = summed over the year (qtrs = 4), 'stock' = point in time (qtrs = 0)
    SELECT * FROM UNNEST([
        STRUCT('revenue' AS item, 'Revenues' AS tag, 1 AS priority, 'flow' AS kind),
        ('revenue',          'RevenueFromContractWithCustomerExcludingAssessedTax',          2, 'flow'),
        ('revenue',          'RevenueFromContractWithCustomerIncludingAssessedTax',          3, 'flow'),
        ('revenue',          'SalesRevenueNet',                                              4, 'flow'),
        ('cogs',             'CostOfGoodsAndServicesSold',                                   1, 'flow'),
        ('cogs',             'CostOfRevenue',                                                2, 'flow'),
        ('cogs',             'CostOfGoodsSold',                                              3, 'flow'),
        ('gross_profit',     'GrossProfit',                                                  1, 'flow'),
        ('operating_income', 'OperatingIncomeLoss',                                          1, 'flow'),
        ('net_income',       'NetIncomeLoss',                                                1, 'flow'),
        ('net_income',       'ProfitLoss',                                                   2, 'flow'),
        ('cfo',              'NetCashProvidedByUsedInOperatingActivities',                   1, 'flow'),
        ('cfo',              'NetCashProvidedByUsedInOperatingActivitiesContinuingOperations', 2, 'flow'),
        ('capex',            'PaymentsToAcquirePropertyPlantAndEquipment',                   1, 'flow'),
        ('capex',            'PaymentsToAcquireProductiveAssets',                            2, 'flow'),
        ('assets',           'Assets',                                                       1, 'stock'),
        ('liabilities',      'Liabilities',                                                  1, 'stock'),
        ('liab_and_equity',  'LiabilitiesAndStockholdersEquity',                             1, 'stock'),
        ('equity',           'StockholdersEquity',                                           1, 'stock'),
        ('equity',           'StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest', 2, 'stock'),
        ('equity_incl_nci',  'StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest', 1, 'stock'),
        ('equity_incl_nci',  'StockholdersEquity',                                           2, 'stock'),
        ('current_assets',   'AssetsCurrent',                                                1, 'stock'),
        ('current_liabilities', 'LiabilitiesCurrent',                                        1, 'stock'),
        ('receivables',      'AccountsReceivableNetCurrent',                                 1, 'stock'),
        ('receivables',      'ReceivablesNetCurrent',                                        2, 'stock'),
        ('inventory',        'InventoryNet',                                                 1, 'stock'),
        ('inventory',        'RetailRelatedInventoryMerchandise',                            2, 'stock'),
        ('cash',             'CashAndCashEquivalentsAtCarryingValue',                        1, 'stock'),
        ('cash',             'CashCashEquivalentsRestrictedCashAndRestrictedCashEquivalents', 2, 'stock')
    ])
),
facts AS (
    -- Consolidated USD facts for the current and prior fiscal year.
    -- SEC rounds both ddate and period to the nearest month-end, so the prior
    -- year is simply 12 months earlier, even for 52/53-week retail calendars.
    SELECT
        f.cik,
        f.period_end,
        PARSE_DATE('%Y%m%d', n.ddate)                            AS fy_end,
        IF(PARSE_DATE('%Y%m%d', n.ddate) = f.period_end, 1, 2)   AS fy_rank,
        m.item,
        m.priority,
        n.value
    FROM `sec_fs.num_*` n
    JOIN sec_fs.latest_10k f USING (adsh)
    JOIN tag_map m
      ON m.tag = n.tag
     AND n.qtrs = IF(m.kind = 'flow', 4, 0)
    WHERE n.uom = 'USD'
      AND n.version LIKE 'us-gaap/%'          -- standard tags only, not company-defined ones
      AND IFNULL(n.segments, '') = ''         -- consolidated, not a business segment
      AND IFNULL(n.coreg, '') = ''            -- parent registrant, not a subsidiary
      AND PARSE_DATE('%Y%m%d', n.ddate) IN (
            f.period_end,
            LAST_DAY(DATE_SUB(f.period_end, INTERVAL 12 MONTH)))
),
best AS (
    -- One value per company, year and item: the highest-priority tag reported
    SELECT cik, period_end, fy_end, fy_rank, item, value
    FROM facts
    WHERE TRUE                                -- BigQuery wants a WHERE next to QUALIFY
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY cik, fy_rank, item
        ORDER BY priority, ABS(value) DESC
    ) = 1
),
wide AS (
    SELECT *
    FROM best
    PIVOT (
        ANY_VALUE(value) FOR item IN (
            'revenue', 'cogs', 'gross_profit', 'operating_income', 'net_income',
            'cfo', 'capex', 'assets', 'liabilities', 'liab_and_equity',
            'equity', 'equity_incl_nci', 'current_assets', 'current_liabilities',
            'receivables', 'inventory', 'cash')
    )
)
SELECT
    w.cik,
    l.company,
    l.sic,
    l.adsh,
    w.fy_rank,
    w.fy_end,
    w.revenue,
    w.cogs,
    -- Many retailers report revenue and cost of sales but no GrossProfit line
    COALESCE(w.gross_profit, w.revenue - w.cogs)                 AS gross_profit,
    w.operating_income,
    w.net_income,
    w.cfo,
    w.capex,
    w.assets,
    -- About 1 in 10 filers never tag total liabilities; derive it from the
    -- balance sheet identity: liabilities = (liabilities + equity) - equity
    COALESCE(w.liabilities, w.liab_and_equity - w.equity_incl_nci) AS liabilities,
    w.equity,
    w.equity_incl_nci,
    w.current_assets,
    w.current_liabilities,
    w.receivables,
    w.inventory,
    w.cash,
    w.liabilities IS NULL AND w.liab_and_equity IS NOT NULL      AS liabilities_derived
FROM wide w
JOIN sec_fs.latest_10k l USING (cik);


-- -----------------------------------------------------------------------------
-- 3. Checks on the result
-- -----------------------------------------------------------------------------
-- Grain: exactly one row per company per fiscal year
SELECT
    COUNT(*)                                        AS n_rows,
    COUNT(DISTINCT FORMAT('%d|%d', cik, fy_rank))   AS n_keys,
    COUNTIF(fy_rank = 1)                            AS current_year_rows,
    COUNTIF(fy_rank = 2)                            AS prior_year_rows
FROM sec_fs.fin_annual;

-- Fill rate of each line item in the latest fiscal year
SELECT
    COUNT(*)                                            AS companies,
    ROUND(100 * COUNTIF(revenue IS NOT NULL) / COUNT(*), 1)             AS pct_revenue,
    ROUND(100 * COUNTIF(gross_profit IS NOT NULL) / COUNT(*), 1)        AS pct_gross_profit,
    ROUND(100 * COUNTIF(operating_income IS NOT NULL) / COUNT(*), 1)    AS pct_operating_income,
    ROUND(100 * COUNTIF(net_income IS NOT NULL) / COUNT(*), 1)          AS pct_net_income,
    ROUND(100 * COUNTIF(assets IS NOT NULL) / COUNT(*), 1)              AS pct_assets,
    ROUND(100 * COUNTIF(liabilities IS NOT NULL) / COUNT(*), 1)         AS pct_liabilities,
    ROUND(100 * COUNTIF(liabilities_derived) / COUNT(*), 1)             AS pct_liabilities_derived,
    ROUND(100 * COUNTIF(equity IS NOT NULL) / COUNT(*), 1)              AS pct_equity,
    ROUND(100 * COUNTIF(current_assets IS NOT NULL) / COUNT(*), 1)      AS pct_current_assets,
    ROUND(100 * COUNTIF(receivables IS NOT NULL) / COUNT(*), 1)         AS pct_receivables,
    ROUND(100 * COUNTIF(inventory IS NOT NULL) / COUNT(*), 1)           AS pct_inventory,
    ROUND(100 * COUNTIF(cfo IS NOT NULL) / COUNT(*), 1)                 AS pct_cfo
FROM sec_fs.fin_annual
WHERE fy_rank = 1;

-- Balance sheet sanity check: assets should equal liabilities + total equity
-- (including noncontrolling interests). Companies that are off usually carry
-- "mezzanine" equity (redeemable shares) that sits between the two.
SELECT
    COUNT(*)                                                                  AS companies_checked,
    COUNTIF(ABS(assets - (liabilities + equity_incl_nci)) / assets > 0.01)    AS off_by_more_than_1pct
FROM sec_fs.fin_annual
WHERE fy_rank = 1 AND assets > 0 AND NOT liabilities_derived
  AND liabilities IS NOT NULL AND equity_incl_nci IS NOT NULL;

-- Spot check the peer set against the 10-K
SELECT company, fy_end, revenue, net_income, assets, equity
FROM sec_fs.fin_annual
WHERE sic = 5331 AND fy_rank = 1
ORDER BY revenue DESC;
