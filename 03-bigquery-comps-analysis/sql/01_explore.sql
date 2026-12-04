-- =============================================================================
-- 01_explore.sql
-- Purpose : Profile the SEC filings before building anything: which forms and
--           industries are in the data, whether the tables are at the grain we
--           expect, and how consistently companies use the XBRL tags we need.
-- Run     : paste into the BigQuery console (it shows bytes processed), or
--           bq query --use_legacy_sql=false "$(cat sql/01_explore.sql)"
--           (or paste into the BigQuery console). Needs 00_load.sh.
-- Tables  : sec_fs.sub_*  one row per filing (adsh = accession number)
--           sec_fs.num_*  one row per reported number in a filing
--           The * is a wildcard table: it reads every quarter at once, and
--           _TABLE_SUFFIX tells you which quarter a row came from.
-- Sections: 1. Filings by quarter and form   2. Grain checks
--           3. Amendments and restatements   4. Annual filers by industry
--           5. The discount-retail peer set  6. Tag coverage
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. Filings by quarter and form
--    Each quarterly ZIP holds the filings *submitted* in that quarter, so a
--    calendar-year company's 10-K lands in Q1 and a retailer with a January
--    year-end lands in Q1 or Q2. Four quarters cover every annual filer once.
-- -----------------------------------------------------------------------------
SELECT
    _TABLE_SUFFIX                                   AS quarter,
    COUNT(*)                                        AS filings,
    COUNTIF(form = '10-K')                          AS form_10k,
    COUNTIF(form = '10-Q')                          AS form_10q,
    COUNTIF(form IN ('10-K/A', '10-Q/A'))           AS amendments,
    COUNTIF(form IN ('20-F', '40-F'))               AS foreign_annual,
    COUNT(DISTINCT cik)                             AS companies
FROM `sec_fs.sub_*`
GROUP BY quarter
ORDER BY quarter;


-- -----------------------------------------------------------------------------
-- 2. Grain checks
--    sub: one row per accession number (adsh), across all quarters.
--    num: one row per adsh + tag + version + ddate + qtrs + uom + segments +
--         coreg. If n_rows > n_keys we would double count when pivoting.
--         Result: 129 of 15.0M rows repeat a key, so 02 keeps exactly one
--         value per company, year and line item.
-- -----------------------------------------------------------------------------
SELECT
    COUNT(*)              AS n_rows,
    COUNT(DISTINCT adsh)  AS n_distinct_adsh
FROM `sec_fs.sub_*`;

SELECT
    COUNT(*) AS n_rows,
    COUNT(DISTINCT FORMAT('%s|%s|%s|%s|%d|%s|%s|%s',
        adsh, tag, version, ddate, qtrs, uom,
        IFNULL(segments, ''), IFNULL(coreg, '')))  AS n_keys
FROM `sec_fs.num_*`;

-- Most rows are segment or co-registrant detail (e.g. revenue by product line).
-- The pivot keeps only the consolidated, company-wide numbers.
SELECT
    COUNT(*)                                                    AS n_rows,
    COUNTIF(IFNULL(segments, '') = '' AND IFNULL(coreg, '') = '') AS consolidated_rows,
    ROUND(100 * COUNTIF(IFNULL(segments, '') = '' AND IFNULL(coreg, '') = '')
          / COUNT(*), 1)                                        AS pct_consolidated,
    COUNTIF(uom = 'USD')                                        AS usd_rows
FROM `sec_fs.num_*`;


-- -----------------------------------------------------------------------------
-- 3. Amendments and restatements
--    prevrpt = 1 means a later filing replaced this one. Companies with more
--    than one 10-K in the window are why 02 keeps only the latest per company.
-- -----------------------------------------------------------------------------
SELECT
    form,
    COUNT(*)              AS filings,
    COUNTIF(prevrpt = 1)  AS superseded
FROM `sec_fs.sub_*`
WHERE form IN ('10-K', '10-K/A')
GROUP BY form;

SELECT
    n_10k,
    COUNT(*) AS companies
