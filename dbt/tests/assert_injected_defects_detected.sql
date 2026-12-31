-- Ground-truth check for the test delivery: every injected defect in
-- seeds/dq_expected_defects.csv must be found by its expected rule,
-- unless it has an approved correction (then the rule no longer fires,
-- which is the intended effect of the correction).
-- Returns the defects that were neither detected nor corrected.
-- Passes trivially when the test delivery is not loaded (no TEST- contracts).
with test_loaded as (
    select count(*) as n
    from {{ ref('stg_contracts') }}
    where contract_id like 'TEST-%'
),

failures as (
    select rule_id, contract_id, source_system from {{ ref('int_dq_contract_failures') }}
    union all
    select rule_id, contract_id, source_system from {{ ref('int_dq_cashflow_failures') }}
),

corrected as (
    select distinct rule_id, contract_id, source_system
    from {{ source('ops', 'dq_decisions') }}
    where decision_type = 'CORRECTION'
      and status = 'APPROVED'
)

select e.*
from {{ ref('dq_expected_defects') }} as e
cross join test_loaded as t
where t.n > 0
  and not exists (
      select 1
      from failures as f
      where f.rule_id = e.rule_id
        and equal_null(f.contract_id, e.contract_id)
        and equal_null(f.source_system, e.source_system)
  )
  and not exists (
      select 1
      from corrected as c
      where c.rule_id = e.rule_id
        and equal_null(c.contract_id, e.contract_id)
        and equal_null(c.source_system, e.source_system)
  )
