# Builds the three README charts from the tables created by sql/02-04.
# Run from this folder after the SQL scripts:
#   python scripts/make_charts.py bigquery YOUR_PROJECT_ID images
# Needs: pip install google-cloud-bigquery db-dtypes pandas matplotlib
#        and gcloud auth application-default login
# (Also accepts a local DuckDB copy of the same tables:  python scripts/make_charts.py duckdb sec.duckdb images)
import sys, matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.ticker import FuncFormatter

backend, target, out = sys.argv[1], sys.argv[2], sys.argv[3]
if backend == "bigquery":
    from google.cloud import bigquery
    client = bigquery.Client(project=target)
    q = lambda sql: client.query(sql).to_dataframe()
else:
    import duckdb
    con = duckdb.connect(target, read_only=True)
    q = lambda sql: con.execute(sql).fetchdf()

FOCAL_CIK, SIC = 27419, 5331
TXT, TXT2, GRID = "#191919", "#666666", "#e6e6e6"
BLUE, ORANGE, GRAY = "#257de0", "#f47230", "#b8b8b8"
plt.rcParams.update({"font.family": "DejaVu Sans", "font.size": 11, "text.color": TXT, "axes.labelcolor": TXT2,
                     "xtick.color": TXT2, "ytick.color": TXT2, "axes.edgecolor": GRID, "figure.dpi": 150})
SHORT = {"WALMART INC.": "Walmart", "COSTCO WHOLESALE CORP /NEW": "Costco", "TARGET CORP": "Target",
         "DOLLAR GENERAL CORP": "Dollar General", "BJ'S WHOLESALE CLUB HOLDINGS, INC.": "BJ's",
         "DOLLAR TREE, INC.": "Dollar Tree", "PRICESMART INC": "PriceSmart", "FIVE BELOW, INC": "Five Below",
         "OLLIE'S BARGAIN OUTLET HOLDINGS, INC.": "Ollie's"}
def clean(ax):
    for s in ["top", "right", "left"]: ax.spines[s].set_visible(False)
    ax.tick_params(length=0)

# 1. Target's percentile scorecard
LABELS = {"revenue_growth": "Revenue growth", "gross_margin": "Gross margin", "operating_margin": "Operating margin",
          "net_margin": "Net margin", "fcf_margin": "Free-cash-flow margin", "roe": "Return on equity",
          "roa": "Return on assets", "asset_turnover": "Asset turnover", "current_ratio": "Current ratio",
          "liabilities_to_equity": "Low leverage (liabilities / equity)", "dio_days": "Fast inventory (days on hand)"}
d = q(f"SELECT metric, metric_group, score, value, peer_median FROM sec_fs.peer_ranks "
      f"WHERE cik = {FOCAL_CIK} AND score IS NOT NULL ORDER BY metric_group DESC, score")
d = d[d.metric.isin(LABELS)].reset_index(drop=True)
fig, ax = plt.subplots(figsize=(9, 6))
y = range(len(d))
ax.hlines(y, 0, 100, color=GRID, linewidth=1, zorder=1)
cols = [BLUE if s > 0.5 else ORANGE if s < 0.5 else TXT2 for s in d.score]
ax.scatter(100 * d.score, y, s=110, color=cols, zorder=3, edgecolor="white", linewidth=2)
ax.axvline(50, color=TXT2, linewidth=1, linestyle=(0, (3, 3)), zorder=2)
ax.text(50, len(d) - 0.35, "peer median", ha="center", fontsize=9, color=TXT2)
ax.set_yticks(list(y), [LABELS[m] for m in d.metric])
ax.set_xlim(-5, 105); ax.set_ylim(-0.7, len(d) - 0.1)
ax.set_xticks([0, 25, 50, 75, 100], ["Worst", "25th", "50th", "75th", "Best"])
clean(ax); ax.spines["bottom"].set_visible(False)
fig.suptitle("Target is a median discount retailer, except for growth and leverage", x=0.02, ha="left",
             fontsize=14, fontweight="bold")
ax.set_title("Target's percentile among 9 U.S. variety-store peers (SIC 5331), latest 10-K", loc="left",
             fontsize=10, color=TXT2, pad=12)
fig.text(0.02, 0.01, "Source: SEC Financial Statement Data Sets, 10-Ks filed Oct 2025 - Sep 2026. Percentile = PERCENT_RANK "
         "within SIC code,\nflipped for leverage and inventory days so right is always better. Gray = exactly the median.",
         fontsize=7.5, color=TXT2)
fig.tight_layout(rect=(0, 0.05, 1, 1)); fig.savefig(f"{out}/target_peer_scorecard.png", facecolor="white"); plt.close(fig)

