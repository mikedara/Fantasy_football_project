"""
Loads new and corrected weekly player stats from nflverse into BigQuery.

The raw table is append-only. Each run downloads the season, compares every
player-game with the latest version already stored, and appends only rows that
are new, changed, or no longer published. dbt keeps the newest version.

Added columns:
    _ingested_at  when this version of the row was loaded (UTC)
    _row_hash     fingerprint of the row, used to spot corrections
    _is_deleted   true when nflverse removed the player from that game

Usage:
    python ingestion/ingest_player_stats.py                   # current season
    python ingestion/ingest_player_stats.py --seasons 2024 2025
    python ingestion/ingest_player_stats.py --all             # 1999 onward
    python ingestion/ingest_player_stats.py --dry-run         # report only
"""

import argparse
import hashlib
import io
from datetime import datetime, timezone

import nflreadpy as nfl
import polars as pl
from google.cloud import bigquery
from google.cloud.exceptions import NotFound

PROJECT_ID = "fantasy-football-db-506621"
TABLE_ID = f"{PROJECT_ID}.raw_nflverse.player_stats"
KEY = ["player_id", "game_id"]
NOT_HASHED = {"headshot_url"}  # a new photo is not a stat correction


def add_row_hash(df: pl.DataFrame) -> pl.DataFrame:
    """Fingerprint each row. Nulls are skipped, so a new empty column changes nothing."""
    parts = []
    for name in sorted(set(df.columns) - NOT_HASHED):
        value = pl.col(name)
        if df.schema[name].is_float():
            # six decimals, so tiny floating point noise is not a correction
            value = (value.fill_nan(None) * 1_000_000).round().cast(pl.Int64, strict=False)
        parts.append(pl.lit(f"{name}=") + value.cast(pl.String))
    text = df.select(pl.concat_str(parts, separator="|", ignore_nulls=True)).to_series()
    hashes = [hashlib.sha256(row.encode()).hexdigest() for row in text]
    return df.with_columns(pl.Series("_row_hash", hashes, dtype=pl.String))


def find_changes(current: pl.DataFrame, latest: pl.DataFrame) -> dict[str, pl.DataFrame]:
    """Compare nflverse now (hashed) with the latest stored version of each row."""
    stored = latest.filter(~pl.col("_is_deleted")).select(*KEY, "season", pl.col("_row_hash").alias("old_hash"))
    joined = current.join(stored.drop("season"), on=KEY, how="left")
    # Only trust a removal if the game itself is still published.
    removed = stored.join(current, on=KEY, how="anti").join(current.select("game_id").unique(), on="game_id", how="semi")
    return {
        "new": joined.filter(pl.col("old_hash").is_null()).drop("old_hash"),
        "corrected": joined.filter(pl.col("old_hash") != pl.col("_row_hash")).drop("old_hash"),
        "removed": removed.rename({"old_hash": "_row_hash"}),
    }


def build_batch(changes: dict[str, pl.DataFrame], ingested_at: datetime) -> pl.DataFrame:
    frames = [df.with_columns(pl.lit(kind == "removed").alias("_is_deleted")) for kind, df in changes.items()]
    return pl.concat(frames, how="diagonal").with_columns(
        pl.lit(ingested_at).cast(pl.Datetime("us", "UTC")).alias("_ingested_at")
    )


def is_tracked(client: bigquery.Client) -> bool:
    """False if the table is missing or predates the tracking columns."""
    try:
        columns = {field.name for field in client.get_table(TABLE_ID).schema}
    except NotFound:
        return False
    return {"_ingested_at", "_row_hash", "_is_deleted"} <= columns


def fetch_latest(client: bigquery.Client, seasons: list[int]) -> pl.DataFrame:
    sql = f"""
        select player_id, game_id, season, _row_hash, _is_deleted
        from `{TABLE_ID}`
        where season in unnest(@seasons)
        qualify row_number() over (
            partition by player_id, game_id order by _ingested_at desc
        ) = 1
    """
    config = bigquery.QueryJobConfig(
        query_parameters=[bigquery.ArrayQueryParameter("seasons", "INT64", seasons)]
    )
    rows = client.query(sql, job_config=config).result()
    return pl.DataFrame(
        [tuple(row.values()) for row in rows],
        schema={
            "player_id": pl.String,
            "game_id": pl.String,
            "season": pl.Int32,
            "_row_hash": pl.String,
            "_is_deleted": pl.Boolean,
        },
        orient="row",
    )


def load(client: bigquery.Client, df: pl.DataFrame, replace: bool) -> None:
    """Load as one job, so a run is stored completely or not at all."""
    config = bigquery.LoadJobConfig(source_format=bigquery.SourceFormat.PARQUET)
    if replace:
        config.write_disposition = "WRITE_TRUNCATE"
    else:
        config.write_disposition = "WRITE_APPEND"
        config.schema_update_options = ["ALLOW_FIELD_ADDITION"]
    buffer = io.BytesIO()
    df.write_parquet(buffer)
    buffer.seek(0)
    client.load_table_from_file(buffer, TABLE_ID, job_config=config).result()


def download(seasons: list[int] | bool) -> pl.DataFrame:
    df = nfl.load_player_stats(seasons=seasons)
    if df.is_empty():
        raise SystemExit("nflverse returned no rows. Nothing was loaded.")
    if df.select(KEY).is_duplicated().any():
        raise SystemExit("nflverse returned the same player-game twice. Nothing was loaded.")
    return add_row_hash(df)


def run(seasons: list[int] | bool | None = None, dry_run: bool = False) -> None:
    """seasons: a list, True for all seasons, or None for the current season."""
    client = bigquery.Client(project=PROJECT_ID)
    now = datetime.now(timezone.utc)

    if not is_tracked(client):
        print("First run: loading every season once to add the tracking columns.")
        df = download(True)
        batch = build_batch({"new": df}, now)
        if not dry_run:
            load(client, batch, replace=True)
        print(f"{'Would load' if dry_run else 'Loaded'} {batch.height:,} rows -> {TABLE_ID}")
        return

    current = download(seasons or [nfl.get_current_season()])
    loaded_seasons = sorted(current["season"].unique().to_list())
    changes = find_changes(current, fetch_latest(client, loaded_seasons))
    batch = build_batch(changes, now)

    print(f"Seasons {loaded_seasons[0]}-{loaded_seasons[-1]}: {current.height:,} rows checked")
    for kind, df in changes.items():
        weeks = ""
        if kind != "removed" and 0 < df.height:
            weeks = " in " + ", ".join(
                f"{s} week {w}" for s, w in df.select("season", "week").unique().sort("season", "week").rows()[:8]
            )
        print(f"  {kind}: {df.height:,}{weeks}")
    if batch.is_empty():
        print("Already up to date. Nothing loaded.")
        return
    if not dry_run:
        load(client, batch, replace=False)
    print(f"{'Would append' if dry_run else 'Appended'} {batch.height:,} rows -> {TABLE_ID}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--seasons", type=int, nargs="+", help="seasons to check")
    group.add_argument("--all", action="store_true", help="check every season")
    parser.add_argument("--dry-run", action="store_true", help="report changes without loading")
    args = parser.parse_args()
    run(True if args.all else args.seasons, args.dry_run)
