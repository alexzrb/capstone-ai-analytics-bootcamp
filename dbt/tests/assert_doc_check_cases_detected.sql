-- Ground-truth check for the contract PDFs (feature 03, task 7): every planted
-- case must show up in mart_doc_check_candidates the way the pipeline should see it.
-- Returns the cases that do not. Passes trivially when no PDF has been extracted.
--   clean_match, clean_scan        -> MATCH
--   rounding_difference            -> ROUNDING_ONLY (instalment)
--   keyed_wrong_amount/rate/balloon-> DEVIATION on that field, extraction reliable
--   explained_by_restructuring     -> DEVIATION on the instalment, restructuring flag Y
--   wrong_document                 -> DEVIATION on the contract number
--   poor_scan, field_cut_off,
--   page_missing                   -> EXTRACTION_UNRELIABLE
with extracted as (
    select count(*) as n from {{ ref('stg_pdf_extractions') }}
),

checks as (
    select
        g.pdf_file,
        g.defect_type,
        m.candidate_status,
        m.deviation_fields,
        m.rounding_fields,
        m.restructuring_flag,
        case g.defect_type
            when 'clean_match'                then m.candidate_status = 'MATCH'
            when 'clean_scan'                 then m.candidate_status = 'MATCH'
            when 'rounding_difference'        then m.candidate_status = 'ROUNDING_ONLY'
                                                   and array_contains('monthly_installment'::variant, m.rounding_fields)
            when 'keyed_wrong_amount'         then m.candidate_status = 'DEVIATION'
                                                   and array_contains('financed_amount'::variant, m.deviation_fields)
            when 'keyed_wrong_rate'           then m.candidate_status = 'DEVIATION'
                                                   and array_contains('customer_rate'::variant, m.deviation_fields)
            when 'keyed_wrong_balloon'        then m.candidate_status = 'DEVIATION'
                                                   and array_contains('balloon_rv'::variant, m.deviation_fields)
            when 'explained_by_restructuring' then m.candidate_status = 'DEVIATION'
                                                   and array_contains('monthly_installment'::variant, m.deviation_fields)
                                                   and m.restructuring_flag = 'Y'
            when 'wrong_document'             then m.candidate_status = 'DEVIATION'
                                                   and array_contains('contract_number'::variant, m.deviation_fields)
            when 'poor_scan'                  then m.candidate_status = 'EXTRACTION_UNRELIABLE'
            when 'field_cut_off'              then m.candidate_status = 'EXTRACTION_UNRELIABLE'
            when 'page_missing'               then m.candidate_status = 'EXTRACTION_UNRELIABLE'
        end as as_expected
    from {{ ref('doc_check_ground_truth') }} as g
    left join {{ ref('mart_doc_check_candidates') }} as m
        on m.pdf_file = g.pdf_file
)

select c.*, iff(c.candidate_status is null, 'PDF not in the mart (contract not valid or not extracted)', null) as hint
from checks as c
cross join extracted as e
where e.n > 0
  and not coalesce(c.as_expected, false)