# 2. Growth vs. operating margin, bubble = revenue
d = q(f"SELECT cik, company, revenue, revenue_growth, operating_margin FROM sec_fs.ratios WHERE sic = {SIC}")
d["name"] = d.company.map(SHORT).fillna(d.company)
fig, ax = plt.subplots(figsize=(9, 6))
sizes = 40 + 2400 * (d.revenue / d.revenue.max()) ** 0.5
focal = d.cik == FOCAL_CIK
ax.scatter(100 * d.revenue_growth[~focal], 100 * d.operating_margin[~focal], s=sizes[~focal], color=GRAY,
           alpha=0.75, edgecolor="white", linewidth=2, zorder=3)
ax.scatter(100 * d.revenue_growth[focal], 100 * d.operating_margin[focal], s=sizes[focal], color=BLUE,
           edgecolor="white", linewidth=2, zorder=4)
offs = {"Walmart": (-34, 14), "Costco": (30, -6), "Target": (0, 26), "BJ's": (0, -22), "PriceSmart": (0, 14),
        "Dollar General": (0, 18), "Dollar Tree": (0, 16), "Five Below": (0, 12), "Ollie's": (0, 12)}
for _, r in d.iterrows():
    dx, dy = offs.get(r["name"], (0, 12))
    ax.annotate(r["name"], (100 * r.revenue_growth, 100 * r.operating_margin), xytext=(dx, dy),
                textcoords="offset points", ha="center" if dx == 0 else ("left" if dx > 0 else "right"), va="center", fontsize=9.5,
                color=TXT, fontweight="bold" if r.cik == FOCAL_CIK else "normal")
ax.axvline(0, color=TXT2, linewidth=1)
ax.xaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:.0f}%"))
ax.yaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:.0f}%"))
ax.set_xlabel("Revenue growth, latest fiscal year"); ax.set_ylabel("Operating margin")
ax.grid(color=GRID, linewidth=0.8); ax.set_axisbelow(True); clean(ax)
ax.set_xlim(-5, 26); ax.set_ylim(2, 13)
fig.suptitle("Target is the only peer whose sales shrank", x=0.02, ha="left", fontsize=14, fontweight="bold")
ax.set_title("U.S. variety-store peers (SIC 5331). Bubble area = annual revenue", loc="left", fontsize=10,
             color=TXT2, pad=12)
fig.text(0.02, 0.01, "Source: SEC Financial Statement Data Sets. Costco and PriceSmart fiscal years end Aug 2025; "
         "all others Jan 2026.", fontsize=7.5, color=TXT2)
fig.tight_layout(rect=(0, 0.03, 1, 1)); fig.savefig(f"{out}/growth_vs_margin.png", facecolor="white"); plt.close(fig)

# 3. DuPont small multiples: ROE = net margin x asset turnover x equity multiplier
d = q(f"SELECT cik, company, roe, net_margin, asset_turnover, roe / roa AS equity_multiplier "
      f"FROM sec_fs.ratios WHERE sic = {SIC}")
d["name"] = d.company.map(SHORT).fillna(d.company)
d = d.sort_values("roe").reset_index(drop=True)
panels = [("roe", "Return on equity", lambda v: f"{100*v:.0f}%"),
          ("net_margin", "Net margin", lambda v: f"{100*v:.1f}%"),
          ("asset_turnover", "× Asset turnover", lambda v: f"{v:.1f}x"),
          ("equity_multiplier", "× Equity multiplier", lambda v: f"{v:.1f}x")]
fig, axes = plt.subplots(1, 4, figsize=(12, 5.2), sharey=True)
for ax, (col, title, fmt) in zip(axes, panels):
    cols = [BLUE if c == FOCAL_CIK else GRAY for c in d.cik]
    ax.barh(range(len(d)), d[col], color=cols, height=0.62, edgecolor="white", linewidth=2)
    for i, v in enumerate(d[col]):
        ax.text(v, i, " " + fmt(v), va="center", fontsize=8.5, color=TXT)
    ax.set_title(title, loc="left", fontsize=11, fontweight="bold")
    ax.set_xlim(0, d[col].max() * 1.35); ax.set_xticks([]); clean(ax); ax.spines["bottom"].set_visible(False)
axes[0].set_yticks(range(len(d)), d.name)
fig.suptitle("Walmart and Costco earn their returns with asset speed; Target leans on leverage", x=0.01, ha="left",
             fontsize=14, fontweight="bold")
fig.text(0.01, 0.885, "DuPont breakdown: ROE = net margin × asset turnover × equity multiplier (average assets / average equity)",
         fontsize=10, color=TXT2)
fig.text(0.01, 0.01, "Source: SEC Financial Statement Data Sets, latest 10-K. Sorted by return on equity.",
         fontsize=7.5, color=TXT2)
fig.tight_layout(rect=(0, 0.03, 1, 0.88)); fig.savefig(f"{out}/dupont_roe_breakdown.png", facecolor="white"); plt.close(fig)
print("charts written to", out)
