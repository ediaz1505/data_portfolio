# 01_clean.R
# Citi Bike monthly trip files -> one row per day, joined to Central Park weather.
#
# Each monthly ZIP holds 2-6 million trips (about 23 GB of ZIPs for Jan 2024 - Oct 2026),
# so this script never keeps them all. For each month it downloads the ZIP to a temp folder
# (outside iCloud), reads only the 5 columns it needs, counts trips per day, saves that small
# summary to data/raw/monthly/, and deletes the ZIP. A re-run skips months already summarised.
#
# Run from the project folder:   Rscript R/01_clean.R
# Outputs:
#   data/processed/daily_trips.csv     trips per day x rider type x bike type (committed to Git)
#   data/processed/daily.csv           one row per day: trips + weather + calendar (used by 02-04)
#   data/processed/data_quality.csv    rows dropped by each rule, per month

suppressPackageStartupMessages({
  library(tidyverse)
  library(lubridate)
  library(janitor)
})

FIRST_MONTH <- ymd("2024-01-01")
LAST_MONTH  <- ymd("2026-10-01")
BASE_URL    <- "https://s3.amazonaws.com/tripdata"
ZIP_DIR     <- Sys.getenv("CITIBIKE_ZIP_DIR", file.path(tempdir(), "citibike"))
KEEP_ZIPS   <- tolower(Sys.getenv("KEEP_ZIPS", "false")) == "true"
CACHE_DIR   <- "data/raw/monthly"
WEATHER_CSV <- "data/raw/noaa_central_park_daily.csv"

dir.create(ZIP_DIR, recursive = TRUE, showWarnings = FALSE)
dir.create(CACHE_DIR, recursive = TRUE, showWarnings = FALSE)
dir.create("data/processed", recursive = TRUE, showWarnings = FALSE)
options(timeout = 3600)   # monthly ZIPs are 150 MB - 1 GB

# ---- 1. Trips: one month at a time -------------------------------------------------------

summarise_month <- function(month) {
  ym <- format(month, "%Y%m")
  cache <- file.path(CACHE_DIR, paste0(ym, ".csv"))
  if (file.exists(cache)) {
    return(read_csv(cache, col_types = cols(file_month = col_character(), date = col_date(), trips = col_integer(),
                                            .default = col_character())))
  }

  zip <- file.path(ZIP_DIR, paste0(ym, "-citibike-tripdata.zip"))
  if (!file.exists(zip)) {
    message(ym, ": downloading")
    download.file(paste0(BASE_URL, "/", basename(zip)), zip, mode = "wb", quiet = TRUE)
  }

  # A ZIP holds 1-6 CSVs of up to 1M rows each (some months also carry macOS "__MACOSX" junk)
  members <- unzip(zip, list = TRUE)$Name
  members <- members[str_detect(members, "\\.csv$") & !str_detect(members, "__MACOSX")]

  trips <- map(members, \(m) read_csv(
    pipe(paste("unzip -p", shQuote(zip), shQuote(m))),
    col_select = c(ride_id, started_at, ended_at, rideable_type, member_casual),
    col_types = cols(started_at = col_datetime(), ended_at = col_datetime(), .default = col_character()),
    progress = FALSE
  )) |> list_rbind()

  # Data-quality rules. Citi Bike says it already removes trips under 60 seconds and staff
  # trips; these rules catch what is left. Each row gets exactly one status.
  out <- trips |>
    mutate(
      minutes = as.numeric(difftime(ended_at, started_at, units = "mins")),
      status = case_when(
        duplicated(ride_id)                     ~ "duplicate_ride_id",
        is.na(started_at)                       ~ "missing_start",
        is.na(ended_at) | minutes < 0           ~ "missing_or_bad_end",
        minutes < 1                             ~ "under_1_minute",
        minutes > 24 * 60                       ~ "over_24_hours",   # lost, stolen or not docked
        TRUE                                    ~ "kept"
      ),
      date = as_date(started_at),
      file_month = ym
    ) |>
    count(file_month, date, member_casual, rideable_type, status, name = "trips")

  write_csv(out, cache)
  if (!KEEP_ZIPS) unlink(zip)
  message(ym, ": ", format(sum(out$trips), big.mark = ","), " rows from ", length(members), " CSV(s)")
  out
}

months <- seq(FIRST_MONTH, LAST_MONTH, by = "month")
monthly <- map(months, summarise_month) |> list_rbind()

# Trips that start on the last evening of a month can sit in the next month's file, so sum by
# start date across all files, then keep only dates inside the study window.
window <- c(FIRST_MONTH, ceiling_date(LAST_MONTH, "month") - days(1))

data_quality <- monthly |>
  group_by(file_month, status) |>
  summarise(rows = sum(trips), .groups = "drop") |>
  pivot_wider(names_from = status, values_from = rows, values_fill = 0) |>
  mutate(total_rows = rowSums(across(-file_month)), pct_dropped = round(100 * (1 - kept / total_rows), 3))
