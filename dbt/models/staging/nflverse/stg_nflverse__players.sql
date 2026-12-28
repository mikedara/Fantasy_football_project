with source as (

    select * from {{ source('nflverse', 'players') }}

)

select
    gsis_id as player_id,
    display_name as player_name,
    first_name,
    last_name,
    position,
    position_group,
    latest_team,
    status,
    cast(birth_date as date) as birth_date,
    cast(height as {{ dbt.type_int() }}) as height_inches,
    cast(weight as {{ dbt.type_int() }}) as weight_lbs,
    college_name,
    cast(rookie_season as {{ dbt.type_int() }}) as rookie_season,
    cast(last_season as {{ dbt.type_int() }}) as last_season,
    cast(years_of_experience as {{ dbt.type_int() }}) as years_of_experience,
    cast(draft_year as {{ dbt.type_int() }}) as draft_year,
    cast(draft_round as {{ dbt.type_int() }}) as draft_round,
    cast(draft_pick as {{ dbt.type_int() }}) as draft_pick,
    draft_team,
    espn_id,
    pfr_id,
    pff_id
from source
