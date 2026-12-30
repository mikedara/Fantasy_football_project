-- One row per day. Sport-neutral, and the time spine for the semantic layer.
with days as (

    {{ dbt.date_spine(
        datepart='day',
        start_date="cast('1999-01-01' as date)",
        end_date="cast('2041-01-01' as date)"
    ) }}

)

select
    cast(date_day as date) as date_day
from days
