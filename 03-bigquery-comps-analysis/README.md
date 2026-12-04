# Comparable-Company Analysis: Target vs. Discount Retail Peers (Google BigQuery)

> **Headline:** Target sits at almost exactly the peer median on margins, asset turnover and inventory days, but it is the only one of 9 U.S. discount retailers whose sales shrank (-1.7% vs. a +7.2% peer median, about $9.5B of missed revenue), and its above-median return on equity comes from the group's heaviest balance sheet rather than from better operations.

## Business question
How does a company stack up against its industry peers on profitability, liquidity, and leverage? Here the company is **Target**, and the peers are the other U.S. companies the SEC files under the same industry code, **SIC 5331 (Retail - Variety Stores)**: Walmart, Costco, Dollar General, Dollar Tree, BJ's, Five Below, Ollie's and PriceSmart.

## Data
**SEC Financial Statement Data Sets**: the numbers from every 10-K and 10-Q, extracted from the companies' XBRL filings and published by the SEC each quarter.
https://www.sec.gov/data-research/sec-markets-data/financial-statement-data-sets

This project uses four quarters: **2025q4, 2026q1, 2026q2, 2026q3** (filings submitted Oct 2025 to Sep 2026), which cover every annual filer's latest 10-K. Each ZIP contains:
- `sub.txt`: one row per filing (company, CIK, SIC code, form, period). 26,703 filings in total
- `num.txt`: one row per reported number (tag, date, value). 15.0M rows, 2.75 GB
- `tag.txt`: tag definitions

## Approach
| Script | Step |
|---|---|
| `sql/00_load.sh` | Unzips the quarters and loads `sub`, `num` and `tag` into BigQuery with the `bq` CLI, one table per quarter (`num_2026q1`, ...) |
| `sql/01_explore.sql` | Filings by quarter and form, grain checks, amendments, companies per SIC code, the 5331 peer set, how often each XBRL tag is used |
| `sql/02_pivot_statements.sql` | Keeps each company's latest original 10-K, maps several XBRL tags to each line item with a priority order, and `PIVOT`s them into one statement row per company per fiscal year |
| `sql/03_ratios.sql` | Revenue growth, gross/operating/net/free-cash-flow margin, ROE, ROA, asset turnover, current ratio, liabilities/equity, DSO, inventory days |
| `sql/04_peer_rank.sql` | `PERCENT_RANK` within SIC code, Target's scorecard, dollar size of each gap, DuPont breakdown of ROE, retail industry context |
| `scripts/make_charts.py` | The three charts below, read straight from the BigQuery tables |

Skills: BigQuery wildcard tables (`sec_fs.num_*` with `_TABLE_SUFFIX`), `PIVOT` / `UNPIVOT`, `QUALIFY`, window functions (`PERCENT_RANK`, `PERCENTILE_CONT`, `ROW_NUMBER`, named `WINDOW`), `SAFE_DIVIDE`, `APPROX_QUANTILES`, scripting with `DECLARE`, an array of structs as an inline lookup table.

### Handling messy XBRL data
- **Same line item, different tags.** Only 31% of 10-Ks use the `Revenues` tag; 41% use `RevenueFromContractWithCustomerExcludingAssessedTax`. `02` ranks the candidate tags for each line item and keeps the best one a company reports.
- **Missing totals.** 11% of filers never tag total liabilities, so `02` derives it from the balance sheet identity (liabilities and equity minus total equity). Gross profit is derived as revenue minus cost of sales when it isn't tagged, which is the norm for retailers.
- **Segments and duplicates.** 60% of `num` rows are segment or subsidiary detail and are filtered out; 129 rows are repeats of the same fact and are de-duplicated.
- **Comparable years.** Current and prior year come from the same 10-K, so restated prior-year figures (for example Dollar Tree after it sold Family Dollar) are used, not the numbers originally reported.
- **Noise.** Companies under $50M revenue are excluded (shells, SPACs, funds), leaving 2,798 companies with ratios. ROE is left blank when equity is negative.

### Cost
The BigQuery sandbox gives 1 TB of queries and 10 GB of storage free each month. BigQuery bills by the columns a query reads (with a 10 MB minimum per table per query). Measured from `INFORMATION_SCHEMA.JOBS_BY_USER` after running each script:

| Script | Processed | Billed | Why |
|---|---|---|---|
| `01_explore.sql` | 4.87 GB | 4.94 GB | Grain and tag checks scan most `num` columns, more than once |
| `02_pivot_statements.sql` | 2.34 GB | 2.39 GB | One pass over 9 of the 10 `num` columns (skips `footnote`); writes a 10,773-row table |
| `03_ratios.sql` | < 0.01 GB | 0.04 GB | Reads only the small `fin_annual` table |
| `04_peer_rank.sql` | 0.01 GB | 0.08 GB | Reads only `ratios` and `peer_ranks` |
| **Total** | **7.2 GB** | **7.45 GB** | **0.7% of the free monthly tier** |

