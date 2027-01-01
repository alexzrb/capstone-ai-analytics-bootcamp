-- =============================================================================
-- 04_extract_documents.sql
-- Feature 03, task 4: read the contract PDFs with Cortex (approach of the
-- bootcamp unstructured-data lab, day 1).
--
--   1. Stage CAPSTONE_SOURCE_DOCS with the PDFs from data/pdfs/
--   2. AI_EXTRACT straight from each PDF  -> fields for the comparison in dbt
--   3. AI_PARSE_DOCUMENT of each PDF      -> page text for the agent / Cortex Search
--
-- Results are stored raw (VARIANT) per run; dbt normalises them later
-- (stg_pdf_extractions). Only PDFs that have no result yet are sent to Cortex,
-- so a rerun after adding files costs nothing for the files already read.
-- To read everything again, delete the rows of the earlier run first.
--
-- Before running: set the placeholders, then upload the PDFs (step 1).
-- =============================================================================

SET db_name     = '<YOUR_DATABASE>';
SET schema_name = '<YOUR_SCHEMA>';
SET wh_name     = '<YOUR_WAREHOUSE>';

USE WAREHOUSE IDENTIFIER($wh_name);
USE DATABASE  IDENTIFIER($db_name);
USE SCHEMA    IDENTIFIER($schema_name);


-- -----------------------------------------------------------------------------
-- 1. Stage for the contract PDFs
--    Directory table and server-side encryption are required by the AI functions.
-- -----------------------------------------------------------------------------
CREATE STAGE IF NOT EXISTS CAPSTONE_SOURCE_DOCS
    DIRECTORY  = (ENABLE = TRUE)
    ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
    COMMENT    = 'Capstone contract PDFs (generator/make_contract_pdfs.py)';

-- Upload from the repo root on your laptop (PowerShell), uncompressed:
--   snow stage copy data/pdfs "@<YOUR_DATABASE>.<YOUR_SCHEMA>.CAPSTONE_SOURCE_DOCS/contracts/" --auto-compress=false --overwrite
--   (quotes are needed in PowerShell, where @ is an operator)
-- or upload the files in Snowsight (stage -> + Files) into the folder contracts/.
-- Then refresh the directory table and check: expect 60 files.
ALTER STAGE CAPSTONE_SOURCE_DOCS REFRESH;

SELECT relative_path, size, last_modified
FROM DIRECTORY(@CAPSTONE_SOURCE_DOCS)
WHERE relative_path LIKE 'contracts/%.pdf'
ORDER BY relative_path;


-- -----------------------------------------------------------------------------
-- 2. Result tables (raw Cortex answers, one row per run x document)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS pdf_extraction_raw (
    run_id         VARCHAR,
    relative_path  VARCHAR,
    pdf_file       VARCHAR,
    method         VARCHAR,         -- DIRECT_PDF
    raw_result     VARIANT,         -- {response: {...}, scoring: {scores: {...}}, error}
    extracted_at   TIMESTAMP_NTZ
);

CREATE TABLE IF NOT EXISTS pdf_parse_raw (
    run_id         VARCHAR,
    relative_path  VARCHAR,
    pdf_file       VARCHAR,
    raw_result     VARIANT,         -- {value: {pages: [{index, content}], ...}, error}
    parsed_at      TIMESTAMP_NTZ
);

SET run_id = (SELECT UUID_STRING());   -- SET needs a subquery for a function


-- -----------------------------------------------------------------------------
-- 3. Questions: one per field. Numbers as plain numbers, so dbt only has to cast.
--    The same questions for every layout (loan, lease, old template).
--    Saved per run (session variables hold at most 256 characters).
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS pdf_extraction_runs (
    run_id           VARCHAR,
    response_format  OBJECT,
    started_at       TIMESTAMP_NTZ
);

INSERT INTO pdf_extraction_runs (run_id, response_format, started_at)
SELECT $run_id, PARSE_JSON('{
  "contract_number":     "What is the contract number (also called contract reference)? Return only the number as printed. If absent, return NOT_FOUND.",
  "source_system":       "What is the source system printed next to the contract number (for example CMS)? If absent, return NOT_FOUND.",
  "customer_number":     "What is the customer number (also called client number)? Return it exactly as printed. If absent, return NOT_FOUND.",
  "vehicle_make":        "What is the make of the vehicle (the manufacturer or brand of the financed object)? If absent, return NOT_FOUND.",
  "vehicle_type":        "What type of vehicle is financed (for example passenger car, van, commercial vehicle, bus) and is it new or used? If absent, return NOT_FOUND.",
  "currency":            "In which currency are the amounts? Return the ISO code, for example EUR. If absent, return NOT_FOUND.",
  "financed_amount":     "What is the financed amount (also called credit amount)? Return only the number with a decimal point and two decimals, no thousands separators and no currency, for example 48990.00. If absent or unreadable, return NOT_FOUND.",
  "monthly_installment": "What is the monthly instalment (also called monthly rate)? Return only the number with a decimal point and two decimals, no thousands separators and no currency, for example 1680.70. If absent or unreadable, return NOT_FOUND.",
  "customer_rate":       "What is the customer interest rate per year in percent? Return only the number with a decimal point, no percent sign, for example 8.06. If absent or unreadable, return NOT_FOUND.",
  "balloon_rv":          "What is the residual value, final balloon payment or final value at contract end? Return only the number with a decimal point and two decimals, no thousands separators and no currency. If the document has no such value, return NOT_FOUND.",
  "term_months":         "What is the term or duration of the contract in months? Return only the number. If absent, return NOT_FOUND.",
  "first_payment_date":  "When is the first instalment or first payment due? Return the date as YYYY-MM-DD. If absent, return NOT_FOUND."
}')::OBJECT, CURRENT_TIMESTAMP()::TIMESTAMP_NTZ;

