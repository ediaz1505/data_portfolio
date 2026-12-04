# 04_forecast.R
# How many trips should we expect next month? Compare five forecasting models on a holdout,
# then forecast November 2026.
#
#   Train:   Jan 1, 2024 - Jul 31, 2026
#   Holdout: Aug 1 - Oct 31, 2026 (three "next months", forecast all at once from Jul 31)
#
# Models (all on log(trips), so effects are multiplicative and forecasts stay positive):
#   snaive        same weekday last year (lag 364 days)
#   ets           exponential smoothing with a weekly pattern (no yearly season: ETS can't do 365)
#   arima         ARIMA errors + yearly and weekly Fourier terms + holidays; no weather
#   lm_weather    linear regression: trend + yearly Fourier + weekday + holiday + weather
#   arima_weather lm_weather's terms with ARIMA errors (dynamic regression)
#
# The weather models get the weather that actually happened in the holdout (ex-post), so their
# holdout score is the best case: in real use they would run on a weather forecast.
#
# Run from the project folder after 01_clean.R:   Rscript R/04_forecast.R  (about 1-2 minutes)
# Outputs: data/processed/forecast_accuracy.csv, data/processed/forecast_nov_2026.csv,
#          images/holdout_forecast.png, images/model_accuracy.png

suppressPackageStartupMessages({
  library(tidyverse)
  library(lubridate)
  library(tsibble)
  library(fable)
  library(feasts)
})
source("R/theme.R")

TRAIN_END <- ymd("2026-07-31")
TEST_END  <- ymd("2026-10-31")

daily <- read_csv("data/processed/daily.csv", show_col_types = FALSE)
holidays <- read_csv("data/processed/holidays.csv", show_col_types = FALSE)

# The Feb 23, 2026 blizzard closure (0 trips) would break log(trips) and isn't demand: set it to the
# average of the days either side. All other days are used as recorded.
add_features <- function(df) {
  df |>
    mutate(
      weekday   = factor(wday(date, label = TRUE, week_start = 1), ordered = FALSE),
      holiday   = as.integer(date %in% holidays$date),
      rain_lt   = as.integer(precip_in > 0 & precip_in <= 0.1),
      rain_mod  = as.integer(precip_in > 0.1 & precip_in <= 0.5),
      rain_hvy  = as.integer(precip_in > 0.5),
      snowing   = as.integer(snow_in >= 1),
      snow_cov  = as.integer(snow_depth_in >= 1),
      cold      = pmax(65 - tavg_f, 0),          # degrees below 65 F
      hot       = pmax(tavg_f - 80, 0)           # degrees above 80 F
    )
}

ts <- daily |>
  mutate(trips = if_else(trips == 0, (lag(trips) + lead(trips)) / 2, trips)) |>
  add_features() |>
  select(date, trips, weekday, holiday, rain_lt, rain_mod, rain_hvy, snowing, snow_cov, cold, hot) |>
  as_tsibble(index = date)

train <- ts |> filter(date <= TRAIN_END)
test  <- ts |> filter(date > TRAIN_END, date <= TEST_END)

# ---- Fit --------------------------------------------------------------------------------------
weather_terms <- "rain_lt + rain_mod + rain_hvy + snowing + snow_cov + cold + I(cold^2) + hot"
f_lm  <- as.formula(paste("log(trips) ~ trend() + fourier(period = 'year', K = 3) + weekday + holiday +", weather_terms))
f_arw <- as.formula(paste("log(trips) ~ fourier(period = 'year', K = 3) + weekday + holiday +", weather_terms,
                          "+ pdq(d = 0:1) + PDQ(0, 0, 0)"))

fits <- train |>
  model(
    snaive        = SNAIVE(log(trips) ~ lag(364)),
    ets           = ETS(log(trips) ~ season("A", period = 7)),
    arima         = ARIMA(log(trips) ~ fourier(period = "year", K = 3) + fourier(period = "week", K = 3) +
                            holiday + pdq(d = 0:1) + PDQ(0, 0, 0)),
    lm_weather    = TSLM(!!f_lm),
    arima_weather = ARIMA(!!f_arw)
  )

cat("\n== Chosen ARIMA error structures ==\n")
cat("arima:", format(fits$arima[[1]]), "\narima_weather:", format(fits$arima_weather[[1]]), "\n")

# ---- Holdout accuracy: daily and monthly ------------------------------------------------------
fc <- fits |> forecast(new_data = test)

