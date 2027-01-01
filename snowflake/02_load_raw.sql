-- =============================================================================
-- 02_load_raw.sql
-- Loads the contract and cash-flow CSVs from the stage into RAW tables.
-- Every column is loaded as VARCHAR; types are set deliberately in dbt staging
-- (decimal comma, date formats, leading zeros). Raw data is never modified.
--
-- Prerequisite: 01_setup.sql has run, and the files are on the stage:
--   @CAPSTONE_SOURCE_DATA/contracts/   contract file(s)
--   @CAPSTONE_SOURCE_DATA/cashflows/   cash-flow file(s)
--
-- Re-running is safe: tables are recreated and FORCE = TRUE reloads files that
-- COPY has already registered as loaded.
-- =============================================================================

SET db_name     = '<YOUR_DATABASE>';
SET schema_name = '<YOUR_SCHEMA>';
SET wh_name     = '<YOUR_WAREHOUSE>';

USE WAREHOUSE IDENTIFIER($wh_name);
USE DATABASE  IDENTIFIER($db_name);
USE SCHEMA    IDENTIFIER($schema_name);

-- -----------------------------------------------------------------------------
-- 1. Upload the files to the stage
--    Option A: Snowsight > Ingestion > Add Data > Load files into a Stage
--    Option B: Snowflake CLI, from the repo root (adjust the local paths):
--      snow stage copy "data/contracts/*.csv" @CAPSTONE_SOURCE_DATA/contracts/
--      snow stage copy "data/cashflows/*.csv" @CAPSTONE_SOURCE_DATA/cashflows/
--    Option C: PUT (Windows path with forward slashes):
--      PUT 'file://C:/path/to/capstone/data/contracts/*.csv' @CAPSTONE_SOURCE_DATA/contracts/;
--      PUT 'file://C:/path/to/capstone/data/cashflows/*.csv' @CAPSTONE_SOURCE_DATA/cashflows/;
-- -----------------------------------------------------------------------------
LIST @CAPSTONE_SOURCE_DATA;

-- -----------------------------------------------------------------------------
-- 2. Contracts: create table from the CSV header, all columns VARCHAR
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE CAPSTONE_RAW_CONTRACTS USING TEMPLATE (
  SELECT ARRAY_AGG(OBJECT_CONSTRUCT(
           'COLUMN_NAME', COLUMN_NAME,
           'TYPE',        'VARCHAR',
           'NULLABLE',    TRUE))
         WITHIN GROUP (ORDER BY ORDER_ID)
  FROM TABLE(INFER_SCHEMA(
    LOCATION    => '@CAPSTONE_SOURCE_DATA/contracts/',
    FILE_FORMAT => 'CSV_SEMI_CONTRACT_CASHFLOW')));

COPY INTO CAPSTONE_RAW_CONTRACTS
  FROM @CAPSTONE_SOURCE_DATA/contracts/
  FILE_FORMAT          = (FORMAT_NAME = 'CSV_SEMI_CONTRACT_CASHFLOW')
  MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE
  ON_ERROR             = ABORT_STATEMENT
  FORCE                = TRUE;

-- -----------------------------------------------------------------------------
-- 3. Cash flows: create table from the CSV header, all columns VARCHAR
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE CAPSTONE_RAW_CASHFLOWS USING TEMPLATE (
  SELECT ARRAY_AGG(OBJECT_CONSTRUCT(
           'COLUMN_NAME', COLUMN_NAME,
           'TYPE',        'VARCHAR',
           'NULLABLE',    TRUE))
         WITHIN GROUP (ORDER BY ORDER_ID)
  FROM TABLE(INFER_SCHEMA(
    LOCATION    => '@CAPSTONE_SOURCE_DATA/cashflows/',
    FILE_FORMAT => 'CSV_SEMI_CONTRACT_CASHFLOW')));

COPY INTO CAPSTONE_RAW_CASHFLOWS
  FROM @CAPSTONE_SOURCE_DATA/cashflows/
  FILE_FORMAT          = (FORMAT_NAME = 'CSV_SEMI_CONTRACT_CASHFLOW')
  MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE
  ON_ERROR             = ABORT_STATEMENT
  FORCE                = TRUE;

-- -----------------------------------------------------------------------------
-- 4. Checks
-- -----------------------------------------------------------------------------
-- Structure: all columns should be VARCHAR
DESCRIBE TABLE CAPSTONE_RAW_CONTRACTS;
DESCRIBE TABLE CAPSTONE_RAW_CASHFLOWS;

-- Row counts: must match the files (data rows, without header)
SELECT 'contracts' AS source, COUNT(*) AS row_count FROM CAPSTONE_RAW_CONTRACTS
UNION ALL
SELECT 'cashflows', COUNT(*) FROM CAPSTONE_RAW_CASHFLOWS;

-- Volume requirement: at least 1,000,000 cash-flow input records
SELECT COUNT(*)                      AS cashflow_rows,
       COUNT(*) >= 1000000           AS meets_1m_requirement
FROM CAPSTONE_RAW_CASHFLOWS;

-- Spot check
SELECT * FROM CAPSTONE_RAW_CONTRACTS LIMIT 20;
SELECT * FROM CAPSTONE_RAW_CASHFLOWS LIMIT 20;
