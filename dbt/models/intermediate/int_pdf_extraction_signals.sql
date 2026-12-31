{#-
  Can the extraction of a PDF be trusted? One row per PDF.

  Unreliable when (feature 03, decisions 2026-12-31)
    - a key field (contract number, financed amount, instalment, rate) is missing, or
    - a key field has a Cortex score below var pdf_min_score, or
    - the document has fewer pages than the template (var pdf_expected_pages).
  Text length is not used: the old template is shorter and poor scans have normal length.

  installment_consistent: does the PDF instalment follow from the PDF's own
  terms (annuity of financed amount, balloon, rate, term)? A consistent document
  that differs from the system points to the system side; NULL = not computable.
-#}

{%- set min_score = var('pdf_min_score') -%}

with e as (

    select * from {{ ref('stg_pdf_extractions') }}

),

joined as (

    select
        e.*,
        p.pages,
        p.characters,
        e.customer_rate / 1200                       as monthly_rate,
        coalesce(e.balloon_rv, 0)                    as balloon_or_zero
    from e
    left join {{ ref('stg_pdf_parses') }} as p
        on p.pdf_file = e.pdf_file

),

signals as (

    select
        *,
        array_construct_compact(
            iff(contract_number is null,     'contract_number', null),
            iff(financed_amount is null,     'financed_amount', null),
            iff(monthly_installment is null, 'monthly_installment', null),
            iff(customer_rate is null,       'customer_rate', null)
        )                                                                   as missing_key_fields,
        array_construct_compact(
            iff(coalesce(contract_number_score, 0)     < {{ min_score }}, 'contract_number', null),
            iff(coalesce(financed_amount_score, 0)     < {{ min_score }}, 'financed_amount', null),
            iff(coalesce(monthly_installment_score, 0) < {{ min_score }}, 'monthly_installment', null),
            iff(coalesce(customer_rate_score, 0)       < {{ min_score }}, 'customer_rate', null)
        )                                                                   as low_score_fields,
        coalesce(pages, 0) < {{ var('pdf_expected_pages') }}                as page_missing,
        case
            when financed_amount is null or customer_rate is null or nullif(term_months, 0) is null then null
            when monthly_rate = 0 then (financed_amount - balloon_or_zero) / term_months
            else (financed_amount - balloon_or_zero / power(1 + monthly_rate, term_months))
                 * monthly_rate / (1 - power(1 + monthly_rate, -term_months))
        end                                                                 as installment_from_own_terms
    from joined

)

select
    reporting_date,
    pdf_extraction_id,
    pdf_file,
    attached_contract_id,
    attached_source_system,
    pages,
    characters,
    missing_key_fields,
    low_score_fields,
    page_missing,
    round(installment_from_own_terms, 2)                                    as installment_from_own_terms,
    case
        when installment_from_own_terms is null or monthly_installment is null then null
        else abs(monthly_installment - installment_from_own_terms)
             <= {{ var('pdf_installment_consistency_tolerance') }}
    end                                                                     as installment_consistent,
    array_size(missing_key_fields) = 0
        and array_size(low_score_fields) = 0
        and not page_missing                                                as extraction_reliable,
    nullif(array_to_string(array_construct_compact(
        iff(array_size(missing_key_fields) > 0, 'missing: ' || array_to_string(missing_key_fields, ', '), null),
        iff(array_size(low_score_fields) > 0, 'low score: ' || array_to_string(low_score_fields, ', '), null),
        iff(page_missing, 'pages: ' || coalesce(pages, 0) || ' of {{ var("pdf_expected_pages") }}', null)
    ), '; '), '')                                                           as extraction_issue
from signals
