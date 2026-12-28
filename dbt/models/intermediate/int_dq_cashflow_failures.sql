{#-
  All data-quality rule violations for cash flows.
  Grain: one row per cash flow x broken rule (x column for F02).
  Runs on int_cashflows_corrected, so approved corrections are taken into account.
  Rule definitions: seeds/dq_rules.csv.

  Implemented: F01 (no matching contract), F02 (date or amount empty or not parseable).
  F03 (date outside contract term) is defined but not yet implemented.
  Propagation to the contract happens in int_dq_quarantine.
-#}
{{ config(materialized = 'table') }}

{%- set mandatory_values = [
    ('cash_flow_date',   'cash_flow_date_raw'),
    ('cash_flow_amount', 'cash_flow_amount_raw'),
] %}

with cashflows as (

    select
        *,
        coalesce(contract_id, '<missing>')
            || '|' || coalesce(source_system, '<missing>')
            || '|' || coalesce(to_varchar(cash_flow_date, 'YYYY-MM-DD'), '<missing>')
            || '|' || cash_flow_seq                                  as record_id
    from {{ ref('int_cashflows_corrected') }}

),

contracts as (

    select distinct contract_id, source_system
    from {{ ref('int_contracts_corrected') }}

),

-- F01: cash flow has no matching contract
orphan as (

    select
        f.reporting_date, 'cashflow' as record_type, f.record_id, f.contract_id, f.source_system,
        'F01' as rule_id, 'contract_id' as column_name, f.contract_id::varchar as failed_value
    from cashflows as f
    left join contracts as c
        on f.contract_id = c.contract_id
       and f.source_system = c.source_system
    where c.contract_id is null

),

-- F02: cash-flow date or amount empty or not parseable (one row per affected column)
mandatory_value as (
{% for col, raw_col in mandatory_values %}
    select
        reporting_date, 'cashflow' as record_type, record_id, contract_id, source_system,
        'F02' as rule_id, '{{ col }}' as column_name, {{ raw_col }}::varchar as failed_value
    from cashflows
    where {{ col }} is null
    {% if not loop.last %}union all{% endif %}
{% endfor %}
)

select * from orphan
union all
select * from mandatory_value
