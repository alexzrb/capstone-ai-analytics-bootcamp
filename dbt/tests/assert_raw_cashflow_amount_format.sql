{{ config(severity = 'warn') }}

-- Fails for every raw cash-flow amount that does not match the expected format:
-- optional minus, digits, optional comma + decimals, no thousands separator.
-- Such values would become NULL in stg_cashflows.
select
    "CMSContractNumber",
    "SourceSystem",
    "CashFlowDate",
    "CashFlowAmount"
from {{ source('raw', 'capstone_raw_cashflows') }}
where "CashFlowAmount" is not null
  and not regexp_like(trim("CashFlowAmount"), '{{ var("raw_amount_pattern") }}')
