# Builds the three README charts from the views created by sql/01–05.
# Run from this folder after the SQL scripts:  python scripts/make_charts.py olist.duckdb images
# Needs: pip install duckdb pandas matplotlib
import duckdb, sys, numpy as np, matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.colors import LinearSegmentedColormap
con = duckdb.connect(sys.argv[1], read_only=True); out = sys.argv[2]
TXT, TXT2, GRID = "#191919", "#666666", "#e6e6e6"
BLUE, ORANGE = "#257de0", "#f47230"
plt.rcParams.update({"font.family":"DejaVu Sans","font.size":11,"text.color":TXT,"axes.labelcolor":TXT2,
  "xtick.color":TXT2,"ytick.color":TXT2,"axes.edgecolor":GRID,"figure.dpi":150})
def clean(ax):
    for s in ["top","right","left"]: ax.spines[s].set_visible(False)
    ax.tick_params(length=0)

# 1. cohort heatmap
df = con.execute("""
WITH m AS (SELECT cohort_month, MAX(cohort_size) cs,
   date_diff('month', cohort_month,(SELECT MAX(purchase_month) FROM v_orders)) mod
   FROM v_cohort_retention GROUP BY 1)
SELECT strftime(m.cohort_month,'%Y-%m') c, m.cs, n.k,
  CASE WHEN m.mod>=n.k THEN COALESCE(r.retention_pct,0) END pct
FROM m CROSS JOIN range(1,7) n(k)
LEFT JOIN v_cohort_retention r ON r.cohort_month=m.cohort_month AND r.month_number=n.k
WHERE m.cs>=100 AND m.cohort_month>='2017-01-01' ORDER BY 1,3""").fetchdf()
piv = df.pivot(index="c", columns="k", values="pct")
sizes = df.groupby("c")["cs"].first()
cmap = LinearSegmentedColormap.from_list("b", ["#f4f9ff","#cce3fd","#84b9f3","#338ced","#1b64be","#0e3d7e"])
cmap.set_bad("#ffffff")
fig, ax = plt.subplots(figsize=(8,7.5))
vals = piv.values.astype(float)
im = ax.imshow(np.ma.masked_invalid(vals), cmap=cmap, vmin=0, vmax=0.8, aspect="auto")
for i in range(vals.shape[0]):
    for j in range(vals.shape[1]):
        v = vals[i,j]
        if not np.isnan(v):
            ax.text(j,i,f"{v:.2f}%",ha="center",va="center",fontsize=9,color="#ffffff" if v>=0.5 else TXT)
ax.set_xticks(range(6), [f"Month {k}" for k in piv.columns])
ax.set_yticks(range(len(piv)), [f"{c}  (n={sizes[c]:,})" for c in piv.index])
ax.set_xticks(np.arange(-.5,6,1), minor=True); ax.set_yticks(np.arange(-.5,len(piv),1), minor=True)
ax.grid(which="minor", color="#ffffff", linewidth=2); ax.tick_params(which="both", length=0)
for s in ax.spines.values(): s.set_visible(False)
ax.xaxis.tick_top()
fig.suptitle("Fewer than 1 in 100 customers buy again in any later month", x=0.02, ha="left", fontsize=14, fontweight="bold")
ax.set_title("Share of each first-purchase cohort that ordered again, by months since first order", loc="left", fontsize=10, color=TXT2, pad=28)
cb = fig.colorbar(im, ax=ax, fraction=0.03, pad=0.02); cb.outline.set_visible(False); cb.ax.tick_params(length=0)
cb.ax.yaxis.set_major_formatter(matplotlib.ticker.FuncFormatter(lambda v,_: f"{v:.1f}%"))
fig.text(0.02,0.01,"Olist delivered orders, 2017-01 to 2018-08 cohorts. Blank = month not yet observed.",fontsize=8,color=TXT2)
fig.tight_layout(rect=(0,0.02,1,1)); fig.savefig(f"{out}/cohort_retention_heatmap.png", facecolor="white"); plt.close(fig)

