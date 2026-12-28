with source as (

    select * from {{ source('nflverse', 'rosters_weekly') }}
    -- a few raw rows have no player id and cannot be joined to anything
    where gsis_id is not null

),

-- 2002-2015 rosters can list a player-week twice under different statuses.
-- Keep one row, preferring active, then any status other than TRC/TRD/TRT.
deduplicated as (

    {{ dbt_utils.deduplicate(
        relation='source',
        partition_by='gsis_id, season, week',
        order_by="""
            case
                when status = 'ACT' then 1
                when status in ('TRC', 'TRD', 'TRT') then 3
                when status is null then 4
                else 2
            end,
            status,
            sportradar_id,
            rotowire_id
        """
    ) }}

)

select
    concat(
        gsis_id, '-', cast(season as {{ dbt.type_string() }}),
        '-', cast(week as {{ dbt.type_string() }})
    ) as player_week_id,
    gsis_id as player_id,
    cast(season as {{ dbt.type_int() }}) as season,
    cast(week as {{ dbt.type_int() }}) as week,
    game_type,
    -- older rosters use different codes from player_stats for the same team
    case team
        when 'ARZ' then 'ARI'
        when 'BLT' then 'BAL'
        when 'CLV' then 'CLE'
        when 'HST' then 'HOU'
        when 'OAK' then 'LV'
        when 'SD' then 'LAC'
        when 'SL' then 'LA'
        else team
    end as team,
    full_name as player_name,
    position,
    depth_chart_position,
    jersey_number,
    status as roster_status,
    cast(years_exp as {{ dbt.type_int() }}) as years_of_experience,
    sleeper_id,
    yahoo_id,
    espn_id
from deduplicated
