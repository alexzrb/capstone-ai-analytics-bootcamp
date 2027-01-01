{#- Technical helper of sv_contract_portfolio, not a dimension: one row per customer group, key only.
    The semantic view needs a table at this grain to aggregate per customer group for the Herfindahl index. -#}
{{ config(materialized='view', tags=['published']) }}

select distinct customer_group_id
from {{ ref('dim_customer') }}
where customer_group_id is not null
