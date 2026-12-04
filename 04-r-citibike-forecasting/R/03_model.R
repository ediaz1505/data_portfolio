# 03_model.R
# How much does weather move demand? A regression of daily trips on weather and the calendar.
#
#   log(trips) ~ temperature (spline) + rain + snow + wind + weekday + holiday + month + period
#
# The model is on log(trips), so each coefficient reads as a % change in trips, holding the
# other terms fixed. Month controls for daylight, school terms and tourism, so the weather
# terms measure the effect of a day that is warmer, wetter or snowier than usual for its month.
# Period (each year split into Jan-Mar and Apr-Dec) then gives growth with weather taken out, separately
# for winter and the riding season, because 2026 had a very different winter from its summer.
#
# Run from the project folder after 01_clean.R:   Rscript R/03_model.R
# Outputs: data/processed/weather_effects.csv, images/weather_effects.png

suppressPackageStartupMessages({
  library(tidyverse)
  library(lubridate)
  library(splines)
})
source("R/theme.R")

daily <- read_csv("data/processed/daily.csv", show_col_types = FALSE)

model_data <- daily |>
  filter(trips > 0) |>                       # Feb 23, 2026: system closed, not a demand signal
  mutate(
    weekday   = factor(weekday, levels = c("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")),
    month     = month(date, label = TRUE),
    # Growth terms: one dummy per year and season, 2024 as the baseline for both seasons.
    # (A single year x season factor would be collinear with the month terms.)
    y2025_jan_mar = year(date) == 2025 & month(date) <= 3,
    y2025_apr_dec = year(date) == 2025 & month(date) >= 4,
    y2026_jan_mar = year(date) == 2026 & month(date) <= 3,
    y2026_apr_dec = year(date) == 2026 & month(date) >= 4,
    rain      = cut(precip_in, c(-Inf, 0, 0.1, 0.5, Inf),
                    labels = c("Dry", "Light (up to 0.1 in)", "Moderate (0.1-0.5 in)", "Heavy (over 0.5 in)")),
    snowing   = snow_in >= 1,                 # 1+ inch of new snow that day
    snow_cover = cut(snow_depth_in, c(-Inf, 0.5, 4, Inf), labels = c("None", "1-4 in", "5+ in")),
    windy     = coalesce(wind_mph, median(wind_mph, na.rm = TRUE)) >= 12   # NOAA misses wind on a few days
  )

fit <- lm(log(trips) ~ ns(tavg_f, df = 4) + rain + snowing + snow_cover + windy +
            weekday + is_holiday + month +
            y2025_jan_mar + y2025_apr_dec + y2026_jan_mar + y2026_apr_dec, data = model_data)

cat("\n== Model fit ==\n")
cat("Days:", nrow(model_data), "| R-squared:", round(summary(fit)$r.squared, 3),
    "| Adj. R-squared:", round(summary(fit)$adj.r.squared, 3),
    "| Residual SE (log):", round(sigma(fit), 3), "\n")
cat("Typical daily error: about", round(100 * (exp(sigma(fit)) - 1)), "% either way\n")

# ---- Effects as % change in trips ------------------------------------------------------------
effects <- tibble(term = names(coef(fit)), estimate = coef(fit)) |>
  bind_cols(as_tibble(confint(fit), .name_repair = ~ c("low", "high"))) |>
  mutate(p_value = summary(fit)$coefficients[, 4],
         across(c(estimate, low, high), \(x) 100 * (exp(x) - 1), .names = "{.col}_pct")) |>
  filter(!str_detect(term, "Intercept|ns\\(|month|y202"))

cat("\n== Effects (% change in trips vs. reference: dry, no snow, calm, Monday) ==\n")
effects |> transmute(term, pct = round(estimate_pct, 1), low = round(low_pct, 1), high = round(high_pct, 1),
                     p_value = signif(p_value, 2)) |> print(n = 30)

