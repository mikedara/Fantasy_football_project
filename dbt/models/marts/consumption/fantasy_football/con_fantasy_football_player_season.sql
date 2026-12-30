{% set scoring_formats = ['standard', 'half_ppr', 'ppr'] %}

-- Regular season only, without the final week: most fantasy championships are
-- played the week before.
with stat_games as (

    select * from {{ ref('fct_nfl_player_game') }}
    where season_type = 'REG' and not is_final_regular_season_week

),

team_games as (

    select distinct season, week, team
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
        rosters.team
    from {{ ref('fct_nfl_roster_weekly') }} as rosters
    inner join team_games
        on
            rosters.season = team_games.season
            and rosters.week = team_games.week
            and rosters.team = team_games.team
    where rosters.season >= 2019 and rosters.game_type = 'REG' and rosters.is_active

),

player_weeks as (

    select player_id, season, week, team from stat_games

    union all

    -- active, but no stat recorded
    select
        active_games.player_id,
        active_games.season,
        active_games.week,
        active_games.team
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

season_totals as (

    select
        player_weeks.player_id,
        player_weeks.season,
        max_by(player_weeks.team, player_weeks.week) as team,
        count(distinct player_weeks.team) as teams_played_for,
        count(*) as games,
        count(stat_games.player_id) as games_with_stats,

        coalesce(sum(completions), 0) as completions,
        coalesce(sum(attempts), 0) as pass_attempts,
        coalesce(sum(passing_yards), 0) as passing_yards,
        coalesce(sum(passing_tds), 0) as passing_tds,
        coalesce(sum(passing_interceptions), 0) as interceptions,

        coalesce(sum(carries), 0) as carries,
        coalesce(sum(rushing_yards), 0) as rushing_yards,
        coalesce(sum(rushing_tds), 0) as rushing_tds,

        coalesce(sum(targets), 0) as targets,
        coalesce(sum(receptions), 0) as receptions,
        coalesce(sum(receiving_yards), 0) as receiving_yards,
        coalesce(sum(receiving_tds), 0) as receiving_tds,

        coalesce(sum(sack_fumbles_lost + rushing_fumbles_lost + receiving_fumbles_lost), 0) as fumbles_lost,

        round(coalesce(sum(fantasy_points_standard), 0), 2) as points_standard,
        round(coalesce(sum(fantasy_points_half_ppr), 0), 2) as points_half_ppr,
        round(coalesce(sum(fantasy_points_ppr), 0), 2) as points_ppr
    from player_weeks
    left join stat_games
        on
            player_weeks.player_id = stat_games.player_id
            and player_weeks.season = stat_games.season
            and player_weeks.week = stat_games.week
    group by player_weeks.player_id, player_weeks.season

),

with_attributes as (

    select
        season_totals.*,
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
        -- age on September 1 of the season
        season_totals.season - extract(year from players.birth_date)
        - case
            when
                extract(month from players.birth_date) > 9
                or (extract(month from players.birth_date) = 9 and extract(day from players.birth_date) > 1)
                then 1
            else 0
        end as age,
        season_totals.season - players.rookie_season as years_in_league
    from season_totals
    left join players
        on season_totals.player_id = players.player_id
    left join season_positions
        on
            season_totals.player_id = season_positions.player_id
            and season_totals.season = season_positions.season

),

player_seasons as (

    select
        concat(player_id, '-', cast(season as {{ dbt.type_string() }})) as player_season_id,
        player_id,
        season,
        player_name,
        fantasy_position,
        team,
        teams_played_for,
        age,
        years_in_league,
        years_in_league = 0 as is_rookie,
        games,
        games_with_stats,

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
        points_ppr,
        {% for scoring in scoring_formats -%}
        round(points_{{ scoring }} / games, 2) as points_per_game_{{ scoring }},
        {% endfor %}
        {% for scoring in scoring_formats -%}
        rank() over (
            partition by season, fantasy_position order by points_{{ scoring }} desc
        ) as total_points_rank_{{ scoring }},
        rank() over (
            partition by season, fantasy_position order by points_{{ scoring }} / games desc
        ) as points_per_game_rank_{{ scoring }}{{ ',' if not loop.last }}
        {% endfor -%}
    from with_attributes
    where fantasy_position is not null

),

-- Only the season right before counts as previous. A player who missed a full
-- season gets null rather than a comparison with an older year.
with_previous_season as (

    select
        *,
        case
            when lag(season) over (partition by player_id order by season) = season - 1
                then lag(points_per_game_ppr) over (partition by player_id order by season)
        end as previous_points_per_game_ppr,
        case
            when lag(season) over (partition by player_id order by season) = season - 1
                then lag(games_with_stats) over (partition by player_id order by season)
        end as previous_games_with_stats
    from player_seasons

)

select
    *,
    round(points_per_game_ppr - previous_points_per_game_ppr, 2) as points_per_game_change_ppr
from with_previous_season
