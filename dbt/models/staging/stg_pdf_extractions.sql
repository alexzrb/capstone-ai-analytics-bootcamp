{#-
  Cortex extraction of the contract PDFs, typed.
  Grain: one row per PDF (latest successful DIRECT_PDF extraction).
  The PDF file name says which contract the document is attached to
  (<contract_id>_<source_system>.pdf); the extracted contract number says
  which contract the document actually is. NOT_FOUND and unparsable values
  become NULL; the raw answer is kept for the agent and for debugging.
-#}

with latest as (

    select *
    from {{ source('raw', 'pdf_extraction_raw') }}
    where method = 'DIRECT_PDF'
      and raw_result:error::varchar is null
    qualify row_number() over (partition by pdf_file order by extracted_at desc) = 1

),

answers as (

    select
        run_id,
        pdf_file,
        relative_path,
        extracted_at,
        raw_result,
        raw_result:response                         as r,
        raw_result:scoring:scores                   as s
    from latest

)

select
    {{ reporting_date() }}                                                       as reporting_date,
    md5(run_id || '|' || pdf_file)                                               as pdf_extraction_id,
    pdf_file,
    relative_path,
    split_part(pdf_file, '_', 1)                                                 as attached_contract_id,
    replace(split_part(pdf_file, '_', 2), '.pdf', '')                            as attached_source_system,

    nullif(trim(r:contract_number::varchar), 'NOT_FOUND')                        as contract_number,
    nullif(trim(r:source_system::varchar), 'NOT_FOUND')                          as source_system,
    nullif(trim(r:customer_number::varchar), 'NOT_FOUND')                        as customer_number,
    nullif(trim(r:vehicle_make::varchar), 'NOT_FOUND')                           as vehicle_make,
    nullif(trim(r:vehicle_type::varchar), 'NOT_FOUND')                           as vehicle_type,
    nullif(upper(trim(r:currency::varchar)), 'NOT_FOUND')                        as currency_code,
    try_to_decimal(nullif(trim(r:financed_amount::varchar), 'NOT_FOUND'), 18, 2)     as financed_amount,
    try_to_decimal(nullif(trim(r:monthly_installment::varchar), 'NOT_FOUND'), 18, 2) as monthly_installment,
    try_to_decimal(nullif(trim(r:customer_rate::varchar), 'NOT_FOUND'), 9, 4)        as customer_rate,
    try_to_decimal(nullif(trim(r:balloon_rv::varchar), 'NOT_FOUND'), 18, 2)          as balloon_rv,
    try_to_number(nullif(trim(r:term_months::varchar), 'NOT_FOUND'))                 as term_months,
    try_to_date(nullif(trim(r:first_payment_date::varchar), 'NOT_FOUND'), 'YYYY-MM-DD') as first_payment_date,

    s:contract_number:score::float                                               as contract_number_score,
    s:customer_number:score::float                                               as customer_number_score,
    s:financed_amount:score::float                                               as financed_amount_score,
    s:monthly_installment:score::float                                           as monthly_installment_score,
    s:customer_rate:score::float                                                 as customer_rate_score,
    s:balloon_rv:score::float                                                    as balloon_rv_score,

    r                                                                            as raw_response,
    run_id                                                                       as extraction_run_id,
    extracted_at
from answers