# Temperature: predicted trips at each temperature vs. a 70 F day, everything else held fixed
ref <- model_data |> filter(rain == "Dry", !snowing, snow_cover == "None", !windy,
                            weekday == "Wed", !is_holiday, month == "Jun", y2025_apr_dec) |> slice(1)
temp_curve <- tibble(tavg_f = seq(15, 90, 5)) |>
  mutate(pred = map_dbl(tavg_f, \(t) predict(fit, mutate(ref, tavg_f = t))),
         pct = 100 * (exp(pred - predict(fit, mutate(ref, tavg_f = 70))) - 1))
cat("\n== Temperature: % change in trips vs. a 70 F day (daily mean temperature) ==\n")
print(temp_curve |> select(tavg_f, pct) |> mutate(pct = round(pct, 1)), n = 20)

# ---- Growth with weather held fixed ---------------------------------------------------------
# Compare the same season across years. (Jan-Mar vs. Apr-Dec within a year isn't separable from the
# month terms, so only same-season contrasts are reported.)
b <- coef(fit); V <- vcov(fit)
contrast <- function(new, old = NULL) {          # e.g. new = "y2026_jan_mar", old = "y2025_jan_mar"
  w <- setNames(numeric(length(b)), names(b))
  w[paste0(new, "TRUE")] <- 1
  if (!is.null(old)) w[paste0(old, "TRUE")] <- -1
  est <- sum(w * b); se <- sqrt(drop(t(w) %*% V %*% w))
  tibble(weather_adjusted = 100 * (exp(est) - 1),
         low = 100 * (exp(est - 1.96 * se) - 1), high = 100 * (exp(est + 1.96 * se) - 1))
}
raw_change <- function(year_new, months) {       # same months, year over year, from the data
  t <- model_data |> filter(month(date, label = FALSE) %in% months) |> group_by(y = year(date)) |> summarise(t = sum(trips))
  100 * (t$t[t$y == year_new] / t$t[t$y == year_new - 1] - 1)
}
growth <- bind_rows(
  tibble(comparison = "Jan-Mar 2025 vs. 2024", raw = raw_change(2025, 1:3))  |> bind_cols(contrast("y2025_jan_mar")),
  tibble(comparison = "Apr-Oct 2025 vs. 2024", raw = raw_change(2025, 4:10)) |> bind_cols(contrast("y2025_apr_dec")),
  tibble(comparison = "Jan-Mar 2026 vs. 2025", raw = raw_change(2026, 1:3))  |> bind_cols(contrast("y2026_jan_mar", "y2025_jan_mar")),
  tibble(comparison = "Apr-Oct 2026 vs. 2025", raw = raw_change(2026, 4:10)) |> bind_cols(contrast("y2026_apr_dec", "y2025_apr_dec"))
)
cat("\n== Year-over-year change in trips: raw vs. with weather held fixed (%) ==\n")
cat("(Weather-adjusted Apr-Dec effects are estimated on Apr-Dec; 2026 has data through October)\n")
print(growth |> mutate(across(where(is.numeric), \(x) round(x, 1))))
write_csv(growth, "data/processed/weather_adjusted_growth.csv")

# What did snow cost? Re-predict each 2024-2026 winter day as if there had been no snow, same everything else.
# (Model predictions of log(trips) are converted back with a smearing correction for the mean.)
smear <- mean(exp(residuals(fit)))
snow_cost <- model_data |>
  filter(month(date) %in% c(12, 1, 2, 3)) |>
  mutate(winter = if_else(month(date) == 12, year(date) + 1, year(date)),
         pred_actual = exp(predict(fit, pick(everything()))) * smear,
         pred_no_snow = exp(predict(fit, mutate(pick(everything()), snowing = FALSE,
                                                 snow_cover = factor("None", levels(snow_cover))))) * smear) |>
  group_by(winter) |>
  summarise(trips = sum(trips), snow_in = sum(snow_in), lost_to_snow = sum(pred_no_snow - pred_actual)) |>
  mutate(lost_pct = lost_to_snow / (trips + lost_to_snow))
