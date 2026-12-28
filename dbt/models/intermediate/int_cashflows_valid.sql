{#-
  Cash flows that passed all quarantine rules and whose contract is not quarantined.
  Grain: one row per cash flow, same as int_cashflows_corrected (minus quarantine).

  A cash flow is excluded when
    - the cash flow itself has a quarantine entry, or
    - its contract (or any other cash flow of that contract) has one (propagation).
-#}

with cashflows as (

    select
        *,
        coalesce(contract_id, '<missing>')
            || '|' || coalesce(source_system, '<missing>')
            || '|' || coalesce(to_varchar(cash_flow_date, 'YYYY-MM-DD'), '<missing>')
            || '|' || cash_flow_seq as record_id
    from {{ ref('int_cashflows_corrected') }}

),

quarantined_records as (

    select distinct record_id
    from {{ ref('int_dq_quarantine') }}
    where record_type = 'cashflow'

),

quarantined_contract_keys as (

    select distinct contract_id, source_system
    from {{ ref('int_dq_quarantine') }}
    where contract_id is not null and source_system is not null

)

select f.* exclude (record_id)
from cashflows as f
left join quarantined_records as qr
    on f.record_id = qr.record_id
left join quarantined_contract_keys as qk
    on f.contract_id = qk.contract_id
   and f.source_system = qk.source_system
where qr.record_id is null
  and qk.contract_id is null
