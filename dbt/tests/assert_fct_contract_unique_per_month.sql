-- fct_contract keeps history per reporting month: a contract appears once per month.
select reporting_date, contract_key, count(*) as rows_per_month
from {{ ref('fct_contract') }}
group by reporting_date, contract_key
having count(*) > 1
