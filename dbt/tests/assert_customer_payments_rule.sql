-- Customer payments rule (feature 11): customer_payments = instalments + balloon / RV,
-- nominal_margin = customer_payments - financed_amount. Returns contracts that break it.
select contract_key, total_instalments, balloon_residual_value, financed_amount,
       customer_payments, nominal_margin
from {{ ref('fct_contract') }}
where customer_payments <> total_instalments + coalesce(balloon_residual_value, 0)
   or nominal_margin    <> customer_payments - financed_amount
