"""Central configuration for the app.

Locally the values come from environment variables (dbt/.env, loaded with
`uv run --env-file dbt/.env ...`). In Streamlit in Snowflake no variables are
set: database and schema are taken from the app's own session (the schema the
app was created in), and the OPS schema is <schema>_OPS as in dbt.
"""
import os



def _snowflake_context() -> tuple[str, str]:
    """Database and schema of the app when it runs in Streamlit in Snowflake."""
    try:
        from snowflake.snowpark.context import get_active_session

        session = get_active_session()
        return (session.get_current_database() or "").strip('"'), (session.get_current_schema() or "").strip('"')
    except Exception:
        return "", ""


_SF_DATABASE, _SF_SCHEMA = ("", "") if os.getenv("SNOWFLAKE_SCHEMA") else _snowflake_context()

# Locally from dbt/.env; in Snowflake the database and schema the app was created in.
DATABASE = os.getenv("APP_DATABASE", os.getenv("SNOWFLAKE_DATABASE", _SF_DATABASE))
SCHEMA = os.getenv("APP_SCHEMA", os.getenv("SNOWFLAKE_SCHEMA", _SF_SCHEMA))


# Operational tables (releases, snapshots, later decisions) live in a separate schema.
OPS_SCHEMA = os.getenv("APP_OPS_SCHEMA", f"{SCHEMA}_OPS" if SCHEMA else "")


def ops_table(name: str) -> str:
    """Fully qualified name of an operational table."""
    if DATABASE and OPS_SCHEMA:
        return f"{DATABASE}.{OPS_SCHEMA}.{name}"
    return name


def table(name: str) -> str:
    """Fully qualified table name when database and schema are configured."""
    if DATABASE and SCHEMA:
        return f"{DATABASE}.{SCHEMA}.{name}"
    return name

# Release threshold for the share of quarantined contracts (WAP gate, feature 04).
QUARANTINE_THRESHOLD_PCT = float(os.getenv("APP_QUARANTINE_THRESHOLD_PCT", "1.0"))

# Cortex Agent behind the "Ask the steward" chat (created from snowflake/agents/dq_steward_agent.md).
DQ_AGENT = os.getenv("APP_DQ_AGENT", f"{DATABASE}.{SCHEMA}.DQ_STEWARD_AGENT" if DATABASE and SCHEMA
                     else "DQ_STEWARD_AGENT")

# Cortex Agent behind the Portfolio chat page (snowflake/agents/portfolio_chat_agent.md).
PORTFOLIO_AGENT = os.getenv("APP_PORTFOLIO_AGENT",
                            f"{DATABASE}.{SCHEMA}.PORTFOLIO_CHAT_AGENT" if DATABASE and SCHEMA
                            else "PORTFOLIO_CHAT_AGENT")
