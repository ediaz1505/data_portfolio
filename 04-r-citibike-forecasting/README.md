# Citi Bike Demand Forecasting (R)

> **Headline:** A model that knows only the calendar forecast each of Citi Bike's last three months to within 3.4% on average, so next month's total is predictable without weather. Weather is what moves individual days: heavy rain cuts a day's trips by 43% and deep snow by half, and adding weather cuts daily forecast error by 40%. The snowy 2025-26 winter cost about 865,000 trips, but even with weather taken out, January to March 2026 ran 13% below 2025 before demand recovered to +4% from April.

## Business question
How many trips should we expect next month, and how much does weather move demand?

## Data
- **Citi Bike System Data**: one monthly ZIP of trip records for New York City (2-6 CSVs, up to 1M rows each). This project uses **January 2024 to October 2026**: 34 files, about 23 GB zipped, 130.3 million trips.
  https://citibikenyc.com/system-data (files at https://s3.amazonaws.com/tripdata/index.html)
- **NOAA daily weather, Central Park** (GHCN-Daily station USW00094728): high and low temperature, rain, snowfall, snow depth and wind, through NOAA's Climate Data Online web service (one small CSV, link in *How to reproduce*).

The trip files are aggregated to daily counts as they are read; the raw files are never kept. The daily tables in `data/processed/` are small and committed, so scripts 02-04 run without downloading anything.

## Approach
| File | Step |
|---|---|
| `R/01_clean.R` | Downloads each month's ZIP, reads 5 of 13 columns straight out of the ZIP, applies data-quality rules, counts trips per day by rider and bike type, deletes the ZIP. Then joins weather and federal holidays into one row per day |
| `R/02_eda.R` | Year-over-year and monthly trends, rider and e-bike mix, day-of-week patterns, raw weather effects, lowest-demand days |
| `R/03_model.R` | Regression: `log(trips) ~ temperature spline + rain + snow + wind + weekday + holiday + month + year-season`. Weather effects with confidence intervals, growth with weather held fixed, trips lost to snow |
| `R/04_forecast.R` | Five models in `fable` (seasonal naive, ETS, ARIMA, regression with weather, ARIMA with weather), scored on a 3-month holdout, then a November 2026 forecast with simulated 80% intervals |
| `R/theme.R` | Shared chart style |
| `report.qmd` | Quarto report that pulls the tables and charts together |

Skills: `tidyverse` (`purrr::map` over files, `pivot_wider`, `complete`, `fill`), reading large ZIPs through a pipe with `readr` column selection, `tsibble` / `fable` / `feasts`, Fourier terms for yearly seasonality, dynamic regression (ARIMA errors), holdout evaluation (MAPE, RMSE), simulation-based intervals for monthly totals, `lm` with natural splines and linear contrasts, `ggplot2`, Quarto.

