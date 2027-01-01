with source as (

    select * from {{ source('nflverse', 'player_stats') }}

),

-- The raw table is append-only: stat corrections arrive as a newer version of
-- the same player-game. Keep the most recent one.
latest as (

    {{ dbt_utils.deduplicate(
        relation='source',
        partition_by='player_id, game_id',
        order_by='_ingested_at desc'
    ) }}

)

select
    concat(player_id, '-', game_id) as player_game_id,
    player_id,
    game_id,
    cast(season as {{ dbt.type_int() }}) as season,
    cast(week as {{ dbt.type_int() }}) as week,
    season_type,
    coalesce(player_display_name, player_name) as player_name,
    position,
    position_group,
    team,
    opponent_team,
    cast(completions as {{ dbt.type_int() }}) as completions,
    cast(attempts as {{ dbt.type_int() }}) as attempts,
    cast(passing_yards as {{ dbt.type_int() }}) as passing_yards,
    cast(passing_tds as {{ dbt.type_int() }}) as passing_tds,
    cast(passing_interceptions as {{ dbt.type_int() }}) as passing_interceptions,
    cast(sacks_suffered as {{ dbt.type_int() }}) as sacks_suffered,
    cast(passing_2pt_conversions as {{ dbt.type_int() }}) as passing_2pt_conversions,
    cast(sack_fumbles_lost as {{ dbt.type_int() }}) as sack_fumbles_lost,
    cast(carries as {{ dbt.type_int() }}) as carries,
    cast(rushing_yards as {{ dbt.type_int() }}) as rushing_yards,
    cast(rushing_tds as {{ dbt.type_int() }}) as rushing_tds,
    cast(rushing_fumbles_lost as {{ dbt.type_int() }}) as rushing_fumbles_lost,
    cast(rushing_2pt_conversions as {{ dbt.type_int() }}) as rushing_2pt_conversions,
    cast(targets as {{ dbt.type_int() }}) as targets,
    cast(receptions as {{ dbt.type_int() }}) as receptions,
    cast(receiving_yards as {{ dbt.type_int() }}) as receiving_yards,
    cast(receiving_tds as {{ dbt.type_int() }}) as receiving_tds,
    cast(receiving_fumbles_lost as {{ dbt.type_int() }}) as receiving_fumbles_lost,
    cast(receiving_2pt_conversions as {{ dbt.type_int() }}) as receiving_2pt_conversions,
    cast(special_teams_tds as {{ dbt.type_int() }}) as special_teams_tds,
    cast(fg_made as {{ dbt.type_int() }}) as fg_made,
    cast(fg_att as {{ dbt.type_int() }}) as fg_att,
    cast(pat_made as {{ dbt.type_int() }}) as pat_made,
    cast(pat_att as {{ dbt.type_int() }}) as pat_att,
    target_share,
    air_yards_share,
    wopr,
    passing_epa,
    rushing_epa,
    receiving_epa,
    fantasy_points as fantasy_points_standard,
    fantasy_points_ppr,
    _ingested_at as ingested_at
from latest
where not _is_deleted
