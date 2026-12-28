with players as (

    select * from {{ ref('stg_nflverse__players') }}

),

-- Players with stats but no nflverse player record. Adding them here means
-- every fact row has a matching player.
missing_players as (

    select
        stats.player_id,
        max(stats.player_name) as player_name
    from {{ ref('stg_nflverse__player_stats') }} as stats
    left join players
        on stats.player_id = players.player_id
    where
        players.player_id is null
        and stats.player_id != '0'  -- team placeholder, not a player
    group by stats.player_id

)

select
    player_id,
    player_name,
    first_name,
    last_name,
    position,
    position_group,
    latest_team,
    status as current_status,
    birth_date,
    height_inches,
    weight_lbs,
    college_name,
    rookie_season,
    last_season,
    years_of_experience,
    draft_year,
    draft_round,
    draft_pick,
    draft_team,
    espn_id,
    pfr_id,
    pff_id,
    false as is_missing_from_source
from players

union all

select
    player_id,
    player_name,
    {% for column in [
        'first_name', 'last_name', 'position', 'position_group', 'latest_team',
        'current_status', 'birth_date', 'height_inches', 'weight_lbs',
        'college_name', 'rookie_season', 'last_season', 'years_of_experience',
        'draft_year', 'draft_round', 'draft_pick', 'draft_team', 'espn_id',
        'pfr_id', 'pff_id'
    ] -%}
    null as {{ column }},
    {% endfor -%}
    true as is_missing_from_source
from missing_players
