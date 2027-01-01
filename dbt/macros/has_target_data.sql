{#
    False from 2003 to 2008, when nflverse rarely names the target of an
    incomplete pass. Anything counted from targets is unusable in those seasons.
#}
{% macro has_target_data(season) -%}
    ({{ season }} not between 2003 and 2008)
{%- endmacro %}
