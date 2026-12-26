#!/bin/bash
# One-time Mac setup for the fantasy football project. Safe to re-run.
# Usage: bash ~/football-database/setup.sh
set -eo pipefail

PROJECT_ID="fantasy-football-db-506621"
REPO="$(cd "$(dirname "$0")" && pwd)"
VENV="$HOME/venvs/ff"
LOG="$REPO/dbt/logs/setup.log"   # ignored by git
mkdir -p "$REPO/dbt/logs"
: > "$LOG"

step() { printf '\n==> %s\n' "$1" | tee -a "$LOG"; }
trap 'echo; echo "Setup stopped at the step above. Fix it, then re-run this script." | tee -a "$LOG"' ERR

[ "$(uname)" = "Darwin" ] || { echo "Run this in your Mac Terminal."; exit 1; }

step "1/5 Tools"
for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [ -x "$b" ]; then eval "$("$b" shellenv)"; break; fi
done
if ! command -v brew >/dev/null; then
  echo "Homebrew is missing. Install it from https://brew.sh, then re-run this script." | tee -a "$LOG"
  exit 1
fi
command -v python3.12 >/dev/null || brew install python@3.12
command -v gh >/dev/null || brew install gh
command -v gcloud >/dev/null || brew install --cask gcloud-cli

step "2/5 Python environment ($VENV)"
[ -x "$VENV/bin/python" ] || python3.12 -m venv "$VENV"
"$VENV/bin/python" -m pip install --quiet --upgrade pip
"$VENV/bin/python" -m pip install dbt-core==1.12.8 dbt-bigquery==1.12.5 \
  nflreadpy pandas pyarrow google-cloud-bigquery 2>&1 | tee -a "$LOG"

step "3/5 Google Cloud sign-in (your browser may open twice)"
if [ -z "$(gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null)" ]; then
  gcloud auth login
fi
gcloud config set project "$PROJECT_ID"
gcloud auth application-default print-access-token >/dev/null 2>&1 || gcloud auth application-default login
gcloud auth application-default set-quota-project "$PROJECT_ID"

step "4/5 dbt profile and connection test"
mkdir -p "$HOME/.dbt"
if [ -e "$HOME/.dbt/profiles.yml" ]; then
  echo "Keeping your existing ~/.dbt/profiles.yml" | tee -a "$LOG"
else
  cat > "$HOME/.dbt/profiles.yml" <<EOF
fantasy_football:
  target: dev
  outputs:
    dev:
      type: bigquery
      method: oauth
      project: $PROJECT_ID
      dataset: dbt_dev
      location: US
      threads: 4
      job_execution_timeout_seconds: 300
EOF
fi
cd "$REPO/dbt"
"$VENV/bin/dbt" debug 2>&1 | tee -a "$LOG"

step "5/5 Load nflverse data into BigQuery (replaces the raw_nflverse tables)"
cd "$REPO"
"$VENV/bin/python" ingestion/ingest_historical_data.py 2>&1 | tee -a "$LOG"

step "Setup complete"
echo "In each new Terminal window, run: source ~/venvs/ff/bin/activate"
