-- Completeness: every corrected record is either valid or excluded, none lost or duplicated.
-- excluded = corrected rows minus valid rows; it must equal the rows linked to quarantine.
with quarantined_keys as (
    select distinct contract_id, source_system
    from {{ ref('int_dq_quarantine') }}
),

quarantined_contract_records as (
    select distinct record_id
    from {{ ref('int_dq_quarantine') }}
    where record_type = 'contract'
),

quarantined_cashflow_records as (
    select distinct record_id
    from {{ ref('int_dq_quarantine') }}
    where record_type = 'cashflow'
),

contracts as (
    select
        (select count(*) from {{ ref('int_contracts_corrected') }}) as corrected_rows,
        (select count(*) from {{ ref('int_contracts_valid') }})     as valid_rows,
        (select count(*)
           from {{ ref('int_contracts_corrected') }} c
          where exists (select 1 from quarantined_keys q
                         where c.contract_id = q.contract_id and c.source_system = q.source_system)
             or (coalesce(c.contract_id, '<missing>') || '|' || coalesce(c.source_system, '<missing>'))
                in (select record_id from quarantined_contract_records)
        )                                                           as excluded_rows
),

cashflows as (
    select
        (select count(*) from {{ ref('int_cashflows_corrected') }}) as corrected_rows,
        (select count(*) from {{ ref('int_cashflows_valid') }})     as valid_rows,
        (select count(*)
           from {{ ref('int_cashflows_corrected') }} f
          where exists (select 1 from quarantined_keys q
                         where f.contract_id = q.contract_id and f.source_system = q.source_system)
             or (coalesce(f.contract_id, '<missing>')
                 || '|' || coalesce(f.source_system, '<missing>')
                 || '|' || coalesce(to_varchar(f.cash_flow_date, 'YYYY-MM-DD'), '<missing>')
                 || '|' || f.cash_flow_seq)
                in (select record_id from quarantined_cashflow_records)
        )                                                           as excluded_rows
)

select 'contracts' as entity, * from contracts where corrected_rows <> valid_rows + excluded_rows
union all
select 'cashflows', * from cashflows where corrected_rows <> valid_rows + excluded_rows
