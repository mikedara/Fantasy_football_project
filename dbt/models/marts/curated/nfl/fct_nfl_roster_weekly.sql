{{ config(cluster_by=['season', 'player_id']) }}

select
    player_week_id,
    player_id,
    season,
    week,
    game_type,
    {{ is_final_regular_season_week('season', 'week', 'game_type') }} as is_final_regular_season_week,
    team,
    position as roster_position,
    depth_chart_position,
    jersey_number,
    years_of_experience,
    roster_status,
    coalesce(roster_status = 'ACT', false) as is_active
from {{ ref('stg_nflverse__rosters_weekly') }}
