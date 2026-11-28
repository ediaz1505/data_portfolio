# Comparable-Company Analysis (Google BigQuery)

## Business question
How does a company stack up against its industry peers on profitability, liquidity, and leverage?

## Data
**SEC Financial Statement Data Sets**: quarterly ZIPs of XBRL data from all 10-K/10-Q filings.
Search "SEC Financial Statement Data Sets" on sec.gov. Each ZIP has:
- `sub.txt`: one row per filing (company, CIK, SIC code, form, period)
- `num.txt`: numeric values (tag, date, value)
- `tag.txt`: tag definitions

Load 4–8 quarters into your own BigQuery dataset (fits the free sandbox).

## Setup
1. Create a Google Cloud project and turn on the **BigQuery sandbox** (free, no card)
2. Create dataset `sec_fs`
3. Upload `sub.txt` / `num.txt` as tables (tab-delimited). Large files go through a Cloud Storage bucket first

## Approach
| Script | Step |
|---|---|
| `sql/01_explore.sql` | Filings by form, SIC code, period |
| `sql/02_pivot_statements.sql` | Pivot tags (Revenues, NetIncomeLoss, Assets, Liabilities, StockholdersEquity, AssetsCurrent, LiabilitiesCurrent, AccountsReceivableNetCurrent…) into wide statement rows |
| `sql/03_ratios.sql` | Revenue growth, margins, ROE/ROA, current ratio, debt/equity, DSO |
| `sql/04_peer_rank.sql` | Percentile rank within SIC code (`PERCENT_RANK`) |

Visualize in **Looker Studio** (free, connects to BigQuery directly).

Note bytes processed per query in the README; it shows cost awareness.

## Key findings
_TBD_

## Recommendations
_TBD_
