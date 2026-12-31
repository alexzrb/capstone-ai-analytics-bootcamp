{#-
  Input of the document-check agent (PROJECT_SPEC 7.2).
  Grain: one row per validated contract with a PDF.

  Per field: system value, PDF value, deviation and status (from
  int_contract_reconciliation); the extraction signals; the restructuring
  fields. candidate_status sums it up:
    EXTRACTION_UNRELIABLE  the PDF could not be read reliably (checked first)
    DEVIATION              at least one field differs beyond rounding
    ROUNDING_ONLY          only rounding-sized differences
    MATCH                  everything matches
  The agent works on everything except MATCH.
-#}

{%- set amounts = ['financed_amount', 'monthly_installment', 'customer_rate', 'balloon_rv'] -%}
{%- set texts = ['contract_number', 'customer_number'] -%}

with rec as (

    select * from {{ ref('int_contract_reconciliation') }}

),

wide as (

    select
        pdf_extraction_id,
        pdf_file,
        attached_contract_id,
        attached_source_system,
        {%- for f in texts %}
        max(iff(field_name = '{{ f }}', system_text, null))          as system_{{ f }},
        max(iff(field_name = '{{ f }}', pdf_text, null))             as pdf_{{ f }},
        max(iff(field_name = '{{ f }}', match_status, null))         as {{ f }}_status,
        {%- endfor %}
        {%- for f in amounts %}
        max(iff(field_name = '{{ f }}', system_value, null))         as system_{{ f }},
        max(iff(field_name = '{{ f }}', pdf_value, null))            as pdf_{{ f }},
        max(iff(field_name = '{{ f }}', absolute_deviation, null))   as {{ f }}_abs_deviation,
        max(iff(field_name = '{{ f }}', relative_deviation, null))   as {{ f }}_rel_deviation,
        max(iff(field_name = '{{ f }}', match_status, null))         as {{ f }}_status,
        {%- endfor %}
        array_agg(iff(match_status = 'DEVIATION', field_name, null))
            within group (order by field_name)                       as deviation_fields,
        array_agg(iff(match_status = 'ROUNDING', field_name, null))
            within group (order by field_name)                       as rounding_fields,
        count_if(match_status = 'DEVIATION')                         as deviations,
        count_if(match_status = 'ROUNDING')                          as roundings
    from rec
    group by pdf_extraction_id, pdf_file, attached_contract_id, attached_source_system

)

select
    s.reporting_date,
    w.attached_contract_id                                          as contract_id,
    w.attached_source_system                                        as source_system,
    w.pdf_file,
    w.pdf_extraction_id,
    case
        when not s.extraction_reliable then 'EXTRACTION_UNRELIABLE'
        when w.deviations > 0          then 'DEVIATION'
        when w.roundings > 0           then 'ROUNDING_ONLY'
        else 'MATCH'
    end                                                             as candidate_status,
    w.deviation_fields,
    w.rounding_fields,

    -- extraction signals
    s.extraction_reliable,
    s.extraction_issue,
    s.missing_key_fields,
    s.low_score_fields,
    s.page_missing,
    s.pages,
    s.installment_consistent,
    s.installment_from_own_terms,

    -- fields: system vs PDF
    w.* exclude (pdf_extraction_id, pdf_file, attached_contract_id, attached_source_system,
                 deviation_fields, rounding_fields, deviations, roundings),

    -- context for the root cause
    c.financial_product_group_code,
    c.currency_code,
    c.restructuring_flag,
    c.number_of_restructurings,
    c.start_date,
    c.end_date
from wide as w
join {{ ref('int_pdf_extraction_signals') }} as s
    on s.pdf_extraction_id = w.pdf_extraction_id
join {{ ref('int_contracts_valid') }} as c
    on c.contract_id = w.attached_contract_id
   and c.source_system = w.attached_source_system
