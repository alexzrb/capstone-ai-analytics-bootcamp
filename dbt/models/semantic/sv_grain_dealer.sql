{#- Technical helper of sv_contract_portfolio, not a dimension: one row per dealer, key only.
    The semantic view needs a table at this grain to aggregate per dealer for the Herfindahl index. -#}
{{ config(materialized='view', tags=['published']) }}

select distinct dealer_id
from {{ ref('fct_contract') }}
where dealer_id is not null
