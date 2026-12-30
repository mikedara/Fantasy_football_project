-- The previous-season columns must match the player's own row for the season
-- before, and be null when there is no such row.
with player_seasons as (

    select * from {{ ref('con_fantasy_football_player_season') }}

)

select
    player_seasons.player_season_id,
    player_seasons.previous_points_per_game_ppr,
    season_before.points_per_game_ppr as expected_previous_points_per_game_ppr,
    player_seasons.previous_games_with_stats,
    season_before.games_with_stats as expected_previous_games_with_stats,
    player_seasons.points_per_game_change_ppr
from player_seasons
left join player_seasons as season_before
    on
        player_seasons.player_id = season_before.player_id
        and player_seasons.season = season_before.season + 1
where
    coalesce(player_seasons.previous_points_per_game_ppr, -999) != coalesce(season_before.points_per_game_ppr, -999)
    or coalesce(player_seasons.previous_games_with_stats, -999) != coalesce(season_before.games_with_stats, -999)
    or (player_seasons.points_per_game_change_ppr is null) != (season_before.player_id is null)
