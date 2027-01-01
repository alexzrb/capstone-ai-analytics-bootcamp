-- Exposure rule (feature 07): active contracts = book value + overdue;
-- inactive contracts = overdue only. Returns contracts that break it.
select contract_key, contract_status_code, net_book_value, delinquent_amount, exposure
from {{ ref('fct_contract') }}
where exposure <> case
        when contract_status_code = '0' then coalesce(net_book_value, 0) + coalesce(delinquent_amount, 0)
        else coalesce(delinquent_amount, 0)
    end