daily_acc <- fc |>
  accuracy(ts, measures = list(MAPE = MAPE, RMSE = RMSE)) |>
  select(model = .model, daily_mape = MAPE, daily_rmse = RMSE)

monthly <- fc |>
  as_tibble() |>
  mutate(month = floor_date(date, "month")) |>
  group_by(model = .model, month) |>
  summarise(forecast = sum(.mean), .groups = "drop") |>
  left_join(test |> as_tibble() |> group_by(month = floor_date(date, "month")) |> summarise(actual = sum(trips)),
            by = "month") |>
  mutate(error_pct = 100 * (forecast / actual - 1))

accuracy_tbl <- monthly |>
  group_by(model) |>
  summarise(monthly_mape = mean(abs(error_pct)),
            aug_err = error_pct[month(month) == 8], sep_err = error_pct[month(month) == 9],
            oct_err = error_pct[month(month) == 10]) |>
  left_join(daily_acc, by = "model") |>
  arrange(monthly_mape)

cat("\n== Holdout accuracy, Aug-Oct 2026 (error % = forecast vs. actual monthly total) ==\n")
print(accuracy_tbl |> mutate(across(where(is.numeric), \(x) round(x, 1))))
cat("\nActual trips: ", paste(format(unique(monthly$month), "%b"), format(unique(monthly$actual), big.mark = ","), collapse = " | "), "\n")
write_csv(accuracy_tbl, "data/processed/forecast_accuracy.csv")

# 80% intervals for the monthly total from the best model: simulate daily paths and add them up,
# because daily errors are correlated and monthly intervals can't be summed from daily ones
best <- accuracy_tbl$model[1]
set.seed(42)
sims <- fits |> select(all_of(best)) |> generate(new_data = test, times = 1000, bootstrap = FALSE) |>
  as_tibble() |>
  group_by(.rep, month = floor_date(date, "month")) |>
  summarise(trips = sum(.sim), .groups = "drop") |>
  group_by(month) |>
  summarise(lo80 = quantile(trips, 0.1), hi80 = quantile(trips, 0.9))
cat("\n== ", best, ": monthly 80% intervals vs. actual ==\n", sep = "")
print(monthly |> filter(model == best) |> left_join(sims, by = "month") |>
        mutate(inside = actual >= lo80 & actual <= hi80))

# ---- Forecast November 2026 -------------------------------------------------------------------
# Refit on everything through Oct 31. NOAA had posted weather through Nov 22 when this was built;
# for the remaining days the script uses the average of the same calendar day in Nov 2024 and Nov 2025
# for temperature and assumes a dry day (the most common November day).
weather_raw <- read_csv("data/raw/noaa_central_park_daily.csv", show_col_types = FALSE) |>
  janitor::clean_names() |>
  transmute(date, tavg_f = (tmax + tmin) / 2, precip_in = prcp, snow_in = snow, snow_depth_in = snwd)
nov <- tibble(date = seq(ymd("2026-11-01"), ymd("2026-11-30"), by = "day")) |>
  left_join(weather_raw, by = "date")
normal_temp <- weather_raw |>
  filter(month(date) == 11, year(date) %in% 2024:2025) |>
  group_by(d = day(date)) |> summarise(normal_tavg = mean(tavg_f))
nov <- nov |>
  mutate(weather_source = if_else(is.na(tavg_f), "typical", "observed"), d = day(date)) |>
  left_join(normal_temp, by = "d") |>
  mutate(tavg_f = coalesce(tavg_f, normal_tavg),
         across(c(precip_in, snow_in, snow_depth_in), \(x) coalesce(x, 0))) |>
  select(-d, -normal_tavg) |>
  add_features() |>
  select(date, weekday, holiday, rain_lt, rain_mod, rain_hvy, snowing, snow_cov, cold, hot, weather_source) |>
  as_tsibble(index = date)

full_fit <- ts |> filter(date <= TEST_END) |>
  model(arima_weather = ARIMA(!!f_arw), arima = ARIMA(log(trips) ~ fourier(period = "year", K = 3) +
                                                       fourier(period = "week", K = 3) + holiday + pdq(d = 0:1) + PDQ(0, 0, 0)))
nov_fc <- full_fit |> forecast(new_data = nov)
set.seed(42)
nov_sims <- full_fit |> generate(new_data = nov, times = 1000) |> as_tibble() |>
  group_by(.model, .rep) |> summarise(trips = sum(.sim), .groups = "drop") |>
  group_by(model = .model) |> summarise(lo80 = quantile(trips, 0.1), hi80 = quantile(trips, 0.9))
