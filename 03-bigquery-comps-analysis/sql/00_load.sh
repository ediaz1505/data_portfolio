#!/usr/bin/env bash
# =============================================================================
# 00_load.sh
# Purpose : Unzip the SEC Financial Statement Data Sets and load sub.txt,
#           num.txt and tag.txt into BigQuery, one table per quarter
#           (sub_2026q1, num_2026q1, ...). Later scripts read all quarters at
#           once through wildcard tables (sec_fs.num_*).
# Run     : bash sql/00_load.sh            (from the project folder)
# Needs   : Google Cloud CLI (bq), signed in:  gcloud auth login
#           gcloud config set project YOUR_PROJECT_ID
#           The quarterly ZIPs (2025q4.zip, 2026q1.zip, ...) in data/raw/
# Notes   : * The Cloud console only uploads local files up to 100 MB; num.txt
#             is larger, so this script uses the bq CLI, which has no such
#             limit. No Cloud Storage bucket (and no billing) is needed.
#           * Sandbox tables expire after 60 days. Re-run this script if they do.
# =============================================================================
set -euo pipefail

DATASET="${DATASET:-sec_fs}"
LOCATION="${LOCATION:-US}"
RAW="data/raw"

# Create the dataset once (ignore the error if it already exists)
bq --location="$LOCATION" mk --dataset "$DATASET" 2>/dev/null || true

# Tab-delimited with a header row. Keep the default double-quote handling:
# the segments field is quoted when it contains a tab.
LOAD_OPTS=(--source_format=CSV --field_delimiter=tab --skip_leading_rows=1
           --allow_jagged_rows --replace)

# Explicit schemas: dates arrive as YYYYMMDD text and are parsed in SQL, and
# value must be FLOAT64 (some amounts exceed INT64-safe ranges after scaling).
SUB_SCHEMA="adsh:STRING,cik:INT64,name:STRING,sic:INT64,countryba:STRING,stprba:STRING,cityba:STRING,zipba:STRING,bas1:STRING,bas2:STRING,baph:STRING,countryma:STRING,stprma:STRING,cityma:STRING,zipma:STRING,mas1:STRING,mas2:STRING,countryinc:STRING,stprinc:STRING,ein:STRING,former:STRING,changed:STRING,afs:STRING,wksi:INT64,fye:STRING,form:STRING,period:STRING,fy:INT64,fp:STRING,filed:STRING,accepted:STRING,prevrpt:INT64,detail:INT64,instance:STRING,nciks:INT64,aciks:STRING"
NUM_SCHEMA="adsh:STRING,tag:STRING,version:STRING,ddate:STRING,qtrs:INT64,uom:STRING,segments:STRING,coreg:STRING,value:FLOAT64,footnote:STRING"
TAG_SCHEMA="tag:STRING,version:STRING,custom:INT64,abstract:INT64,datatype:STRING,iord:STRING,crdr:STRING,tlabel:STRING,doc:STRING"

for zip in "$RAW"/*.zip; do
  q="$(basename "$zip" .zip)"                 # e.g. 2026q1
  dir="$RAW/$q"
  mkdir -p "$dir"
  unzip -oq "$zip" sub.txt num.txt tag.txt -d "$dir"

  echo "Loading $q ..."
  bq load "${LOAD_OPTS[@]}" "$DATASET.sub_$q" "$dir/sub.txt" "$SUB_SCHEMA"
  bq load "${LOAD_OPTS[@]}" "$DATASET.num_$q" "$dir/num.txt" "$NUM_SCHEMA"
  bq load "${LOAD_OPTS[@]}" "$DATASET.tag_$q" "$dir/tag.txt" "$TAG_SCHEMA"
done

bq ls "$DATASET"
