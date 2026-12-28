{#
    True for the last week of the regular season, which most fantasy leagues
    skip. The regular season has had 18 weeks since 2021 and 17 before that.
    Update this if the NFL changes the length of the season again.
#}
{% macro is_final_regular_season_week(season, week, game_type) -%}
    ({{ game_type }} = 'REG' and {{ week }} = case when {{ season }} >= 2021 then 18 else 17 end)
{%- endmacro %}
