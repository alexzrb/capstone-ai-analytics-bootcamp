{#-
  Approved data-quality exceptions: a quarantine item (contract x rule) is
  accepted as valid despite breaking the rule, decided by a person in the app.
  Grain: one row per item (latest approved decision wins).
-#}

select
    item_key,
    contract_key,
    rule_id,
    reason,
    decided_by   as approved_by,
    decided_at   as approved_at,
    valid_until
from {{ source('ops', 'dq_decisions') }}
where decision_type = 'EXCEPTION'
  and status = 'APPROVED'
qualify row_number() over (partition by item_key order by decided_at desc) = 1
