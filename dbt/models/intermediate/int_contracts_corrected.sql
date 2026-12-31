{#-
  Contracts after applying approved data-quality corrections.
  Grain: one row per contract, same as stg_contracts.

  Approved CORRECTION decisions (OPS.DQ_DECISIONS) replace the value of one
  column for one contract (contract_id x source_system). Raw data stays untouched.
  Corrections change values only; they never add or remove rows.
  Correctable columns: the coded columns (rules C01–C10) and the mandatory
  dates (rule C12). New dates are entered as YYYY-MM-DD.
-#}

{%- set code_columns = [
    'contract_status_code', 'financial_product_group_code', 'currency_code',
    'restructuring_flag', 'triggering_event_flag', 'rv_guarantee_flag',
    'borrower_type_code', 'brand_code', 'asset_type_segment_code', 'new_used_code',
] %}
{%- set date_columns = ['start_date', 'end_date'] %}
{%- set all_columns = code_columns + date_columns %}

with corrections as (

    select contract_id, source_system, column_name, new_value
    from {{ source('ops', 'dq_decisions') }}
    where decision_type = 'CORRECTION'
      and status = 'APPROVED'
      and contract_id is not null
      and source_system is not null
    qualify row_number() over (
        partition by contract_id, source_system, column_name order by decided_at desc
    ) = 1

),

pivoted as (

    select
        contract_id,
        source_system,
        {%- for col in all_columns %}
        max(case when column_name = '{{ col }}' then new_value end) as new_{{ col }}{{ "," if not loop.last }}
        {%- endfor %}
    from corrections
    group by 1, 2

)

select
    c.* exclude ({{ all_columns | join(', ') }}),
    {%- for col in code_columns %}
    coalesce(upper(trim(p.new_{{ col }})), c.{{ col }}) as {{ col }},
    {%- endfor %}
    {%- for col in date_columns %}
    coalesce(try_to_date(p.new_{{ col }}, 'YYYY-MM-DD'), c.{{ col }}) as {{ col }}{{ "," if not loop.last }}
    {%- endfor %}
from {{ ref('stg_contracts') }} as c
left join pivoted as p
    on c.contract_id = p.contract_id
   and c.source_system = p.source_system
