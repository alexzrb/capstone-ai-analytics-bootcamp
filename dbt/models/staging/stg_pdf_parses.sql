{#-
  Cortex parse (page text) of the contract PDFs.
  Grain: one row per PDF (latest successful parse).
  document_text is the text the agent reads (and Cortex Search indexes later).
-#}

with latest as (

    select *
    from {{ source('raw', 'pdf_parse_raw') }}
    where raw_result:error::varchar is null
      and raw_result:value:error::varchar is null
    qualify row_number() over (partition by pdf_file order by parsed_at desc) = 1

),

pages as (

    select
        l.pdf_file,
        l.run_id,
        l.parsed_at,
        f.value:index::int          as page_index,
        f.value:content::varchar    as content
    from latest as l,
         lateral flatten(input => l.raw_result:value:pages, outer => true) as f

)

select
    pdf_file,
    count(page_index)                                                             as pages,
    sum(length(content))                                                          as characters,
    listagg('[page ' || (page_index + 1) || ']\n' || content, '\n\n')
        within group (order by page_index)                                        as document_text,
    any_value(run_id)                                                             as parse_run_id,
    max(parsed_at)                                                                as parsed_at
from pages
group by pdf_file
