-- =============================================================================
-- 07_streamlit_app.sql
-- Deploys the Streamlit app (app/) to Streamlit in Snowflake, warehouse runtime.
-- The app then reads the tables of the schema it is created in and <schema>_OPS.
--
-- Before running: set the placeholders, and
--   - dbt build has run (tables and the OPS schema exist)
--   - a FINAL month is published (dbt build --select tag:published): the
--     Portfolio chat page and the semantic view need the marts
--   - 05_agent_tools.sql has run and the agents DQ_STEWARD_AGENT and
--     PORTFOLIO_CHAT_AGENT exist (snowflake/agents/*.md): the two chats call them
--   Without the agents the app still loads; only the chats show an error.
-- To update the app later: upload the changed files again (step 2), then re-run
-- step 3. CREATE STREAMLIT copies the files into the app, so a new upload alone
-- does not change the running app.
-- =============================================================================

SET db_name     = '<YOUR_DATABASE>';
SET schema_name = '<YOUR_SCHEMA>';
SET wh_name     = '<YOUR_WAREHOUSE>';

USE WAREHOUSE IDENTIFIER($wh_name);
USE DATABASE  IDENTIFIER($db_name);
USE SCHEMA    IDENTIFIER($schema_name);

-- 1. Stage for the app files
CREATE STAGE IF NOT EXISTS CAPSTONE_APP
    DIRECTORY  = (ENABLE = TRUE)
    ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
    COMMENT    = 'Capstone Streamlit app files (app/)';

-- 2. Upload these eight files from app/ to the ROOT of the stage (no subfolder):
--      streamlit_app.py, dq_review.py, portfolio_chat.py, agents.py, queries.py,
--      connection.py, config.py, environment.yml
--    Snowsight: stage CAPSTONE_APP -> + Files.
--    Files of older app versions stay on the stage and are copied with the app:
--    remove them (steward.py was renamed to agents.py).
REMOVE @CAPSTONE_APP/steward.py;
--    Check: exactly the eight files above.
ALTER STAGE CAPSTONE_APP REFRESH;
SELECT relative_path, size FROM DIRECTORY(@CAPSTONE_APP) ORDER BY 1;

-- 3. The app
CREATE OR REPLACE STREAMLIT CAPSTONE_DQ_APP
    FROM '@CAPSTONE_APP'
    MAIN_FILE = 'streamlit_app.py'
    QUERY_WAREHOUSE = <YOUR_WAREHOUSE>  -- the name itself (SET variables are not accepted here)
    TITLE = 'Capstone data quality'
    COMMENT = 'Data quality, review queue, releases and agent results';

-- Open it: Snowsight -> Projects -> Streamlit -> CAPSTONE_DQ_APP
SHOW STREAMLITS LIKE 'CAPSTONE_DQ_APP';