FROM (
    SELECT cik, COUNT(*) AS n_10k
    FROM `sec_fs.sub_*`
    WHERE form = '10-K'
    GROUP BY cik
)
GROUP BY n_10k
ORDER BY n_10k;


-- -----------------------------------------------------------------------------
-- 4. Annual filers by industry (SIC code)
--    Peer groups are built on the 4-digit SIC code the SEC assigns. Many codes
--    hold only a handful of companies, which limits percentile ranks there.
-- -----------------------------------------------------------------------------
SELECT
    sic,
    COUNT(DISTINCT cik) AS companies_with_10k
FROM `sec_fs.sub_*`
WHERE form = '10-K' AND sic IS NOT NULL
GROUP BY sic
ORDER BY companies_with_10k DESC
LIMIT 25;

-- How many SIC codes have enough companies for a meaningful peer rank?
SELECT
    CASE
        WHEN n < 5   THEN '1. under 5'
        WHEN n < 10  THEN '2. 5-9'
        WHEN n < 25  THEN '3. 10-24'
        ELSE              '4. 25+'
    END              AS companies_per_sic,
    COUNT(*)         AS sic_codes,
    SUM(n)           AS companies
FROM (
    SELECT sic, COUNT(DISTINCT cik) AS n
    FROM `sec_fs.sub_*`
    WHERE form = '10-K' AND sic IS NOT NULL
    GROUP BY sic
)
GROUP BY companies_per_sic
ORDER BY companies_per_sic;


-- -----------------------------------------------------------------------------
-- 5. The discount-retail peer set: SIC 5331 (Retail - Variety Stores)
--    Target's SEC industry code. Foreign filers here (20-F) report under IFRS
--    and drop out in 02. Fiscal year-ends differ (fye = MMDD), which
--    matters when comparing: Target's year ends around 1 February, Costco's
--    around 1 September.
-- -----------------------------------------------------------------------------
SELECT
    cik,
    ANY_VALUE(name)                         AS company,
    ANY_VALUE(fye)                          AS fiscal_year_end_mmdd,
    STRING_AGG(DISTINCT form ORDER BY form) AS forms_filed,
    MAX(IF(form = '10-K', PARSE_DATE('%Y%m%d', period), NULL))  AS latest_10k_period,
    COUNT(*)                                AS filings_in_window
FROM `sec_fs.sub_*`
WHERE sic = 5331
GROUP BY cik
ORDER BY company;


-- -----------------------------------------------------------------------------
-- 6. Tag coverage among 10-K filings
--    XBRL lets each company choose among several valid tags for the same line
--    item. This shows why 02 uses a ranked fallback list instead of one tag.
-- -----------------------------------------------------------------------------
WITH tenk AS (
    SELECT adsh, PARSE_DATE('%Y%m%d', period) AS period_end
    FROM `sec_fs.sub_*`
    WHERE form = '10-K'
)
SELECT
    n.tag,
    COUNT(DISTINCT n.adsh)                                           AS filings_using_tag,
    ROUND(100 * COUNT(DISTINCT n.adsh) / (SELECT COUNT(*) FROM tenk), 1) AS pct_of_10k
FROM `sec_fs.num_*` n
JOIN tenk t
  ON t.adsh = n.adsh
 AND PARSE_DATE('%Y%m%d', n.ddate) = t.period_end
WHERE IFNULL(n.segments, '') = '' AND IFNULL(n.coreg, '') = ''
  AND n.tag IN (
      'Revenues',
      'RevenueFromContractWithCustomerExcludingAssessedTax',
      'SalesRevenueNet',
      'CostOfGoodsAndServicesSold', 'CostOfRevenue',
      'GrossProfit', 'OperatingIncomeLoss', 'NetIncomeLoss',
      'Assets', 'Liabilities', 'LiabilitiesAndStockholdersEquity',
      'StockholdersEquity', 'AssetsCurrent', 'LiabilitiesCurrent',
      'AccountsReceivableNetCurrent', 'InventoryNet',
      'NetCashProvidedByUsedInOperatingActivities',
      'PaymentsToAcquirePropertyPlantAndEquipment')
GROUP BY n.tag
ORDER BY filings_using_tag DESC;
