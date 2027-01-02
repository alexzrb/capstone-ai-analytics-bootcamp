{#-
  Contract fact (PUBLISHED, feature 04). Grain: one row per validated contract
  (contract_id x source_system) per reporting month. Written only by
  `dbt build --select tag:published`, and only when the reporting date has a FINAL
  release (guard assert_release_final). Incremental delete+insert on reporting_date:
  publishing a month replaces that month, earlier months stay (history). Built on int_contracts_valid, so quarantined
  contracts are not included and approved corrections are applied.

  Measures are additive per contract; sums per customer, group or borrower type
  are computed in the semantic view (feature 07), not here.
    exposure = net_book_value + delinquent_amount for active contracts (status 0),
               delinquent_amount only for inactive ones (their delivered book value
               is not reliable). Amounts in contract currency, summed across
               currencies without conversion: known simplification.
  Customer payments (feature 11): instalments from the cash flow file (full schedule,
  summed per contract) + balloon / residual value from the contract file, against the
  financed amount (sales price - down payment). Every contract here has a complete,
  valid schedule: contracts with a quarantined cash flow are not in int_contracts_valid.
  Rating and score stay here: they belong to the contract (signing date), not to
  the customer.
  Codes only: their labels live in the code-list seeds (contract_statuses,
  financial_product_groups, asset_type_segments, new_used_types), which the
  semantic view uses as dimensions; product type (financing / leasing) is defined there too.
-#}

{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key='reporting_date',
    on_schema_change='append_new_columns',
    tags=['published'],
    pre_hook="{{ assert_release_final() }}"
) }}

with contracts as (

    select * from {{ ref('int_contracts_valid') }}

),

instalments as (

    select
        contract_id,
        source_system,
        sum(cash_flow_amount) as total_instalments
    from {{ ref('int_cashflows_valid') }}
    group by contract_id, source_system

)

select
    -- keys
    c.reporting_date,
    c.contract_id || '|' || c.source_system                         as contract_key,
    c.contract_id,
    c.source_system,
    c.customer_id,
    c.dealer_id,

    -- contract attributes (codes; labels come from the seeds in the semantic view)
    c.contract_status_code,
    c.financial_product_group_code,
    c.currency_code,
    c.brand_code,
    c.asset_type_segment_code,
    c.new_used_code,
    c.rv_guarantee_flag,
    c.restructuring_flag,
    c.number_of_restructurings,
    c.triggering_event_flag,

    -- risk at contract level
    c.rating_code,
    c.score,
    c.risk_scorecard,
    c.probability_of_default,
    c.loss_given_default,
    c.delinquent_days,

    -- dates
    c.start_date,
    c.end_date,
    c.acquisition_date,
    year(c.start_date)                                              as start_year,
    year(c.end_date)                                                as end_year,
    greatest(datediff(month, c.reporting_date, c.end_date), 0)      as remaining_term_months,
    case
        when c.end_date <= c.reporting_date                           then 'matured'
        when datediff(month, c.reporting_date, c.end_date) <= 12      then 'within 12 months'
        when datediff(month, c.reporting_date, c.end_date) <= 36      then '1-3 years'
        else 'over 3 years'
    end                                                             as maturity_bucket,

    -- measures
    c.sales_price,
    c.down_payment,
    c.sales_price - coalesce(c.down_payment, 0)                     as financed_amount,
    c.balloon_residual_value,
    c.customer_rate,
    c.net_book_value,
    c.delinquent_amount,
    -- exposure: active = book value + overdue; inactive = overdue only (their delivered
    -- book value is not reliable, the contract has ended)
    case
        when c.contract_status_code = '0'
            then coalesce(c.net_book_value, 0) + coalesce(c.delinquent_amount, 0)
        else coalesce(c.delinquent_amount, 0)
    end                                                             as exposure,

    -- customer payments (feature 11)
    coalesce(i.total_instalments, 0)                                as total_instalments,
    coalesce(i.total_instalments, 0) + coalesce(c.balloon_residual_value, 0)
                                                                    as customer_payments,
    coalesce(i.total_instalments, 0) + coalesce(c.balloon_residual_value, 0)
        - (c.sales_price - coalesce(c.down_payment, 0))             as nominal_margin

from contracts as c
left join instalments as i
    on c.contract_id = i.contract_id
   and c.source_system = i.source_system
