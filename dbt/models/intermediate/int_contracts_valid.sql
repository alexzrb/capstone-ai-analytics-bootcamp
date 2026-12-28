{#-
  Contracts that passed all quarantine rules. Everything downstream builds on this model.
  Grain: one row per contract, same as int_contracts_corrected (minus quarantine).

  A contract is excluded when
    - the contract itself has a quarantine entry, or
    - any of its cash flows has a quarantine entry (propagation).
-#}

with contracts as (

    select
        *,
        coalesce(contract_id, '<missing>') || '|' || coalesce(source_system, '<missing>') as record_id
    from {{ ref('int_contracts_corrected') }}

),

quarantined_records as (

    select distinct record_id
    from {{ ref('int_dq_quarantine') }}
    where record_type = 'contract'

),

quarantined_contract_keys as (

    select distinct contract_id, source_system
    from {{ ref('int_dq_quarantine') }}
    where contract_id is not null and source_system is not null

)

select c.* exclude (record_id)
from contracts as c
left join quarantined_records as qr
    on c.record_id = qr.record_id
left join quarantined_contract_keys as qk
    on c.contract_id = qk.contract_id
   and c.source_system = qk.source_system
where qr.record_id is null
  and qk.contract_id is null