# 2. review by delivery bucket
d = con.execute("""
SELECT CASE WHEN days_late<=-15 THEN 1 WHEN days_late<=-8 THEN 2 WHEN days_late<=-1 THEN 3 WHEN days_late=0 THEN 4
 WHEN days_late<=3 THEN 5 WHEN days_late<=7 THEN 6 WHEN days_late<=14 THEN 7 ELSE 8 END b,
 COUNT(*) n, AVG(review_score) s FROM v_delivery_reviews WHERE review_score IS NOT NULL GROUP BY 1 ORDER BY 1""").fetchdf()
labels = ["15+ days\nearly","8–14\nearly","1–7\nearly","On the\nday","1–3 days\nlate","4–7\nlate","8–14\nlate","15+ days\nlate"]
cols = [BLUE if b<=4 else ORANGE for b in d.b]
fig, ax = plt.subplots(figsize=(9,5))
bars = ax.bar(range(8), d.s, color=cols, width=0.62, edgecolor="white", linewidth=2)
for i,(s,n) in enumerate(zip(d.s,d.n)):
    ax.text(i, s+0.08, f"{s:.1f}", ha="center", fontsize=11, fontweight="bold", color=TXT)
    ax.text(i, 0.12, f"{n:,}\norders", ha="center", fontsize=7.5, color="#ffffff")
ax.set_xticks(range(8), labels, fontsize=9); ax.set_ylim(0,5.2); ax.set_yticks([0,1,2,3,4,5])
ax.set_ylabel("Average review score (1–5)"); ax.yaxis.grid(True, color=GRID); ax.set_axisbelow(True); clean(ax)
from matplotlib.patches import Patch
ax.legend(handles=[Patch(color=BLUE,label="Arrived by the promised date"),Patch(color=ORANGE,label="Arrived late")],
          frameon=False, loc="upper right", fontsize=9)
fig.suptitle("Reviews collapse once an order is more than 3 days late", x=0.02, ha="left", fontsize=14, fontweight="bold")
ax.set_title("Average review score by days between promised and actual delivery date", loc="left", fontsize=10, color=TXT2)
fig.text(0.02,0.01,"Olist delivered orders with a review (latest review per order).",fontsize=8,color=TXT2)
fig.tight_layout(rect=(0,0.03,1,1)); fig.savefig(f"{out}/review_score_by_delivery_delay.png", facecolor="white"); plt.close(fig)

# 3. freight % by basket size
f = con.execute("""
SELECT CASE WHEN items_value<50 THEN 1 WHEN items_value<100 THEN 2 WHEN items_value<200 THEN 3 WHEN items_value<500 THEN 4 ELSE 5 END b,
 COUNT(*) n, 100*SUM(freight_value)/SUM(order_revenue) p FROM v_orders GROUP BY 1 ORDER BY 1""").fetchdf()
lab = ["Under R$50","R$50–100","R$100–200","R$200–500","R$500+"]
fig, ax = plt.subplots(figsize=(9,4.6))
ax.barh(range(5), f.p, color=BLUE, height=0.6, edgecolor="white", linewidth=2)
for i,(p,n) in enumerate(zip(f.p,f.n)):
    ax.text(p+0.6, i, f"{p:.0f}%", va="center", fontsize=11, fontweight="bold")
    ax.text(p+5, i, f"({n:,} orders)", va="center", fontsize=8.5, color=TXT2)
ax.set_yticks(range(5), lab); ax.invert_yaxis(); ax.set_xlim(0,45); ax.set_xticks([])
for s in ["top","right","bottom"]: ax.spines[s].set_visible(False)
ax.tick_params(length=0); ax.set_xlabel("")
fig.suptitle("Shipping is a third of the bill on small orders", x=0.02, ha="left", fontsize=14, fontweight="bold")
ax.set_title("Freight as % of what the customer paid, by value of items in the order", loc="left", fontsize=10, color=TXT2)
fig.text(0.02,0.01,"Olist delivered orders. Revenue = item price + freight.",fontsize=8,color=TXT2)
fig.tight_layout(rect=(0,0.03,1,1)); fig.savefig(f"{out}/freight_share_by_basket_size.png", facecolor="white"); plt.close(fig)
print("ok")
