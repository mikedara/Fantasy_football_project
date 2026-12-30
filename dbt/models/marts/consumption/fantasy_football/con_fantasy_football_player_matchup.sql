{{ config(cluster_by=['season', 'player_id']) }}

with player_weeks as (

    select * from {{ ref('con_fantasy_football_player_week') }}
    where opponent_team is not null

),

defense_games as (

    select distinct season, week, opponent_team as defense
    from player_weeks

),

positions as (

    select distinct fantasy_position from player_weeks

),

-- Full PPR points each defense allowed to each position, game by game. A game
-- where a position did nothing counts as zero.
allowed_by_game as (

    select
        defense_games.season,
        defense_games.week,
        defense_games.defense,
        positions.fantasy_position,
        coalesce(sum(player_weeks.points_ppr), 0) as points_allowed
    from defense_games
    cross join positions
    left join player_weeks
        on
            defense_games.season = player_weeks.season
            and defense_games.week = player_weeks.week
            and defense_games.defense = player_weeks.opponent_team
            and positions.fantasy_position = player_weeks.fantasy_position
    group by
        defense_games.season,
        defense_games.week,
        defense_games.defense,
        positions.fantasy_position

),

allowed_by_season as (

    select
        season,
        defense,
        fantasy_position,
        count(*) as defense_games,
        sum(points_allowed) as points_allowed
    from allowed_by_game
    group by season, defense, fantasy_position

),

league_average as (

    select
        season,
        fantasy_position,
        avg(points_allowed / defense_games) as points_allowed_per_game
    from allowed_by_season
    group by season, fantasy_position

),

-- Rate each opponent on its games against everyone else. Otherwise a player's
-- own big game would make the defense he faced look weak.
matchups as (

    select
        player_weeks.player_week_id,
        player_weeks.player_id,
        player_weeks.season,
        player_weeks.week,
        player_weeks.player_name,
        player_weeks.fantasy_position,
        player_weeks.team,
        player_weeks.opponent_team,
        player_weeks.points_ppr,
        (
            allowed_by_season.points_allowed
            - sum(allowed_by_game.points_allowed) over (
                partition by player_weeks.player_id, player_weeks.season, player_weeks.opponent_team
            )
        ) / nullif(
            allowed_by_season.defense_games
            - count(*) over (
                partition by player_weeks.player_id, player_weeks.season, player_weeks.opponent_team
            ), 0
        ) as opponent_points_allowed,
        league_average.points_allowed_per_game as league_points_allowed
    from player_weeks
    inner join allowed_by_game
        on
            player_weeks.season = allowed_by_game.season
            and player_weeks.week = allowed_by_game.week
            and player_weeks.opponent_team = allowed_by_game.defense
            and player_weeks.fantasy_position = allowed_by_game.fantasy_position
    inner join allowed_by_season
        on
            player_weeks.season = allowed_by_season.season
            and player_weeks.opponent_team = allowed_by_season.defense
            and player_weeks.fantasy_position = allowed_by_season.fantasy_position
    inner join league_average
        on
            player_weeks.season = league_average.season
            and player_weeks.fantasy_position = league_average.fantasy_position

)

select
    player_week_id,
    player_id,
    season,
    week,
    player_name,
    fantasy_position,
    team,
    opponent_team,
    points_ppr,
    round(opponent_points_allowed, 2) as opponent_points_allowed,
    round(league_points_allowed, 2) as league_points_allowed,
    round(opponent_points_allowed - league_points_allowed, 2) as matchup_ease,
    opponent_points_allowed > league_points_allowed as is_easier_opponent
from matchups
