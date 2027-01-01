{#-
  Customer dimension (PUBLISHED, feature 04). Grain: one row per customer of any
  published month. Incremental upsert on customer_id: a publish adds new customers and
  updates the attributes of existing ones; customers of earlier months stay.
  reporting_date = the last reporting month the customer was published with.
  Descriptive only (no sums, no rating): customer group, borrower type, country.
  Borrower type label: seed borrower_types, used as a dimension in the semantic view.

  Borrower type and country are delivered per contract. They are the same for all
  contracts of a customer (checked); if not, the most frequent value wins, then the
  one of the latest contract. assert_customer_single_borrower_type warns when a
  customer has more than one borrower type.
-#}

{{ config(
    materialized='incremental',
    incremental_strategy='merge',
    unique_key='customer_id',
    tags=['published'],
    pre_hook="{{ assert_release_final() }}"
) }}

with contracts as (

    select * from {{ ref('int_contracts_valid') }}
    where customer_id is not null

),

{%- for attr in ['customer_group_id', 'borrower_type_code', 'borrower_country_code'] %}

{{ attr }}_pick as (

    select customer_id, {{ attr }}
    from contracts
    where {{ attr }} is not null
    group by customer_id, {{ attr }}
    qualify row_number() over (
        partition by customer_id
        order by count(*) desc, max(start_date) desc nulls last, {{ attr }}
    ) = 1

),
{%- endfor %}

customers as (

    select customer_id, any_value(reporting_date) as reporting_date
    from contracts
    group by customer_id

)

select
    c.reporting_date,
    c.customer_id,
    g.customer_group_id,
    b.borrower_type_code,
    k.borrower_country_code
from customers as c
left join customer_group_id_pick     as g  on g.customer_id = c.customer_id
left join borrower_type_code_pick    as b  on b.customer_id = c.customer_id
left join borrower_country_code_pick as k  on k.customer_id = c.customer_id
