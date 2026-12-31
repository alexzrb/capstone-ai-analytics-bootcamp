{#-
  Records held back from downstream models because they break a quarantine rule.
  Grain: one row per record x broken rule (a record can appear several times).
  Stores IDs, rule and failed value only; the full record is in the corrected models.

  - Combines contract and cash-flow failures.
  - Keeps only rules with action = 'quarantine' (see seeds/dq_rules.csv).
  - Skips approved, still valid exceptions (int_dq_exceptions).
  - item_key (contract x rule) is the unit a person decides on in the app.
  - Every row carries contract_id: a cash-flow failure therefore also marks its
    contract, and the valid models exclude a contract together with all its
    cash flows (propagation in both directions).
-#}
{{ config(materialized = 'table') }}

with failures as (

    select * from {{ ref('int_dq_contract_failures') }}
    union all
    select * from {{ ref('int_dq_cashflow_failures') }}

),

rules as (

    select rule_id, description as rule_description, action
    from {{ ref('dq_rules') }}

),

keyed as (

    select
        *,
        {{ contract_key() }}                       as contract_key,
        {{ contract_key() }} || '#' || rule_id     as item_key
    from failures

),

exceptions as (

    select item_key
    from {{ ref('int_dq_exceptions') }}
    where valid_until is null or valid_until >= {{ reporting_date() }}

)

select
    f.reporting_date,
    f.item_key,
    f.contract_key,
    f.record_type,
    f.record_id,
    f.contract_id,
    f.source_system,
    f.rule_id,
    r.rule_description,
    f.column_name,
    f.failed_value,
    current_timestamp()::timestamp_ntz as detected_at
from keyed as f
inner join rules as r
    on f.rule_id = r.rule_id
left join exceptions as e
    on f.item_key = e.item_key
where r.action = 'quarantine'
  and e.item_key is null
