# FP&A Dashboard: Budget vs. Actual (Power BI)

## Business question
How is the company performing against budget, and what's driving the variances?

## Data
**AdventureWorks DW**, Microsoft's sample data warehouse. Key tables:
- `FactFinance`: amounts by account, scenario (**Actual / Budget / Forecast**), department, date
- `DimAccount` (chart of accounts hierarchy), `DimScenario`, `DimDepartmentGroup`, `DimDate`
- `FactInternetSales`, `FactResellerSales`, `DimProduct`, `DimSalesTerritory` (sales page)

Download: Microsoft `sql-server-samples` GitHub repo → Releases → AdventureWorks (DW `.bak` file)
https://github.com/microsoft/sql-server-samples/releases

## ⚠️ Mac setup
Power BI Desktop is **Windows-only**. Options:
1. UTPB virtual lab / virtual desktop (ask IT, it may be free)
2. Parallels + Windows 11
3. Library or campus Windows PC

On Windows: install SQL Server Express (free), restore the DW `.bak`, connect Power BI to it.

## Approach
- Star schema: facts → Account, Scenario, Department, Date, Product, Territory
- DAX measures: Actual, Budget, Variance $, Variance %, YTD, YoY, Rolling 12M, Gross / Operating margin
- Pages: (1) Executive summary KPIs, (2) P&L matrix with account hierarchy, (3) Variance waterfall, (4) Sales by region/product
- Bonus: row-level security by region

## Key findings
_TBD_

## Recommendations
_TBD_

## Deliverables
- `fpa-dashboard.pbix`
- `images/`: page screenshots or GIF
- One-page executive summary (PDF)
