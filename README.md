# Sports analytics project

An end-to-end analytics engineering project, starting with fantasy football. It loads NFL data from [nflverse](https://github.com/nflverse) into BigQuery, models it with dbt, and tests and deploys every change with GitHub Actions. A Google Data Studio report reads the final table. Baseball and other uses are planned next.

**Stack:** Python, BigQuery, dbt Core, MetricFlow, GitHub Actions, Google Data Studio

## Dashboard

[Open the live report](https://datastudio.google.com/reporting/d0a9e982-022a-44ff-8e8f-3a21902a8bcd). No sign-in is needed. Every page filters by season and position.

**Season overview** shows who scored the most, and who scored the most per game.

![Season overview page: season leaders by full PPR points, and points per game against games played](docs/images/season_overview.png)

**Year over year** shows who improved and who dropped off since last season.

![Year over year page: biggest gains in points per game, and this season against last](docs/images/year_over_year.png)

**Strength of schedule** shows how players perform against below-average and above-average defenses for their position, and who had the easiest schedule. Each defense is rated on the points it allows to that position, leaving out games against the player being rated.

![Strength of schedule page: points per game by defense faced, and points per game by schedule difficulty](docs/images/strength_of_schedule.png)

## How it works

```mermaid
flowchart LR
    A[nflverse] -->|Python| B[(raw_nflverse)]
    B -->|dbt views| C[staging]
    C -->|dbt tables| D[curated]
    D -->|dbt tables| E[consumption]
    E --> F[Data Studio]
    D -->|MetricFlow| G[semantic layer]
```

| Layer | Organized by | Prefix | What it holds |
|---|---|---|---|
| Staging | Source | `stg_` | Cleaned, deduplicated source tables |
| Curated | Sport | `dim_`, `fct_` | Reusable dimensions and facts |
| Consumption | Use case | `con_` | Tables ready for a report or analysis |

## Models

| Model | One row per | Seasons |
|---|---|---|
| `stg_nflverse__players` | player | |
| `stg_nflverse__player_stats` | player per game | 1999 onward |
| `stg_nflverse__rosters_weekly` | player per week | 2002 onward |
| `dim_nfl_players` | player, current attributes only | |
| `fct_nfl_player_game` | player per game | 1999 onward |
| `fct_nfl_roster_weekly` | rostered player per week | 2002 onward |
| `con_fantasy_football_player_week` | QB, RB, WR or TE per week active | 1999 onward |
| `con_fantasy_football_player_matchup` | player per week active, with how easy the opponent was | 1999 onward |
| `con_fantasy_football_player_season` | QB, RB, WR or TE per season | 1999 onward |

`con_fantasy_football_player_season` is built for draft prep. It has season totals, points per game and position ranks for standard, half PPR and full PPR scoring, the change in full PPR points per game from the season before, and how easy each player's schedule was.

A few rules shape its numbers:

- **The last week of the regular season is left out**, because most fantasy championships are played the week before. That is week 18, or week 17 before 2021. Playoffs are left out too.
- **Games means games the player was active for**, with or without a stat. Rosters only mark gameday inactives from 2019, so earlier seasons count games with a stat.
- **Position is the one the player was listed at for most of that season**, not today's position.
- **Last season means the season right before.** A player who missed a full year has no comparison.

## Semantic layer

Metrics are defined once in dbt with [MetricFlow](https://docs.getdbt.com/docs/build/about-metricflow), next to the models they come from. Totals such as rushing yards and rates such as yards per carry then come out the same in every query. Each metric has a description and synonyms (`ypc` for `yards_per_carry`), so people and AI tools can find the right one.

For example, this finds the top five rushers of the 2025 regular season. Run it from the `dbt` folder with `dbt-metricflow` installed:

```bash
mf query --metrics rushing_yards,yards_per_carry \
  --group-by player__player_name \
  --where "{{ Dimension('player_game__season') }} = 2025 and {{ Dimension('player_game__season_type') }} = 'REG'" \
  --order -rushing_yards --limit 5
```

| player__player_name | rushing_yards | yards_per_carry |
|---|---|---|
| James Cook | 1621 | 5.25 |
| Derrick Henry | 1595 | 5.20 |
| Jonathan Taylor | 1585 | 4.91 |
| Bijan Robinson | 1478 | 5.15 |
| De'Von Achane | 1350 | 5.67 |

Add `--explain` to see the SQL that MetricFlow writes.

## Data loading

`ingestion/ingest_historical_data.py` loads four raw tables:

- **`player_stats`** is append-only. Each run compares nflverse with what is stored and adds only new games, stat corrections and removals. Every row has an `_ingested_at` timestamp, and dbt keeps the latest version.
- **`players`, `rosters_weekly` and `ff_rankings`** are replaced on every run. `ff_rankings` is not modeled yet.

The [weekly ingest workflow](.github/workflows/weekly_ingest.yml) runs this on Tuesdays and Thursdays from September to February, then rebuilds and tests prod. You can also start it by hand from the Actions tab.

## Environments

| Environment | Built by | BigQuery datasets |
|---|---|---|
| Local | You, from your laptop | `dbt_dev_staging`, `dbt_dev_curated`, `dbt_dev_consumption` |
| CI | Every pull request | `ci_pr_<number>_*`, dropped when the check ends |
| Dev | Merging to `dev` | `dev_staging`, `dev_curated`, `dev_consumption` |
| Prod | Merging to `main`, and the weekly ingest | `staging`, `curated`, `consumption` |

All of them read the same `raw_nflverse` dataset.

## Making a change

1. Create a branch from `main`.
2. Open a pull request into `dev`, and merge it once the checks pass.
3. Open a second pull request from the same branch into `main`, and merge it to deploy to prod.

Two checks run on every pull request:

- **Branch flow** confirms the branch came from `main` and reached `dev` first.
- **dbt build** builds and tests the models that changed, everything downstream, and the parents they need, in its own temporary datasets.

Merging builds and tests only the changed models, with everything upstream and downstream of them. If no `.sql` or `.yml` file in `dbt/` changed, nothing is built. The weekly ingest still builds everything, because it loads new data.

GitHub Actions signs in to Google Cloud with Workload Identity Federation, so no service account keys are stored.

## Project structure

```
.github/workflows/       CI, deploy and weekly ingest
ci/                      CI/CD setup, checks, build script and dbt profile
ingestion/               Python scripts that load nflverse into BigQuery
dbt/
  macros/
  models/
    staging/nflverse/
    marts/
      curated/nfl/
      consumption/fantasy_football/
  tests/
docs/images/             Dashboard screenshots
setup.sh                 One-time Mac setup
```

## Data credit

NFL data comes from [nflverse](https://github.com/nflverse), loaded with [nflreadpy](https://github.com/nflverse/nflreadpy). Most nflverse data is shared under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
