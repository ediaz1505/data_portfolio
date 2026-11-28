# Citi Bike Demand Forecasting (R)

## Business question
How many trips should we expect next month, and how much does weather move demand?

## Data
- **Citi Bike trip data** (monthly CSVs): https://citibikenyc.com/system-data
- **NOAA daily weather, Central Park station**: NOAA NCEI Climate Data Online (station USW00094728)

Aggregate trips to **daily counts** right away; raw monthly files are large.

## Setup
1. Install R and RStudio (or Positron), and Quarto
2. In R:
   ```r
   install.packages(c("tidyverse", "lubridate", "tsibble", "fable", "feasts", "janitor"))
   ```

## Approach
| File | Step |
|---|---|
| `R/01_clean.R` | Read monthly CSVs → daily trip counts → join weather |
| `R/02_eda.R` | Seasonality, day-of-week, weather effects |
| `R/03_model.R` | Regression: trips ~ temperature + precipitation + weekday |
| `R/04_forecast.R` | ETS / ARIMA / regression-with-ARIMA errors; compare MAPE on holdout |
| `report.qmd` | Final Quarto report → publish to GitHub Pages or Quarto Pub |

## Key findings
_TBD_

## Recommendations
_TBD_
