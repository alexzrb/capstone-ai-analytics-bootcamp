-- =============================================================================
-- setup.sql
-- One-time setup of the Snowflake objects for loading the capstone source data.
-- Safe to re-run (IF NOT EXISTS).
--
-- Before running: replace the three placeholders below with the database,
-- schema and warehouse you use in the bootcamp. Do not commit real account
-- identifiers; keep the placeholders in the repo version.
-- =============================================================================

SET db_name     = 'BOOTCAMP';
SET schema_name = 'STUDENT_SANDOR';
SET wh_name     = 'COMPUTE_WH';

USE WAREHOUSE IDENTIFIER($wh_name);
USE DATABASE  IDENTIFIER($db_name);
USE SCHEMA    IDENTIFIER($schema_name);

-- -----------------------------------------------------------------------------
-- Stage for the structured source files (contracts, cash flows, ground truth)
-- Server-side encryption keeps the files readable by Cortex functions and URLs.
-- The encryption type cannot be changed after creation.
-- -----------------------------------------------------------------------------
CREATE STAGE IF NOT EXISTS CAPSTONE_SOURCE_DATA
  DIRECTORY  = (ENABLE = TRUE)
  ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
  COMMENT    = 'Capstone structured source files (CSV)';

-- -----------------------------------------------------------------------------
-- File format for the semicolon-separated contract and cash-flow exports.
-- PARSE_HEADER = TRUE is required for INFER_SCHEMA and MATCH_BY_COLUMN_NAME;
-- do not combine it with SKIP_HEADER.
-- Check against your actual definition: DESCRIBE FILE FORMAT CSV_SEMI_CONTRACT_CASHFLOW;
-- -----------------------------------------------------------------------------
CREATE FILE FORMAT IF NOT EXISTS CSV_SEMI_CONTRACT_CASHFLOW
  TYPE                         = CSV
  FIELD_DELIMITER              = ';'
  PARSE_HEADER                 = TRUE
  FIELD_OPTIONALLY_ENCLOSED_BY = '"'
  NULL_IF                      = ('', 'NULL')
  EMPTY_FIELD_AS_NULL          = TRUE
  ENCODING                     = 'UTF8'
  COMMENT                      = 'Semicolon CSV with header, used for contracts and cash flows';

-- -----------------------------------------------------------------------------
-- Stage for the contract PDFs (feature 03). Uncomment when the PDFs exist.
-- Directory table and server-side encryption are required for AI_PARSE_DOCUMENT.
-- -----------------------------------------------------------------------------
-- CREATE STAGE IF NOT EXISTS CAPSTONE_SOURCE_DOCS
--   DIRECTORY  = (ENABLE = TRUE)
--   ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
--   COMMENT    = 'Capstone contract PDFs';

-- Verify
SHOW STAGES LIKE 'CAPSTONE_SOURCE%';
SHOW FILE FORMATS LIKE 'CSV_SEMI_CONTRACT_CASHFLOW';