Pivoting once into a small table, then running every analysis on that table, is what keeps the cost down: the ratio and ranking scripts cost about 1% of what they would if each re-scanned `num` (~2.4 GB a time).

## Key findings
All figures are from each company's latest 10-K: fiscal years ending January 2026 for Target, Walmart, Dollar General, Dollar Tree, BJ's, Five Below and Ollie's, and August 2025 for Costco and PriceSmart. Percentiles rank Target among the 9 peers.

**1. Target is the median discount retailer on margins and efficiency.** Target ranks 5th of 9, exactly the median, on gross margin (27.9%), operating margin (4.9%), net margin (3.5%), asset turnover (1.8x) and inventory days (61). Its operating margin is above Walmart's (4.2%) and Costco's (3.8%); the peers ahead of it are the higher-margin dollar and closeout stores.

![Target peer scorecard](images/target_peer_scorecard.png)

**2. Target is the only peer whose sales shrank.** Revenue fell 1.7% to $104.8B while the peer median grew 7.2% and Walmart, the closest comparable, grew 4.7%. At the peer median growth rate, Target would have booked about $9.5B more revenue this year.

![Revenue growth vs. operating margin](images/growth_vs_margin.png)

**3. Target's return on equity comes from leverage.** Target's ROE (24.0%) is above the peer median (23.0%), but its return on assets (6.3%) is second-lowest of the 9. The difference is the balance sheet: Target has the highest liabilities-to-equity ratio in the group (2.68 vs. a 1.79 median) and a current ratio below 1 (0.94). A DuPont breakdown shows Walmart (2.6x) and Costco (3.7x) earn similar or higher ROE by turning their assets over much faster than Target (1.8x).

![DuPont breakdown of ROE](images/dupont_roe_breakdown.png)

**4. Target holds inventory longer than the big-box peers.** Target carries 61 days of inventory vs. 39 at Walmart, 32 at BJ's and 28 at Costco. The dollar and closeout stores hold more (76 to 139 days), but they sell a different mix.

**5. Discount retail is one of the better corners of retail.** Among the 13 retail SIC codes with 5+ companies, variety stores have the third-highest median operating margin (4.9%) and ROE (23%), and the second-highest median growth (7.2%).

## Recommendations
1. **Treat growth as the problem to solve, not margins.** Target's margins are already at the peer median and above Walmart's and Costco's. Closing half of the growth gap to the peer median is worth about $4.8B a year in revenue, far more than the $0.15B a year Target would gain by lifting its free-cash-flow margin to the median.
2. **Use inventory to fund the turnaround.** Bringing inventory days from 61 to 50, the midpoint between Target and Walmart, would free up roughly $2.3B of cash (11 days of $75.5B cost of sales) for stores, pricing or paying down liabilities.
3. **Benchmark against Walmart and Costco separately.** SIC 5331 mixes three business models: big-box general merchandise, warehouse clubs and dollar stores. Ranking Target against all of them is a fair first screen, but the DuPont view shows the model shapes the ratios, so an analyst should present a big-box-only peer set alongside it.
4. **Watch leverage before adding more.** With the group's highest liabilities-to-equity ratio, Target has less room than its peers to fund growth with debt or to keep buying back stock.

_Limits: XBRL tags are chosen by each filer, so line items can differ in scope (for example, revenue can include membership fees or credit-card income that has no cost of sales). Costco and PriceSmart's latest 10-Ks end five months earlier than the others'. Nine peers make percentile ranks coarse: each step is 12.5 points. Total liabilities include lease liabilities, so liabilities-to-equity is broader than a debt-to-equity ratio._

## How to reproduce
1. Create a Google Cloud project, turn on the **BigQuery sandbox** (free, no card) and install the Google Cloud CLI: `brew install --cask google-cloud-sdk`
2. Sign in and pick the project: `gcloud auth login`, then `gcloud config set project YOUR_PROJECT_ID`
3. Download the four quarterly ZIPs (2025q4 to 2026q3) from the SEC link above into `data/raw/`
4. From this folder run: `bash sql/00_load.sh` (creates dataset `sec_fs` and loads 12 tables; sandbox tables expire after 60 days)
5. Run each numbered script in order in the BigQuery console, or with `bq query --use_legacy_sql=false "$(cat sql/01_explore.sql)"`. Later scripts use tables created by earlier ones
6. To benchmark a different company, change `focal_cik` at the top of `04_peer_rank.sql` (Walmart = 104169, Costco = 909832)
7. Optional, to rebuild the charts: `pip install google-cloud-bigquery db-dtypes pandas matplotlib`, `gcloud auth application-default login`, then `python scripts/make_charts.py bigquery YOUR_PROJECT_ID images`