write_csv(data_quality, "data/processed/data_quality.csv")

daily_trips <- monthly |>
  filter(status == "kept", between(date, window[1], window[2])) |>
  group_by(date, member_casual, rideable_type) |>
  summarise(trips = sum(trips), .groups = "drop") |>
  arrange(date, member_casual, rideable_type)
write_csv(daily_trips, "data/processed/daily_trips.csv")

# ---- 2. Weather: NOAA daily summaries, Central Park (GHCN-D station USW00094728) -----------
# Downloaded once by hand (see README); units = standard (deg F, inches, mph).

weather <- read_csv(WEATHER_CSV, show_col_types = FALSE) |>
  clean_names() |>
  transmute(
    date,
    tmax_f = tmax, tmin_f = tmin, tavg_f = (tmax + tmin) / 2,
    precip_in = prcp, snow_in = snow, snow_depth_in = snwd, wind_mph = awnd
  ) |>
  # NOAA skips snow depth on a few days (all snow-free, warm-weather days): carry the previous day's depth.
  # Wind is missing on a few days too; 03_model.R fills it with the median, 04 doesn't use it.
  arrange(date) |>
  fill(snow_depth_in, .direction = "down")

# ---- 3. Calendar: weekday, federal holidays -----------------------------------------------

holidays <- tribble(
  ~date,          ~holiday,
  "2024-01-01", "New Year's Day",   "2024-01-15", "MLK Day",        "2024-02-19", "Presidents Day",
  "2024-05-27", "Memorial Day",     "2024-06-19", "Juneteenth",     "2024-07-04", "Independence Day",
  "2024-09-02", "Labor Day",        "2024-10-14", "Columbus Day",   "2024-11-11", "Veterans Day",
  "2024-11-28", "Thanksgiving",     "2024-12-25", "Christmas",
  "2025-01-01", "New Year's Day",   "2025-01-20", "MLK Day",        "2025-02-17", "Presidents Day",
  "2025-05-26", "Memorial Day",     "2025-06-19", "Juneteenth",     "2025-07-04", "Independence Day",
  "2025-09-01", "Labor Day",        "2025-10-13", "Columbus Day",   "2025-11-11", "Veterans Day",
  "2025-11-27", "Thanksgiving",     "2025-12-25", "Christmas",
  "2026-01-01", "New Year's Day",   "2026-01-19", "MLK Day",        "2026-02-16", "Presidents Day",
  "2026-05-25", "Memorial Day",     "2026-06-19", "Juneteenth",     "2026-07-03", "Independence Day (observed)",
  "2026-09-07", "Labor Day",        "2026-10-12", "Columbus Day",   "2026-11-11", "Veterans Day",
  "2026-11-26", "Thanksgiving",     "2026-12-25", "Christmas"
) |> mutate(date = ymd(date))
write_csv(holidays, "data/processed/holidays.csv")

# ---- 4. One row per day ---------------------------------------------------------------------

daily <- daily_trips |>
  group_by(date) |>
  summarise(
    member_trips = sum(trips[member_casual == "member"]),
    casual_trips = sum(trips[member_casual == "casual"]),
    ebike_trips  = sum(trips[rideable_type == "electric_bike"]),
    trips        = sum(trips),   # last: summarise() would otherwise reuse the total in the lines above
    .groups = "drop"
  ) |>
  # A day with no trips at all has no rows (the system shut for the Feb 23, 2026 blizzard): add it as 0
  relocate(trips, .after = date) |>
  complete(date = seq(window[1], window[2], by = "day"),
           fill = list(trips = 0L, member_trips = 0L, casual_trips = 0L, ebike_trips = 0L)) |>
  left_join(weather, by = "date") |>
  left_join(holidays, by = "date") |>
  mutate(
    weekday    = wday(date, label = TRUE, week_start = 1),
    is_weekend = weekday %in% c("Sat", "Sun"),
    is_holiday = !is.na(holiday),
    day_type   = case_when(is_holiday ~ "Holiday", is_weekend ~ "Weekend", TRUE ~ "Weekday")
  )

stopifnot(
  !anyDuplicated(daily$date),
  nrow(daily) == as.integer(window[2] - window[1]) + 1,   # no missing days
  !anyNA(daily$tmax_f), !anyNA(daily$precip_in), !anyNA(daily$snow_in), !anyNA(daily$snow_depth_in)
)
write_csv(daily, "data/processed/daily.csv")

message("\nDays: ", nrow(daily), " (", min(daily$date), " to ", max(daily$date), ")",
        "\nTrips kept: ", format(sum(daily$trips), big.mark = ","),
        "\nRows dropped by quality rules: ",
        format(sum(data_quality$total_rows) - sum(data_quality$kept), big.mark = ","))