### Handling the data
- **Size.** Each month is read one CSV at a time with `unzip -p` piped into `readr::read_csv(col_select = ...)`, so only 5 columns of one file are ever in memory. Each month's daily summary is cached in `data/raw/monthly/`, so a re-run skips finished months.
- **Quality rules.** 30,166 of 130.3M rows (0.02%) are dropped: 29,244 trips over 24 hours (bikes lost, stolen or not docked), 801 with no end time and 121 under one minute (Citi Bike already removes most of those). No `ride_id` repeats within a month. Another 374 trips that started on Dec 31, 2023 fall outside the window.
- **Month boundaries.** Trips that start late on the last day of a month can appear in the next month's file, so trips are summed by start date across all files.
- **A day with no trips.** The system shut for the Feb 23, 2026 blizzard. That day has no rows at all, so `complete()` adds it as zero; models that take logs use the average of the days either side.
- **Weather gaps.** NOAA skips snow depth on 5 summer days (carried forward from the day before) and wind on 5 days (filled with the median in the regression; the forecasts don't use wind).

## Key findings
All figures are for Jan 1, 2024 to Oct 31, 2026: 1,035 days and 130.3 million trips.

**1. Ridership follows the season, and 2026 lost its first quarter to snow.** Demand runs from about 2 million trips a month in winter to over 5 million from June to October. January to October 2026 ended flat with 2025 (40.2M trips each): January to March fell 18% in a winter with 36 inches of snow (3.6 times 2025's), then April to October grew 4%. Members take 82% of trips, and e-bikes grew from 66% of trips in 2024 to 73% in 2026.

![Monthly trips by year](images/monthly_trips_by_year.png)

**2. Rain and snow move a day's demand more than anything but cold.** Holding the season and weekday fixed, a day with more than half an inch of rain has 43% fewer trips than a dry day, moderate rain 22% fewer and light rain 9% fewer. Five or more inches of snow on the ground halves demand, and it lingers for days after a storm. Temperature matters below about 70°F (a 50°F day has 32% fewer trips than a 70°F day) and barely at all above it: summer heat does not reduce riding. Weekdays from Tuesday to Friday are 5-8% busier than Mondays, and Sundays 14% quieter. The model explains 87% of day-to-day variation.

![Weather effects](images/weather_effects.png)

**3. The winter cost about 865,000 trips, but weather explains only part of the drop.** Re-predicting each day from December 2025 to March 2026 as if there had been no snow adds about 865,000 trips, 9.7% of that winter's demand (vs. 2.9% the winter before). Even with weather held fixed, though, January to March 2026 ran 12.7% below 2025 (95% CI: -17.8% to -7.3%), so about a third of the 18% drop is explained by the measured weather. The rest may be effects the daily weather data can't see, such as icy bike lanes or docks buried under plowed snow, because demand bounced back in April.

**4. Growth with weather taken out is real but slowing.** April to October trips grew 5.9% in 2025 and 4.2% in 2026 once weather is held fixed (95% CI: 0.6% to 7.9%), about the same as the raw 4.0%: the 2026 riding season was not helped by better weather (it had more rainy days than 2025).

| Comparison | Raw change | Weather-adjusted |
|---|---|---|
| Apr-Oct 2025 vs. 2024 | +4.2% | +5.9% |
| Jan-Mar 2026 vs. 2025 | -18.3% | -12.7% |
| Apr-Oct 2026 vs. 2025 | +4.0% | +4.2% |

**5. Next month's total is predictable without weather; individual days are not.** Forecasting August to October 2026 from July 31, an ARIMA model with yearly and weekly seasonality and holidays missed the monthly totals by -1.0%, +6.3% and +2.8% (3.4% average), and all three actuals fell inside its 80% intervals. Adding weather cut the error on daily trips from 19.8% to 12.1%, but did not improve the monthly totals (3.6%), because over a month rainy and dry days average out. Using the same weekday last year missed by 8.0% a month; ETS, which can't model a yearly season on daily data, missed by 35%.

![Model accuracy](images/model_accuracy.png)

![Holdout forecast](images/holdout_forecast.png)

**6. November 2026 forecast: about 3.7 million trips (80% range 3.1M-4.3M).** That is from the calendar-only ARIMA, the most accurate monthly model. The weather model, given November's warm first three weeks (54.6°F on average to Nov 22 vs. 48.2°F in 2025), forecasts 4.06M (3.6M-4.5M). November 2025 had 3.41M trips and November 2024 3.71M.

## Recommendations
1. **Budget monthly with the calendar-only model; plan daily with the weather model.** The simple ARIMA is enough for a monthly number. For daily rebalancing, e-bike battery swaps and staffing, feed the weather model the 7-day weather forecast: it cuts daily error by 40%.
2. **Schedule maintenance on rainy days.** A heavy-rain day removes about 43% of demand, so it is the cheapest time to take docks and bikes out of service. Dry weekdays at 70-80°F are the busiest days and need full fleet and rebalancing crews.
3. **Treat snow clearance as a ridership lever.** Snow on the ground cut demand by half and cost about 865,000 trips last winter, and winter demand stayed weak even after the measured snow is accounted for. Clearing docks and bike lanes in the days after a storm is where the lost trips are.
4. **Look into the slowdown.** Weather-adjusted growth fell from 5.9% to 4.2% in the riding season. Pricing, fleet size and e-bike availability (now 73% of trips) are the next things to check.
5. **Score the November forecast** when Citi Bike posts the November 2026 file, and roll the holdout forward each month to keep the model honest.

_Limits: the weather models were scored with the weather that actually happened, so with a real weather forecast their daily error would be higher. One weather station (Central Park) stands in for the whole city. Two and a half winters are too few to pin down snow effects well, and the winter growth estimates are noisy (January to March 2025 came out at +21.5% weather-adjusted vs. +9.8% raw). Only federal holidays are modelled, not events such as marathons or school breaks. Station-level demand, which drives rebalancing, is not modelled here._

## How to reproduce
1. Install R, Quarto and the packages (on a Mac with Homebrew):
   ```bash
   brew install --cask r quarto
   Rscript -e 'install.packages(c("tidyverse", "janitor", "tsibble", "fable", "feasts", "urca", "knitr", "rmarkdown"), repos = "https://cloud.r-project.org")'
   ```
2. From this folder, download the weather file into `data/raw/`:
   ```bash
   curl -o data/raw/noaa_central_park_daily.csv "https://www.ncei.noaa.gov/access/services/data/v1?dataset=daily-summaries&stations=USW00094728&startDate=2024-01-01&endDate=2026-11-30&dataTypes=TMAX,TMIN,PRCP,SNOW,SNWD,AWND&format=csv&units=standard&includeStationName=true"
   ```
3. Build the daily tables: `Rscript R/01_clean.R`. This downloads 34 monthly ZIPs (about 23 GB in total, one at a time, each deleted after use; allow 30-60 minutes). Skip this step to use the committed tables in `data/processed/`
4. Run the analysis in order: `Rscript R/02_eda.R`, `Rscript R/03_model.R`, `Rscript R/04_forecast.R`. Each prints its tables and saves its charts to `images/`
5. Optional, the report: `quarto render report.qmd` makes `report.html`; `quarto publish quarto-pub report.qmd` puts it online for free
