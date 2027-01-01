{{ config(cluster_by=['season', 'player_id']) }}

-- Regular season only, without the final week: most fantasy championships are
-- played the week before.
with stat_games as (

    select * from {{ ref('fct_nfl_player_game') }}
    where season_type = 'REG' and not is_final_regular_season_week

),

team_games as (

    select distinct season, week, team, opponent_team
    from stat_games
    where team is not null

),

-- Games where the player was active, with or without a stat. Rosters only
-- separate gameday inactives from 2019 on, so earlier seasons count games with
-- a recorded stat instead. Joining to team_games leaves out byes and games
-- that have not been played yet.
active_games as (

    select
        rosters.player_id,
        rosters.season,
        rosters.week,
        rosters.team,
        team_games.opponent_team
    from {{ ref('fct_nfl_roster_weekly') }} as rosters
    inner join team_games
        on
            rosters.season = team_games.season
            and rosters.week = team_games.week
            and rosters.team = team_games.team
    where rosters.season >= 2019 and rosters.game_type = 'REG' and rosters.is_active

),

player_weeks as (

    select player_id, season, week, team, opponent_team from stat_games

    union all

    -- active, but no stat recorded
    select
        active_games.player_id,
        active_games.season,
        active_games.week,
        active_games.team,
        active_games.opponent_team
    from active_games
    left join stat_games
        on
            active_games.player_id = stat_games.player_id
            and active_games.season = stat_games.season
            and active_games.week = stat_games.week
    where stat_games.player_id is null

),

players as (

    select * from {{ ref('dim_nfl_players') }}

),

-- The player dimension only has today's position, so use the position each
-- player was listed at for most of that season.
roster_position_weeks as (

    select
        player_id,
        season,
        roster_position,
        count(*) as weeks
    from {{ ref('fct_nfl_roster_weekly') }}
    where roster_position is not null
    group by player_id, season, roster_position

),

season_positions as (

    {{ dbt_utils.deduplicate(
        relation='roster_position_weeks',
        partition_by='player_id, season',
        order_by='weeks desc, roster_position'
    ) }}

),

with_attributes as (

    select
        player_weeks.player_id,
        player_weeks.season,
        player_weeks.week,
        player_weeks.team,
        player_weeks.opponent_team,
        players.player_name,
        case
            when season_positions.roster_position in ('QB', 'WR', 'TE') then season_positions.roster_position
            when season_positions.roster_position in ('RB', 'FB') then 'RB'
            -- no roster that season (before 2002), or listed only as a returner
            when
                coalesce(season_positions.roster_position, 'KR') in ('KR', 'PR')
                and players.position_group in ('QB', 'RB', 'WR', 'TE')
                then players.position_group
        end as fantasy_position,
        stat_games.player_id is not null as has_stats,

        coalesce(stat_games.completions, 0) as completions,
        coalesce(stat_games.attempts, 0) as pass_attempts,
        coalesce(stat_games.passing_yards, 0) as passing_yards,
        coalesce(stat_games.passing_tds, 0) as passing_tds,
        coalesce(stat_games.passing_interceptions, 0) as interceptions,

        coalesce(stat_games.carries, 0) as carries,
        coalesce(stat_games.rushing_yards, 0) as rushing_yards,
        coalesce(stat_games.rushing_tds, 0) as rushing_tds,

        case when {{ has_target_data('player_weeks.season') }} then coalesce(stat_games.targets, 0) end as targets,
        coalesce(stat_games.receptions, 0) as receptions,
        coalesce(stat_games.receiving_yards, 0) as receiving_yards,
        coalesce(stat_games.receiving_tds, 0) as receiving_tds,

        coalesce(
            stat_games.sack_fumbles_lost + stat_games.rushing_fumbles_lost + stat_games.receiving_fumbles_lost, 0
        ) as fumbles_lost,

        round(coalesce(stat_games.fantasy_points_standard, 0), 2) as points_standard,
        round(coalesce(stat_games.fantasy_points_half_ppr, 0), 2) as points_half_ppr,
        round(coalesce(stat_games.fantasy_points_ppr, 0), 2) as points_ppr
    from player_weeks
    left join stat_games
        on
            player_weeks.player_id = stat_games.player_id
            and player_weeks.season = stat_games.season
            and player_weeks.week = stat_games.week
    left join players
        on player_weeks.player_id = players.player_id
    left join season_positions
        on
            player_weeks.player_id = season_positions.player_id
            and player_weeks.season = season_positions.season

)

select
    concat(
        player_id, '-', cast(season as {{ dbt.type_string() }}), '-', cast(week as {{ dbt.type_string() }})
    ) as player_week_id,
    player_id,
    season,
    cast(concat(cast(season as {{ dbt.type_string() }}), '-01-01') as date) as season_start_date,
    week,
    player_name,
    fantasy_position,
    team,
    opponent_team,
    has_stats,

    completions,
    pass_attempts,
    passing_yards,
    passing_tds,
    interceptions,
    carries,
    rushing_yards,
    rushing_tds,
    targets,
    receptions,
    receiving_yards,
    receiving_tds,
    fumbles_lost,

    points_standard,
    points_half_ppr,
    points_ppr
from with_attributes
where fantasy_position is not null
