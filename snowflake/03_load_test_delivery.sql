-- =============================================================================
-- 03_load_test_delivery.sql
-- Appends the test delivery with deliberate defects to the RAW tables.
-- Run AFTER 02_load_raw.sql (which recreates the tables from the clean files).
-- To remove the test data, simply run 02_load_raw.sql again.
--
-- 1. Create the files:   uv run python generator/make_defect_delivery.py --contracts <path> --cashflows <path>
-- 2. Upload them to the stage (Snowsight or CLI):
--      snow stage copy "data/test/contracts_defects.csv" @CAPSTONE_SOURCE_DATA/test/contracts/
--      snow stage copy "data/test/cashflows_defects.csv" @CAPSTONE_SOURCE_DATA/test/cashflows/
-- =============================================================================

SET db_name     = '<YOUR_DATABASE>';
SET schema_name = '<YOUR_SCHEMA>';
SET wh_name     = '<YOUR_WAREHOUSE>';

USE WAREHOUSE IDENTIFIER($wh_name);
USE DATABASE  IDENTIFIER($db_name);
USE SCHEMA    IDENTIFIER($schema_name);

LIST @CAPSTONE_SOURCE_DATA/test/;

COPY INTO CAPSTONE_RAW_CONTRACTS
  FROM @CAPSTONE_SOURCE_DATA/test/contracts/
  FILE_FORMAT          = (FORMAT_NAME = 'CSV_SEMI_CONTRACT_CASHFLOW')
  MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE
  ON_ERROR             = ABORT_STATEMENT
  FORCE                = TRUE;

COPY INTO CAPSTONE_RAW_CASHFLOWS
  FROM @CAPSTONE_SOURCE_DATA/test/cashflows/
  FILE_FORMAT          = (FORMAT_NAME = 'CSV_SEMI_CONTRACT_CASHFLOW')
  MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE
  ON_ERROR             = ABORT_STATEMENT
  FORCE                = TRUE;

-- Check: test contracts and their cash flows
SELECT 'contracts' AS source, COUNT(*) AS test_rows FROM CAPSTONE_RAW_CONTRACTS WHERE "CMSContractNumber" LIKE 'TEST-%'
UNION ALL
SELECT 'cashflows', COUNT(*) FROM CAPSTONE_RAW_CASHFLOWS WHERE "CMSContractNumber" LIKE 'TEST-%';
