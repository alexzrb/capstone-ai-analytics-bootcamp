-- =============================================================================
-- 00_reset_capstone.sql
-- Removes the capstone DATA so the runbook (README) can be tested from scratch:
-- the OPS schema, stored test failures, the files on the stages, and every
-- capstone table (RAW, dbt tables, seeds). Only the listed objects are touched;
-- other objects in your schema (e.g. bootcamp homework) are left alone.
--
-- Kept (no data, commented out below): agents, agent tools (procedures), the
-- semantic view, dbt views, the Streamlit app, stages and the file format. Uncomment those sections
-- only for a full teardown.
--
-- Data is recreated by: 02/03 load scripts, dbt seed / dbt build, 04_extract_documents.sql.
--
-- Before running: set the placeholders. Run section by section and read the
-- comments: dropped objects (and the files on the stages) cannot be restored.
-- =============================================================================

SET db_name     = '<YOUR_DATABASE>';
SET schema_name = '<YOUR_SCHEMA>';
SET wh_name     = '<YOUR_WAREHOUSE>';

SET ops_schema   = $db_name || '.' || $schema_name || '_OPS';
SET audit_schema = $db_name || '.' || $schema_name || '_DBT_TEST__AUDIT';

USE WAREHOUSE IDENTIFIER($wh_name);
USE DATABASE  IDENTIFIER($db_name);
USE SCHEMA    IDENTIFIER($schema_name);

-- Look first: what is in the schema?
SHOW OBJECTS IN SCHEMA IDENTIFIER($schema_name);


-- -----------------------------------------------------------------------------
-- 1. Operational data: releases, decisions, agent logs, proposals, review queue.
--    dbt recreates the schema and its tables empty on the next run.
-- -----------------------------------------------------------------------------
DROP SCHEMA IF EXISTS IDENTIFIER($ops_schema) CASCADE;

-- 2. Stored dbt test failures
DROP SCHEMA IF EXISTS IDENTIFIER($audit_schema) CASCADE;


-- -----------------------------------------------------------------------------
-- 3. Agents - KEPT (no data). Full teardown only: uncomment.
-- -----------------------------------------------------------------------------
-- DROP AGENT IF EXISTS DQ_STEWARD_AGENT;
-- DROP AGENT IF EXISTS DOC_CHECK_AGENT;
-- DROP AGENT IF EXISTS PORTFOLIO_CHAT_AGENT;


-- -----------------------------------------------------------------------------
-- 4. Agent tools (stored procedures) - KEPT (no data). Full teardown only: uncomment.
-- -----------------------------------------------------------------------------
-- DROP PROCEDURE IF EXISTS get_rule_context(VARCHAR);
-- DROP PROCEDURE IF EXISTS get_contract_context(VARCHAR, VARCHAR);
-- DROP PROCEDURE IF EXISTS get_open_items(NUMBER, VARCHAR);
-- DROP PROCEDURE IF EXISTS propose_decision(VARCHAR, VARCHAR, VARCHAR, FLOAT, VARCHAR, VARCHAR);
-- DROP PROCEDURE IF EXISTS get_doc_check_cases(NUMBER, VARCHAR);
-- DROP PROCEDURE IF EXISTS get_case_detail(VARCHAR);
-- DROP PROCEDURE IF EXISTS get_document_text(VARCHAR);
-- DROP PROCEDURE IF EXISTS create_review_task(VARCHAR, VARCHAR, VARCHAR, FLOAT, VARCHAR, VARCHAR);


-- -----------------------------------------------------------------------------
-- 5. Tables with data: RAW, dbt tables (incl. the published marts) and seeds.
--    Only BASE TABLEs are dropped; dbt views hold no data and are replaced by dbt build.
--    The semantic view holds no data either (KEPT; full teardown: uncomment).
-- -----------------------------------------------------------------------------
-- DROP SEMANTIC VIEW IF EXISTS sv_contract_portfolio;

EXECUTE IMMEDIATE $$
DECLARE
    objects CURSOR FOR
        SELECT table_name, table_type
        FROM information_schema.tables
        WHERE table_schema = CURRENT_SCHEMA()
          AND table_type = 'BASE TABLE'
          AND LOWER(table_name) IN (
            -- RAW (02/03 load scripts)
            'capstone_raw_contracts', 'capstone_raw_cashflows',
            -- dbt models
            'stg_contracts', 'stg_cashflows', 'stg_pdf_extractions', 'stg_pdf_parses',
            'int_contracts_corrected', 'int_cashflows_corrected',
            'int_dq_contract_failures', 'int_dq_cashflow_failures', 'int_dq_exceptions',
            'int_dq_quarantine', 'int_contracts_valid', 'int_cashflows_valid',
            'int_pdf_extraction_signals', 'int_contract_reconciliation',
            'fct_contract', 'dim_customer', 'mart_doc_check_candidates',
            'mart_agent_evaluation', 'mart_doc_check_evaluation',
            'sv_grain_customer_group', 'sv_grain_dealer',
            -- obsolete leftovers
            'dim_dealer', 'dim_customer_group',
            -- dbt seeds
            'asset_type_segments', 'borrower_types', 'brands', 'contract_statuses',
            'currencies', 'financial_product_groups', 'new_used_types',
            'restructuring_flags', 'rv_guarantee_types', 'triggering_event_types',
            'dq_rules', 'dq_expected_defects', 'doc_check_ground_truth'
          );
    dropped INTEGER DEFAULT 0;
BEGIN
    FOR o IN objects DO
        LET stmt VARCHAR := 'DROP TABLE IF EXISTS "' || o.table_name || '"';
        EXECUTE IMMEDIATE :stmt;
        dropped := dropped + 1;
    END FOR;
    RETURN dropped || ' table(s) dropped';
END;
$$;


-- -----------------------------------------------------------------------------
-- 6. Files on the stages (the stages themselves are KEPT)
-- -----------------------------------------------------------------------------
REMOVE @CAPSTONE_SOURCE_DATA;
REMOVE @CAPSTONE_SOURCE_DOCS;
ALTER STAGE CAPSTONE_SOURCE_DATA REFRESH;
ALTER STAGE CAPSTONE_SOURCE_DOCS REFRESH;

-- Full teardown only: Streamlit app and its stage (app code, no data; 07_streamlit_app.sql)
-- DROP STREAMLIT IF EXISTS CAPSTONE_DQ_APP;
-- DROP STAGE IF EXISTS CAPSTONE_APP;

-- Full teardown only: stages and file format
-- DROP STAGE IF EXISTS CAPSTONE_SOURCE_DATA;
-- DROP STAGE IF EXISTS CAPSTONE_SOURCE_DOCS;
-- DROP FILE FORMAT IF EXISTS CSV_SEMI_CONTRACT_CASHFLOW;


-- -----------------------------------------------------------------------------
-- 7. OPTIONAL: Cortex extraction results of the PDFs.
--    Keeping them saves Cortex credits and about 4 minutes: 04_extract_documents.sql
--    only reads PDFs without a result, and the generator recreates the same PDFs
--    (fixed seed). Uncomment to test the extraction from scratch as well.
-- -----------------------------------------------------------------------------
-- DROP TABLE IF EXISTS pdf_extraction_raw;
-- DROP TABLE IF EXISTS pdf_parse_raw;
-- DROP TABLE IF EXISTS pdf_extraction_runs;


-- Check: no capstone tables left (views, procedures, agents, the app, stages remain by design)
SHOW OBJECTS IN SCHEMA IDENTIFIER($schema_name);

-- Locally (not SQL): keep dbt/.env; delete dbt/target/; data/ is recreated by the generators.
