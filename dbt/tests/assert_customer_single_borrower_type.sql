-- Each customer has one borrower type across its validated contracts (checked on the
-- source; only generated test contracts can differ). dim_customer picks the most
-- frequent, then the latest; this test warns so a real conflict does not go unnoticed.
{{ config(severity = 'warn') }}

select customer_id,
       count(distinct borrower_type_code)               as borrower_types,
       array_agg(distinct borrower_type_code)           as values_seen
from {{ ref('int_contracts_valid') }}
where customer_id is not null and borrower_type_code is not null
group by customer_id
having count(distinct borrower_type_code) > 1