-- Try one document first (no table write) and look at the answer:
-- SELECT AI_EXTRACT(file => TO_FILE('@CAPSTONE_SOURCE_DOCS', 'contracts/<one file>.pdf'),
--                   responseFormat => r.response_format, scores => TRUE)
-- FROM pdf_extraction_runs r WHERE r.run_id = $run_id;


-- -----------------------------------------------------------------------------
-- 4. Direct extraction: PDF -> fields (one AI_EXTRACT call per new document)
-- -----------------------------------------------------------------------------
INSERT INTO pdf_extraction_raw (run_id, relative_path, pdf_file, method, raw_result, extracted_at)
SELECT $run_id,
       d.relative_path,
       SPLIT_PART(d.relative_path, '/', -1),
       'DIRECT_PDF',
       AI_EXTRACT(
           file => TO_FILE('@CAPSTONE_SOURCE_DOCS', d.relative_path),
           responseFormat => r.response_format,
           scores => TRUE
       ),
       CURRENT_TIMESTAMP()::TIMESTAMP_NTZ
FROM DIRECTORY(@CAPSTONE_SOURCE_DOCS) d
JOIN pdf_extraction_runs r ON r.run_id = $run_id
WHERE d.relative_path LIKE 'contracts/%.pdf'
  AND NOT EXISTS (SELECT 1 FROM pdf_extraction_raw e
                  WHERE e.relative_path = d.relative_path AND e.method = 'DIRECT_PDF'
                    AND e.raw_result:error::VARCHAR IS NULL);

-- Inspect: one row per document, errors first
SELECT pdf_file,
       raw_result:error::VARCHAR                        AS error,
       raw_result:response:contract_number::VARCHAR     AS contract_number,
       raw_result:response:customer_number::VARCHAR     AS customer_number,
       raw_result:response:financed_amount::VARCHAR     AS financed_amount,
       raw_result:response:monthly_installment::VARCHAR AS monthly_installment,
       raw_result:response:customer_rate::VARCHAR       AS customer_rate,
       raw_result:response:balloon_rv::VARCHAR          AS balloon_rv,
       raw_result:scoring:scores:monthly_installment:score::FLOAT AS installment_score
FROM pdf_extraction_raw
WHERE run_id = $run_id
ORDER BY error NULLS LAST, pdf_file;


-- -----------------------------------------------------------------------------
-- 5. Parse: PDF -> page text (one AI_PARSE_DOCUMENT call per new document)
--    LAYOUT mode also reads image-only (scanned) pages. return_error_details
--    (third argument TRUE) returns an OBJECT with value and error.
-- -----------------------------------------------------------------------------
INSERT INTO pdf_parse_raw (run_id, relative_path, pdf_file, raw_result, parsed_at)
SELECT $run_id,
       d.relative_path,
       SPLIT_PART(d.relative_path, '/', -1),
       TO_VARIANT(AI_PARSE_DOCUMENT(
           TO_FILE('@CAPSTONE_SOURCE_DOCS', d.relative_path),
           OBJECT_CONSTRUCT('mode', 'LAYOUT', 'page_split', TRUE),
           TRUE
       )),
       CURRENT_TIMESTAMP()::TIMESTAMP_NTZ
FROM DIRECTORY(@CAPSTONE_SOURCE_DOCS) d
WHERE d.relative_path LIKE 'contracts/%.pdf'
  AND NOT EXISTS (SELECT 1 FROM pdf_parse_raw p
                  WHERE p.relative_path = d.relative_path
                    AND p.raw_result:error::VARCHAR IS NULL AND p.raw_result:value:error::VARCHAR IS NULL);

-- Inspect: pages and text length per document (a missing page shows as 1 page)
SELECT p.pdf_file,
       p.raw_result:error::VARCHAR            AS parse_error,
       p.raw_result:value:error::VARCHAR      AS document_error,
       ARRAY_SIZE(p.raw_result:value:pages)   AS pages,
       SUM(LENGTH(f.value:content::VARCHAR))  AS characters
FROM pdf_parse_raw p,
     LATERAL FLATTEN(INPUT => p.raw_result:value:pages, OUTER => TRUE) f
WHERE p.run_id = $run_id
GROUP BY 1, 2, 3, 4
ORDER BY pages, characters;


-- -----------------------------------------------------------------------------
-- 6. Quick check against the expected extraction (no AI call)
--    Load data/ground_truth/pdf_extractions_fallback.csv as a dbt seed first, or
--    skip this until the dbt models exist (feature 03, task 5).
-- -----------------------------------------------------------------------------
-- SELECT e.pdf_file, f.monthly_installment AS expected,
--        e.raw_result:response:monthly_installment::VARCHAR AS extracted
-- FROM pdf_extraction_raw e
-- JOIN pdf_extractions_fallback f ON f.pdf_file = e.pdf_file
-- WHERE e.run_id = $run_id
--   AND TRY_TO_DECIMAL(e.raw_result:response:monthly_installment::VARCHAR, 12, 2)
--       IS DISTINCT FROM TRY_TO_DECIMAL(f.monthly_installment, 12, 2);
