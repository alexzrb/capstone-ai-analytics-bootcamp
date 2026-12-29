"""Central configuration for the app.

Locally the values come from environment variables (dbt/.env, loaded with
`uv run --env-file dbt/.env ...`). In Streamlit in Snowflake no variables are
set: tables are then addressed without database/schema, i.e. in the schema
the app itself lives in.
"""
import os

DATABASE = os.getenv("APP_DATABASE", os.getenv("SNOWFLAKE_DATABASE", ""))
# Until a PROD schema exists the app reads the development schema.
SCHEMA = os.getenv("APP_SCHEMA", os.getenv("SNOWFLAKE_SCHEMA", ""))


def table(name: str) -> str:
    """Fully qualified table name when database and schema are configured."""
    if DATABASE and SCHEMA:
        return f"{DATABASE}.{SCHEMA}.{name}"
    return name

# Release threshold for the share of quarantined contracts (WAP gate, feature 04).
QUARANTINE_THRESHOLD_PCT = float(os.getenv("APP_QUARANTINE_THRESHOLD_PCT", "2.0"))