cat("\n== Trips lost to snow, Dec-Mar (winter labelled by its Jan-Mar year; Dec 2023 and the 2026-27 winter not in the data) ==\n")
print(snow_cost |> mutate(lost_pct = scales::percent(lost_pct, 0.1)))

effects_out <- effects |>
  select(term, estimate_pct, low_pct, high_pct, p_value) |>
  bind_rows(temp_curve |> transmute(term = paste0("temperature_", tavg_f, "F_vs_70F"), estimate_pct = pct))
write_csv(effects_out, "data/processed/weather_effects.csv")

# ---- Chart: weather effects --------------------------------------------------------------------
pick <- c("rainLight (up to 0.1 in)" = "Light rain (up to 0.1 in)",
          "rainModerate (0.1-0.5 in)" = "Moderate rain (0.1-0.5 in)",
          "rainHeavy (over 0.5 in)" = "Heavy rain (over 0.5 in)",
          "snowingTRUE" = "Snowing (1+ in new snow)",
          "snow_cover1-4 in" = "Snow on the ground, 1-4 in",
          "snow_cover5+ in" = "Snow on the ground, 5+ in",
          "windyTRUE" = "Windy (avg. wind 12+ mph)")
temp_rows <- temp_curve |> filter(tavg_f %in% c(30, 50, 85)) |>
  transmute(label = paste0(tavg_f, "°F day (vs. 70°F)"), estimate_pct = pct, low_pct = NA, high_pct = NA)
chart <- effects |>
  filter(term %in% names(pick)) |>
  transmute(label = pick[term], estimate_pct, low_pct, high_pct) |>
  bind_rows(temp_rows) |>
  mutate(group = if_else(str_detect(label, "F day"), "Temperature", "Rain, snow, wind"),
         label = fct_reorder(label, -estimate_pct))

p <- ggplot(chart, aes(estimate_pct, label)) +
  geom_col(fill = ORANGE, width = 0.62) +
  geom_errorbar(aes(xmin = low_pct, xmax = high_pct), width = 0.2, orientation = "y", color = TXT2, na.rm = TRUE) +
  geom_text(aes(label = paste0(if_else(estimate_pct > 0, "+", ""), round(estimate_pct), "%"),
                x = if_else(estimate_pct > 0, estimate_pct + 1.5, pmin(estimate_pct, coalesce(low_pct, estimate_pct)) - 1.5),
                hjust = if_else(estimate_pct > 0, 0, 1)), size = 3.4, color = TXT) +
  geom_vline(xintercept = 0, color = TXT2) +
  facet_grid(group ~ ., scales = "free_y", space = "free_y", switch = "y") +
  scale_x_continuous(labels = \(x) paste0(x, "%"), limits = c(-72, 9), breaks = seq(-60, 0, 20)) +
  labs(title = "Heavy rain cuts a day's trips by 43%; deep snow cuts them in half",
       subtitle = "Change in daily trips vs. a dry, calm 70°F day, holding weekday, holiday, month and year fixed",
       x = "Change in daily trips", y = NULL,
       caption = paste0("Source: Citi Bike System Data and NOAA Central Park daily weather, Jan 2024 - Oct 2026 (",
                        nrow(model_data), " days). Linear model of log(trips); bars are 95% confidence intervals.\n",
                        "Temperature is the daily mean; its effect is a spline, so it is shown at three temperatures. R-squared = ",
                        round(summary(fit)$r.squared, 2), ".")) +
  theme_portfolio() +
  theme(panel.grid.major.y = element_blank(), strip.placement = "outside",
        strip.text.y.left = element_text(angle = 0, face = "bold", color = TXT2, hjust = 1, vjust = 1))
save_chart(p, "weather_effects.png", height = 5.5)

