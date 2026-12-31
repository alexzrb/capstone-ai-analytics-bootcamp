{#-
  PDF vs system, per document and field.
  Grain: one row per PDF x field (contract_number, customer_number,
  financed_amount, monthly_installment, customer_rate, balloon_rv).

  System side: the VALIDATED contract the PDF is attached to (int_contracts_valid,
  approved corrections applied) and its valid cash flows. A PDF attached to a
  quarantined contract does not appear here (validated data only).
    financed_amount     = sales_price - down_payment
    monthly_installment = most frequent cash-flow amount of the contract
    balloon_rv          = balloon_residual_value (0 when none; the same on the PDF side)

  match_status: MATCH, ROUNDING (amounts only, small difference), DEVIATION,
  NOT_EXTRACTED (the PDF value is missing).
-#}

{%- set amt_match = var('pdf_amount_match_tolerance') -%}
{%- set amt_round = var('pdf_amount_rounding_tolerance') -%}
{%- set rate_match = var('pdf_rate_match_tolerance') -%}

with pdf as (

    select * from {{ ref('stg_pdf_extractions') }}

),

contracts as (

    select
        contract_id,
        source_system,
        customer_id,
        sales_price - coalesce(down_payment, 0)     as financed_amount,
        customer_rate,
        coalesce(balloon_residual_value, 0)         as balloon_rv
    from {{ ref('int_contracts_valid') }}

),

cashflows as (

    select
        contract_id,
        source_system,
        mode(cash_flow_amount)                      as monthly_installment
    from {{ ref('int_cashflows_valid') }}
    group by contract_id, source_system

),

base as (

    select pdf.*, c.customer_id,
           c.financed_amount  as sys_financed_amount,
           c.customer_rate    as sys_customer_rate,
           c.balloon_rv       as sys_balloon_rv,
           cf.monthly_installment as sys_monthly_installment
    from pdf
    join contracts as c
        on c.contract_id = pdf.attached_contract_id
       and c.source_system = pdf.attached_source_system
    left join cashflows as cf
        on cf.contract_id = pdf.attached_contract_id
       and cf.source_system = pdf.attached_source_system

),

fields as (

    select pdf_extraction_id, pdf_file, attached_contract_id, attached_source_system,
           'contract_number' as field_name, 'text' as field_type,
           attached_contract_id as system_text, contract_number as pdf_text,
           null::number(18, 4) as system_value, null::number(18, 4) as pdf_value
    from base
    union all
    select pdf_extraction_id, pdf_file, attached_contract_id, attached_source_system,
           'customer_number', 'text', customer_id, customer_number, null, null
    from base
    union all
    select pdf_extraction_id, pdf_file, attached_contract_id, attached_source_system,
           'financed_amount', 'amount', null, null, sys_financed_amount, financed_amount
    from base
    union all
    select pdf_extraction_id, pdf_file, attached_contract_id, attached_source_system,
           'monthly_installment', 'amount', null, null, sys_monthly_installment, monthly_installment
    from base
    union all
    select pdf_extraction_id, pdf_file, attached_contract_id, attached_source_system,
           'customer_rate', 'rate', null, null, sys_customer_rate, customer_rate
    from base
    union all
    select pdf_extraction_id, pdf_file, attached_contract_id, attached_source_system,
           'balloon_rv', 'amount', null, null, sys_balloon_rv, coalesce(balloon_rv, 0)
    from base

)

select
    *,
    abs(pdf_value - system_value)                                           as absolute_deviation,
    abs(pdf_value - system_value) / nullif(abs(system_value), 0)            as relative_deviation,
    case
        when field_type = 'text' then
            case when pdf_text is null then 'NOT_EXTRACTED'
                 when upper(trim(pdf_text)) = upper(trim(system_text)) then 'MATCH'
                 else 'DEVIATION' end
        when pdf_value is null then 'NOT_EXTRACTED'
        when field_type = 'rate' then
            iff(abs(pdf_value - system_value) <= {{ rate_match }}, 'MATCH', 'DEVIATION')
        when abs(pdf_value - system_value) <= {{ amt_match }} then 'MATCH'
        when abs(pdf_value - system_value) <= {{ amt_round }} then 'ROUNDING'
        else 'DEVIATION'
    end                                                                     as match_status
from fields
