-- Safety net: no contract with a quarantine entry may appear in the valid models,
-- neither as a contract nor through one of its cash flows.
with quarantined as (
    select distinct contract_id, source_system
    from {{ ref('int_dq_quarantine') }}
    where contract_id is not null and source_system is not null
)

select 'contract' as entity, v.contract_id, v.source_system
from {{ ref('int_contracts_valid') }} as v
inner join quarantined as q
    on v.contract_id = q.contract_id and v.source_system = q.source_system

union all

select 'cashflow', v.contract_id, v.source_system
from {{ ref('int_cashflows_valid') }} as v
inner join quarantined as q
    on v.contract_id = q.contract_id and v.source_system = q.source_system
