{{ config(cluster_by=['season', 'player_id']) }}

with player_stats as (

    select
        *,
        {{ has_target_data('season') }} as has_target_data
    from {{ ref('stg_nflverse__player_stats') }}
    where player_id != '0'  -- team placeholder, not a player

)

select
    player_game_id,
    player_id,
    game_id,
    season,
    cast(concat(cast(season as {{ dbt.type_string() }}), '-01-01') as date) as season_start_date,
    week,
    season_type,
    {{ is_final_regular_season_week('season', 'week', 'season_type') }} as is_final_regular_season_week,
    team,
    opponent_team,
    completions,
    attempts,
    passing_yards,
    passing_tds,
    passing_interceptions,
    sacks_suffered,
    passing_2pt_conversions,
    sack_fumbles_lost,
    carries,
    rushing_yards,
    rushing_tds,
    rushing_fumbles_lost,
    rushing_2pt_conversions,
    case when has_target_data then targets end as targets,
    receptions,
    receiving_yards,
    receiving_tds,
    receiving_fumbles_lost,
    receiving_2pt_conversions,
    special_teams_tds,
    fg_made,
    fg_att,
    pat_made,
    pat_att,
    case when has_target_data then target_share end as target_share,
    case when has_target_data then air_yards_share end as air_yards_share,
    case when has_target_data then wopr end as wopr,
    passing_epa,
    rushing_epa,
    case when has_target_data then receiving_epa end as receiving_epa,
    coalesce(passing_epa, 0)
        + coalesce(rushing_epa, 0)
        + coalesce(case when has_target_data then receiving_epa end, 0) as total_epa,
    attempts + sacks_suffered as pass_plays,
    attempts + sacks_suffered + carries + case when has_target_data then targets else 0 end as plays,
    fantasy_points_standard,
    round(fantasy_points_standard + 0.5 * receptions, 2) as fantasy_points_half_ppr,
    fantasy_points_ppr,
    ingested_at
from player_stats
