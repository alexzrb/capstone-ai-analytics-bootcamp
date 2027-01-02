{#-
  All data-quality rule violations for contracts.
  Grain: one row per contract x broken rule (x column for C11/C12).
  Runs on int_contracts_corrected, so approved corrections are taken into account.
  Rule definitions: seeds/dq_rules.csv.

  Implemented: C01–C10 (allowed values), C11 (key empty), C12 (mandatory date),
  C15 (duplicate key), C16 / C17 (dealer / customer number empty).
  C13 (date order) is defined but not yet implemented.
-#}
{{ config(materialized = 'table') }}

{%- set allowed_value_rules = [
    ('C01', 'contract_status_code',         'contract_statuses'),
    ('C02', 'financial_product_group_code', 'financial_product_groups'),
    ('C03', 'currency_code',                'currencies'),
    ('C04', 'restructuring_flag',           'restructuring_flags'),
    ('C05', 'triggering_event_flag',        'triggering_event_types'),
    ('C06', 'rv_guarantee_flag',            'rv_guarantee_types'),
    ('C07', 'borrower_type_code',           'borrower_types'),
    ('C08', 'brand_code',                   'brands'),
    ('C09', 'asset_type_segment_code',      'asset_type_segments'),
    ('C10', 'new_used_code',                'new_used_types'),
] %}

{%- set mandatory_values = [
    ('C16', 'dealer_id'),
    ('C17', 'customer_id'),
] %}

{%- set mandatory_dates = [
    ('start_date', 'StartDate'),
    ('end_date',   'EndDate'),
] %}

with contracts as (

    select
        *,
        coalesce(contract_id, '<missing>') || '|' || coalesce(source_system, '<missing>') as record_id
    from {{ ref('int_contracts_corrected') }}

),

-- original date text from RAW, only to show what could not be parsed (one row per key)
raw_dates as (

    select
        trim("CMSContractNumber") as contract_id,
        trim("SourceSystem")      as source_system,
        {%- for col, raw_col in mandatory_dates %}
        any_value("{{ raw_col }}") as raw_{{ col }}{{ "," if not loop.last }}
        {%- endfor %}
    from {{ source('raw', 'capstone_raw_contracts') }}
    group by 1, 2

),

-- C01–C10: value not in the reference seed
allowed_values as (
{% for rule_id, column, seed in allowed_value_rules %}
    {{ dq_allowed_values(rule_id, column, seed) }}
    {% if not loop.last %}union all{% endif %}
{% endfor %}
),

-- C11: contract number or source system empty
key_missing as (

    select reporting_date, 'contract' as record_type, record_id, contract_id, source_system,
           'C11' as rule_id, 'contract_id' as column_name, null::varchar as failed_value
    from contracts
    where contract_id is null or contract_id = ''

    union all

    select reporting_date, 'contract', record_id, contract_id, source_system,
           'C11', 'source_system', null::varchar
    from contracts
    where source_system is null or source_system = ''

),

-- C12: mandatory date empty or not parseable (one row per affected date column)
mandatory_date as (
{% for col, raw_col in mandatory_dates %}
    select
        c.reporting_date, 'contract' as record_type, c.record_id, c.contract_id, c.source_system,
        'C12' as rule_id, '{{ col }}' as column_name,
        r.raw_{{ col }}::varchar as failed_value
    from contracts as c
    left join raw_dates as r
        on c.contract_id = r.contract_id
       and c.source_system = r.source_system
    where c.{{ col }} is null
    {% if not loop.last %}union all{% endif %}
{% endfor %}
),

-- C16 / C17: mandatory number empty (dealer, customer); cannot be derived: ticket
mandatory_value as (
{% for rule_id, col in mandatory_values %}
    select reporting_date, 'contract' as record_type, record_id, contract_id, source_system,
           '{{ rule_id }}' as rule_id, '{{ col }}' as column_name, null::varchar as failed_value
    from contracts
    where {{ col }} is null or {{ col }} = ''
    {% if not loop.last %}union all{% endif %}
{% endfor %}
),

-- C15: contract number x source system occurs more than once (keys present only)
duplicate_key as (

    select
        reporting_date, 'contract' as record_type, record_id, contract_id, source_system,
        'C15' as rule_id, 'contract_id' as column_name,
        'occurs ' || count(*) || ' times' as failed_value
    from contracts
    where contract_id is not null and contract_id <> ''
      and source_system is not null and source_system <> ''
    group by reporting_date, record_id, contract_id, source_system
    having count(*) > 1

)

select * from allowed_values
union all
select * from key_missing
union all
select * from mandatory_date
union all
select * from mandatory_value
union all
select * from duplicate_key
