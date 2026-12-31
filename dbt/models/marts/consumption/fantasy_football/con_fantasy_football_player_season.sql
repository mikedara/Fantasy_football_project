{% set scoring_formats = ['standard', 'half_ppr', 'ppr'] %}

-- The weekly model decides which games count and each player's position.
with season_totals as (

    select
        player_id,
        season,
        max(player_name) as player_name,
        max(fantasy_position) as fantasy_position,
        max_by(team, week) as team,
        count(distinct team) as teams_played_for,
        count(*) as games,
        sum(case when has_stats then 1 else 0 end) as games_with_stats,

        sum(completions) as completions,
        sum(pass_attempts) as pass_attempts,
        sum(passing_yards) as passing_yards,
        sum(passing_tds) as passing_tds,
        sum(interceptions) as interceptions,

        sum(carries) as carries,
        sum(rushing_yards) as rushing_yards,
        sum(rushing_tds) as rushing_tds,

        sum(targets) as targets,
        sum(receptions) as receptions,
        sum(receiving_yards) as receiving_yards,
        sum(receiving_tds) as receiving_tds,

        sum(fumbles_lost) as fumbles_lost,

        round(sum(points_standard), 2) as points_standard,
        round(sum(points_half_ppr), 2) as points_half_ppr,
        round(sum(points_ppr), 2) as points_ppr
    from {{ ref('con_fantasy_football_player_week') }}
    group by player_id, season

),

players as (

    select * from {{ ref('dim_nfl_players') }}

),

with_attributes as (

    select
        season_totals.*,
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

),

schedules as (

    select
        player_id,
        season,
        round(avg(matchup_ease), 2) as schedule_ease_ppr,
        sum(case when is_easier_opponent then 1 else 0 end) as easier_matchups,
        sum(case when is_easier_opponent then 0 else 1 end) as tougher_matchups,
        round(avg(case when is_easier_opponent then points_ppr end), 2) as points_per_game_easier_ppr,
        round(avg(case when not is_easier_opponent then points_ppr end), 2) as points_per_game_tougher_ppr
    from {{ ref('con_fantasy_football_player_matchup') }}
    group by player_id, season

)

select
    with_previous_season.*,
    round(
        with_previous_season.points_per_game_ppr - with_previous_season.previous_points_per_game_ppr, 2
    ) as points_per_game_change_ppr,
    schedules.schedule_ease_ppr,
    schedules.easier_matchups,
    schedules.tougher_matchups,
    schedules.points_per_game_easier_ppr,
    schedules.points_per_game_tougher_ppr,
    round(
        schedules.points_per_game_easier_ppr - schedules.points_per_game_tougher_ppr, 2
    ) as easier_minus_tougher_ppr
from with_previous_season
left join schedules
    on
        with_previous_season.player_id = schedules.player_id
        and with_previous_season.season = schedules.season
