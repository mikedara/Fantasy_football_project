#!/bin/bash
# One-time CI/CD setup for Google Cloud and GitHub. Safe to re-run.
# Usage: bash ~/football-database/ci/setup_cicd.sh
set -euo pipefail

PROJECT_ID="fantasy-football-db-506621"
REPO="mikedara/fantasy_football_project"
POOL="github"
PROVIDER="fantasy-football"
SA_NAME="dbt-github-actions"
SA="$SA_NAME@$PROJECT_ID.iam.gserviceaccount.com"

step() { printf '\n==> %s\n' "$1"; }
trap 'echo; echo "Stopped at the step above. Fix it, then re-run this script."' ERR

step "1/5 Sign-in check"
# Homebrew is not always on the Terminal's path, so find it directly.
for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [ -x "$b" ]; then eval "$("$b" shellenv)"; break; fi
done
for tool in gcloud bq gh; do
  if ! command -v "$tool" >/dev/null; then
    echo "$tool is missing. Run: bash ~/football-database/setup.sh"
    exit 1
  fi
done
gcloud auth print-access-token >/dev/null 2>&1 || gcloud auth login
gh auth status >/dev/null 2>&1 || gh auth login --hostname github.com --git-protocol https --web
REPO_ID="$(gh api "repos/$REPO" --jq .id)"
PROJECT_NUMBER="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')"

step "2/5 Google Cloud: service account that can run queries, create datasets and load raw data"
gcloud services enable iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com \
  cloudresourcemanager.googleapis.com bigquery.googleapis.com --project "$PROJECT_ID"
if ! gcloud iam service-accounts describe "$SA" --project "$PROJECT_ID" >/dev/null 2>&1; then
  gcloud iam service-accounts create "$SA_NAME" --project "$PROJECT_ID" --display-name "dbt GitHub Actions"
  sleep 15 # new accounts take a moment to become usable
fi
gcloud projects add-iam-policy-binding "$PROJECT_ID" --member "serviceAccount:$SA" \
  --role roles/bigquery.user --condition None --quiet >/dev/null
bq query --project_id="$PROJECT_ID" --location=US --use_legacy_sql=false \
  "GRANT \`roles/bigquery.dataEditor\` ON SCHEMA \`$PROJECT_ID.raw_nflverse\` TO \"serviceAccount:$SA\""

step "3/5 Google Cloud: keyless sign-in, limited to this GitHub repo"
gcloud iam workload-identity-pools describe "$POOL" --project "$PROJECT_ID" --location global >/dev/null 2>&1 ||
  gcloud iam workload-identity-pools create "$POOL" --project "$PROJECT_ID" --location global --display-name "GitHub Actions"
gcloud iam workload-identity-pools providers describe "$PROVIDER" --workload-identity-pool "$POOL" \
  --project "$PROJECT_ID" --location global >/dev/null 2>&1 ||
  gcloud iam workload-identity-pools providers create-oidc "$PROVIDER" --workload-identity-pool "$POOL" \
    --project "$PROJECT_ID" --location global \
    --issuer-uri "https://token.actions.githubusercontent.com" \
    --attribute-mapping "google.subject=assertion.sub,attribute.repository_id=assertion.repository_id" \
    --attribute-condition "assertion.repository_id == '$REPO_ID'"
POOL_PATH="projects/$PROJECT_NUMBER/locations/global/workloadIdentityPools/$POOL"
gcloud iam service-accounts add-iam-policy-binding "$SA" --project "$PROJECT_ID" \
  --role roles/iam.workloadIdentityUser --condition None --quiet \
  --member "principalSet://iam.googleapis.com/$POOL_PATH/attribute.repository_id/$REPO_ID" >/dev/null

step "4/5 GitHub: variables, dev branch and merge settings"
gh variable set GCP_WIF_PROVIDER --repo "$REPO" --body "$POOL_PATH/providers/$PROVIDER"
gh variable set GCP_SERVICE_ACCOUNT --repo "$REPO" --body "$SA"
if ! gh api "repos/$REPO/git/ref/heads/dev" >/dev/null 2>&1; then
  MAIN_SHA="$(gh api "repos/$REPO/git/ref/heads/main" --jq .object.sha)"
  gh api "repos/$REPO/git/refs" -f ref=refs/heads/dev -f sha="$MAIN_SHA" >/dev/null
fi
# Merge commits only: squashing would break the "is it in dev yet?" check.
# Branches must survive the merge into dev so they can go on to main.
gh api -X PATCH "repos/$REPO" -F allow_merge_commit=true -F allow_squash_merge=false \
  -F allow_rebase_merge=false -F delete_branch_on_merge=false >/dev/null

step "5/5 GitHub: protect dev and main"
RULE_NAME="dev and main need a passing pull request"
RULES='{
  "name": "'"$RULE_NAME"'",
  "target": "branch",
  "enforcement": "active",
  "conditions": {"ref_name": {"include": ["refs/heads/main", "refs/heads/dev"], "exclude": []}},
  "rules": [
    {"type": "deletion"},
    {"type": "non_fast_forward"},
    {"type": "pull_request", "parameters": {
      "required_approving_review_count": 0,
      "dismiss_stale_reviews_on_push": false,
      "require_code_owner_review": false,
      "require_last_push_approval": false,
      "required_review_thread_resolution": false,
      "allowed_merge_methods": ["merge"]}},
    {"type": "required_status_checks", "parameters": {
      "strict_required_status_checks_policy": false,
      "required_status_checks": [{"context": "Branch flow"}, {"context": "dbt build"}]}}
  ]
}'
RULE_ID="$(gh api "repos/$REPO/rulesets" --jq ".[] | select(.name == \"$RULE_NAME\") | .id")"
if [ -n "$RULE_ID" ]; then
  echo "$RULES" | gh api -X PUT "repos/$REPO/rulesets/$RULE_ID" --input - >/dev/null
else
  echo "$RULES" | gh api -X POST "repos/$REPO/rulesets" --input - >/dev/null
fi

step "CI/CD setup complete"