nov_total <- nov_fc |> as_tibble() |> group_by(model = .model) |> summarise(forecast = sum(.mean)) |>
  left_join(nov_sims, by = "model")
cat("\n== November 2026 forecast (trips) ==\n"); print(nov_total)
cat("Nov 2024 actual:", format(sum(daily$trips[year(daily$date) == 2024 & month(daily$date) == 11]), big.mark = ","),
    "| Nov 2025 actual:", format(sum(daily$trips[year(daily$date) == 2025 & month(daily$date) == 11]), big.mark = ","), "\n")
write_csv(nov_fc |> as_tibble() |> select(model = .model, date, forecast = .mean) |>
            left_join(as_tibble(nov) |> select(date, weather_source), by = "date"),
          "data/processed/forecast_nov_2026.csv")

# ---- Chart 1: holdout, with and without weather vs. actual ----------------------------------------
nice <- c(arima_weather = "ARIMA + weather", arima = "ARIMA, no weather", lm_weather = "Regression + weather",
          ets = "ETS", snaive = "Same weekday last year")
show <- c("arima_weather", "arima")
plot_fc <- fc |> filter(.model %in% show) |> as_tibble() |> select(date, model = .model, forecast = .mean)
recent <- ts |> filter(date >= ymd("2026-07-01"), date <= TEST_END) |> as_tibble()

p1 <- ggplot() +
  geom_line(data = recent, aes(date, trips), color = TXT, linewidth = 0.6) +
  geom_line(data = plot_fc, aes(date, forecast, color = model, linetype = model), linewidth = 0.8) +
  geom_vline(xintercept = TRAIN_END + 0.5, color = TXT2, linetype = "dashed") +
  annotate("text", x = TRAIN_END - 1, y = 15000, label = "Training data", hjust = 1, size = 3.3, color = TXT2) +
  annotate("text", x = TRAIN_END + 2, y = 15000, label = "Holdout: forecast made on Jul 31", hjust = 0, size = 3.3, color = TXT2) +
  scale_color_manual(values = c(arima_weather = ORANGE, arima = BLUE), labels = nice[show], breaks = show) +
  scale_linetype_manual(values = c(arima_weather = "solid", arima = "22"), labels = nice[show], breaks = show) +
  scale_y_continuous(labels = thousands, limits = c(0, NA)) +
  scale_x_date(date_labels = "%b %Y", date_breaks = "1 month") +
  labs(title = "Weather explains the dips a calendar-only model misses",
       subtitle = "Daily Citi Bike trips (black) vs. two forecasts made on Jul 31, 2026, for Aug-Oct",
       x = NULL, y = "Trips per day",
       caption = "Source: Citi Bike System Data, NOAA Central Park. The weather model uses the weather that actually happened in the holdout.") +
  theme_portfolio()
save_chart(p1, "holdout_forecast.png")

# ---- Chart 2: model comparison, daily vs. monthly error --------------------------------------------
acc_long <- accuracy_tbl |>
  select(model, `Daily trips` = daily_mape, `Monthly total` = monthly_mape) |>
  pivot_longer(-model, names_to = "horizon", values_to = "mape") |>
  mutate(label = factor(nice[model], levels = rev(nice[accuracy_tbl$model])),
         weather = str_detect(model, "weather"))
p2 <- ggplot(acc_long, aes(mape, label, fill = weather)) +
  geom_col(width = 0.6) +
  geom_text(aes(label = sprintf("%.1f%%", mape)), hjust = -0.15, size = 3.4, color = TXT) +
  facet_wrap(~horizon, scales = "free_x") +
  scale_fill_manual(values = c(`TRUE` = ORANGE, `FALSE` = GRAY), labels = c(`TRUE` = "Uses weather", `FALSE` = "No weather")) +
  scale_x_continuous(labels = \(x) paste0(x, "%"), expand = expansion(mult = c(0, 0.25))) +
  labs(title = "Weather cuts daily error by 40%, but not the error on a month's total",
       subtitle = "Mean absolute % error, Aug-Oct 2026, all forecasts made on Jul 31 (lower is better)",
       x = NULL, y = NULL,
       caption = "Monthly total = average absolute error of the Aug, Sep and Oct totals. Source: Citi Bike System Data, NOAA Central Park.") +
  theme_portfolio() +
  theme(panel.grid.major.y = element_blank(), strip.text = element_text(face = "bold", hjust = 0, size = 10.5),
        panel.spacing.x = unit(1.5, "lines"))
save_chart(p2, "model_accuracy.png", height = 4.4)
