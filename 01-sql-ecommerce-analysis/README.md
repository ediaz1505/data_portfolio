# E-commerce Customers & Unit Economics (SQL)

> **Headline:** 97% of Olist customers never buy a second time, and late deliveries (6.7% of orders) cut the average review from 4.3 to 2.3 stars. The growth lever is the second purchase, not more first-time buyers.

## Business question
Which customers are worth keeping, and what is hurting repeat purchases?

## Data
**Olist Brazilian E-Commerce Public Dataset** (Kaggle): ~100K orders, 2016–2018, 9 linked tables.
https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce

The same nine CSVs are also published by Olist on GitHub (no login needed):
https://github.com/olist/work-at-olist-data/tree/master/datasets

## Approach
| Script | Analysis |
|---|---|
| `sql/00_load.sql` | Load CSVs into DuckDB |
| `sql/01_data_quality.sql` | Row counts, nulls, duplicates, date ranges; builds the clean `v_orders` / `v_order_lines` views used by later scripts |
| `sql/02_cohort_retention.sql` | Monthly cohort retention |
| `sql/03_rfm_segments.sql` | RFM segmentation with `NTILE` |
| `sql/04_unit_economics.sql` | AOV, freight as % of revenue, CLV |
| `sql/05_delivery_vs_reviews.sql` | Delivery delay vs. review score |
| `sql/06_seller_performance.sql` | Seller rankings |

Skills: multi-table joins, CTEs, window functions (`LAG`, `NTILE`, `ROW_NUMBER`, running totals), date math, views.

## Key findings
All figures are for delivered orders (96,470 orders, 93,350 customers, Sep 2016 – Aug 2018). Revenue = item price + freight, in Brazilian reais (R$).

**1. Almost nobody comes back.** Only 3.0% of customers (2,801 of 93,350) ever placed a second order. In every monthly cohort, fewer than 1% of customers buy again in any given later month, and month-1 retention averages under 0.5%. Repeat buyers are worth R$309 each vs. R$161 for one-time buyers, but they bring in only 5.6% of revenue.

![Cohort retention heatmap](images/cohort_retention_heatmap.png)

**2. Late deliveries wreck reviews.** 6.7% of orders arrived after the promised date. Those orders average 2.3 stars vs. 4.3 for on-time orders, and 62% of them get a 1–2 star review vs. 9% of on-time orders. Once an order is 4+ days late, 68–80% of reviews are 1–2 stars.

![Review score by delivery delay](images/review_score_by_delivery_delay.png)

**3. Lateness is a Northeast problem.** Alagoas (21%), Maranhão (17%) and Sergipe (15%) have the highest late rates, vs. 4.5% in São Paulo, which takes 42% of orders.

**4. Shipping eats small orders.** Freight is 33% of what customers pay on orders under R$50, vs. 6% on orders over R$500. By category, electronics (23%) and office furniture (20%) carry the heaviest freight share.

![Freight share by basket size](images/freight_share_by_basket_size.png)

**5. Revenue is concentrated.** The top 10% of customers bring in 38% of revenue, and 18% of sellers (533 of 2,970) account for 80% of seller sales.

**6. A bad first order doesn't clearly reduce repeat buying.** Customers whose first order was late *and* rated 1–2 stars returned at 2.3%, vs. 3.0% for on-time orders rated 4–5 stars, but customers with an on-time order rated 1–2 stars returned at 3.1%. With so few repeat buyers overall, the data can't separate the effect of a bad experience from noise.

## Recommendations
1. **Go after the second purchase.** Target the 14,409 "New high spenders" (recent, one order, top-40% spend) with a time-limited second-order offer, timed before the median 75-day gap between first and second orders.
2. **Fix Northeast delivery.** Review carriers serving AL, MA, SE and nearby states, and pad delivery estimates there so promises are met. Arriving early costs nothing in reviews; arriving late costs about 2 stars.
3. **Test a free-shipping threshold** (for example around R$100) to push small baskets up, where freight is 20–33% of the bill.
4. **Put high-volume, low-rated sellers on improvement plans.** `06_seller_performance.sql` lists sellers with 50+ orders in the worst 10% for late rate or 1–2 star share; the largest of them has 973 orders and a 3.5 average review.

_Limits: Olist publishes no costs, so CLV here is revenue, not profit. The data covers about two years, so long-run retention can't be measured._

## How to reproduce
1. Install DuckDB: `brew install duckdb`
2. Download the dataset (Kaggle or the GitHub link above) and put the 9 CSVs in `data/raw/`
3. From this folder run: `duckdb olist.duckdb < sql/00_load.sql`
4. Run each numbered script in order (later scripts use views created by earlier ones): `duckdb olist.duckdb < sql/01_data_quality.sql`
5. Optional, to rebuild the charts: `pip install duckdb pandas matplotlib`, then `python scripts/make_charts.py olist.duckdb images`
