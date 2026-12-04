# 02_eda.R
# Seasonality, growth, day-of-week and weather patterns in daily Citi Bike trips.
# Run from the project folder after 01_clean.R:   Rscript R/02_eda.R
# Prints summary tables and saves images/monthly_trips_by_year.png

suppressPackageStartupMessages({
  library(tidyverse)
  library(lubridate)
})
source("R/theme.R")

daily <- read_csv("data/processed/daily.csv", show_col_types = FALSE) |>
  mutate(weekday = factor(weekday, levels = c("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")),
         year = year(date), month = month(date, label = TRUE))

pct <- scales::label_percent(accuracy = 0.1)

# ---- 1. Size and mix ----------------------------------------------------------------------
cat("\n== Trips per year (2026 = Jan-Oct) ==\n")
daily |>
  group_by(year) |>
  summarise(days = n(), per_day = round(mean(trips)), trips = sum(trips),
            member_share = sum(member_trips) / sum(trips), ebike_share = sum(ebike_trips) / sum(trips)) |>
  mutate(across(c(member_share, ebike_share), pct)) |>
  print()

# ---- 2. Seasonality and growth: same months, year over year -------------------------------
monthly <- daily |>
  group_by(year, month) |>
  summarise(trips = sum(trips), tavg_f = mean(tavg_f), snow_in = sum(snow_in), .groups = "drop")

cat("\n== Monthly trips and year-over-year change ==\n")
monthly |>
  select(year, month, trips) |>
  pivot_wider(names_from = year, values_from = trips) |>
  mutate(chg_2025 = pct(`2025` / `2024` - 1), chg_2026 = pct(`2026` / `2025` - 1)) |>
  print(n = 12)

ytd <- daily |> filter(month(date) <= 10) |> group_by(year) |> summarise(trips = sum(trips))
cat("\nJan-Oct trips: ", paste(ytd$year, format(ytd$trips, big.mark = ","), collapse = " | "), "\n")
q1 <- daily |> filter(month(date) <= 3) |> group_by(year) |>
  summarise(trips = sum(trips), tavg_f = mean(tavg_f), snow_in = sum(snow_in), snow_cover_days = sum(snow_depth_in >= 1))
cat("\n== January-March: trips vs. winter weather ==\n"); print(q1)
aprsep <- daily |> filter(between(month(date), 4, 10)) |> group_by(year) |> summarise(trips = sum(trips))
cat("Apr-Oct 2026 vs 2025: ", pct(aprsep$trips[3] / aprsep$trips[2] - 1), "\n")

# ---- 3. Day of week -----------------------------------------------------------------------
cat("\n== Average trips by weekday (non-holidays) ==\n")
daily |>
  filter(!is_holiday) |>
  group_by(weekday) |>
  summarise(avg_trips = round(mean(trips)), member_share = pct(sum(member_trips) / sum(trips)),
            casual_share = pct(sum(casual_trips) / sum(trips))) |>
  print()

# ---- 4. Weather, raw view (03_model.R controls for season and weekday) -----------------------
cat("\n== Average weekday trips, May-Sep, by rainfall ==\n")
daily |>
  filter(between(month(date), 5, 9), day_type == "Weekday") |>
  mutate(rain = cut(precip_in, c(-Inf, 0, 0.1, 0.5, Inf),
                    labels = c("Dry", "Trace-0.1 in", "0.1-0.5 in", "Over 0.5 in"))) |>
  group_by(rain) |>
  summarise(days = n(), avg_trips = round(mean(trips))) |>
  mutate(vs_dry = pct(avg_trips / first(avg_trips) - 1)) |>
  print()

cat("\n== Average trips by daily mean temperature (non-holidays) ==\n")
daily |>
  filter(!is_holiday) |>
  mutate(temp = cut(tavg_f, seq(0, 100, 10))) |>
  group_by(temp) |>
  summarise(days = n(), avg_trips = round(mean(trips))) |>
  print()

cat("\n== Lowest-demand days ==\n")
daily |> arrange(trips) |> select(date, weekday, trips, tavg_f, precip_in, snow_in, snow_depth_in) |> head(8) |> print()

# ---- Chart: monthly trips by year ---------------------------------------------------------
lab <- monthly |> group_by(year) |> slice_max(month, n = 1)
p <- ggplot(monthly, aes(month, trips, color = factor(year), group = year)) +
  geom_line(linewidth = 1.1) +
  geom_point(size = 2, data = lab) +
  geom_text(aes(label = year), data = lab, hjust = -0.35, size = 3.6, fontface = "bold", show.legend = FALSE) +
  annotate("text", x = 2, y = 0.75e6, label = "Jan-Mar 2026: 36 in. of snow\n(3.6x 2025); system shut Feb 23",
           size = 3.2, color = ORANGE, hjust = 0) +
  scale_color_manual(values = c("2024" = GRAY, "2025" = LIGHTBLUE, "2026" = ORANGE), guide = "none") +
  scale_y_continuous(labels = millions, limits = c(0, NA), expand = expansion(mult = c(0, 0.05))) +
  scale_x_discrete(expand = expansion(add = c(0.4, 1))) +
  labs(title = "A snowy winter cost 2026 its first quarter; April to October grew 4%",
       subtitle = "Citi Bike trips per month, New York City",
       x = NULL, y = "Trips per month",
       caption = "Source: Citi Bike System Data (trips under 1 minute or over 24 hours removed). 2026 runs through October.") +
  theme_portfolio() +
  theme(panel.grid.major.x = element_blank())
save_chart(p, "monthly_trips_by_year.png")
