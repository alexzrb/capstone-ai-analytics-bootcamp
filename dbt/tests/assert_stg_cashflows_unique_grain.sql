-- Fails if a contract x source system x cash-flow date appears more than once.
-- If the source legitimately has several cash flows on one date (e.g. last
-- installment plus balloon), change the grain or aggregate in intermediate.
{{ config(severity = 'warn') }}

select
    contract_id,
    source_system,
    cash_flow_date,
    count(*) as row_count
from {{ ref('stg_cashflows') }}
group by 1, 2, 3
having count(*) > 1
