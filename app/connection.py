"""One Snowflake connection for local runs and Streamlit in Snowflake.

- Streamlit in Snowflake: the app's active Snowpark session (owner's rights).
- Local: direct connector login with the same key pair as dbt (values from dbt/.env).
  (st.connection would look for a connections.toml / secrets.toml locally, which we avoid.)
"""
import os

import pandas as pd
import streamlit as st


def _running_in_snowflake() -> bool:
    try:
        from snowflake.snowpark.context import get_active_session

        get_active_session()
        return True
    except Exception:
        return False


IN_SNOWFLAKE = _running_in_snowflake()


@st.cache_resource
def _local_connection():
    import snowflake.connector

    snowflake.connector.paramstyle = "qmark"  # same placeholders (?) as Snowpark
    return snowflake.connector.connect(
        account=os.environ["SNOWFLAKE_ACCOUNT"],
        user=os.environ["SNOWFLAKE_USER"],
        private_key_file=os.environ["SNOWFLAKE_PRIVATE_KEY_PATH"],
        private_key_file_pwd=os.environ["SNOWFLAKE_PRIVATE_KEY_PASSPHRASE"],
        role=os.environ["SNOWFLAKE_ROLE"],
        warehouse=os.environ["SNOWFLAKE_WAREHOUSE"],
        database=os.environ["SNOWFLAKE_DATABASE"],
        schema=os.environ["SNOWFLAKE_SCHEMA"],
    )


@st.cache_data(ttl=60, show_spinner=False)
def run_query(sql: str) -> pd.DataFrame:
    """Run a query and return a DataFrame with lower-case column names."""
    if IN_SNOWFLAKE:
        from snowflake.snowpark.context import get_active_session

        df = get_active_session().sql(sql).to_pandas()
    else:
        cur = _local_connection().cursor()
        try:
            cur.execute(sql)
            df = cur.fetch_pandas_all()
        finally:
            cur.close()
    df.columns = [c.lower() for c in df.columns]
    return df


def execute(sql: str, params: list | None = None) -> None:
    """Run a write statement (INSERT/UPDATE) with ? placeholders, then clear the cache."""
    params = params or []
    if IN_SNOWFLAKE:
        from snowflake.snowpark.context import get_active_session

        get_active_session().sql(sql, params=params).collect()
    else:
        cur = _local_connection().cursor()
        try:
            cur.execute(sql, params)
        finally:
            cur.close()
    st.cache_data.clear()


def call_value(sql: str, params: list | None = None):
    """Run a statement with ? placeholders and return the first value (no cache)."""
    params = params or []
    if IN_SNOWFLAKE:
        from snowflake.snowpark.context import get_active_session

        rows = get_active_session().sql(sql, params=params).collect()
        return rows[0][0] if rows else None
    cur = _local_connection().cursor()
    try:
        cur.execute(sql, params)
        row = cur.fetchone()
        return row[0] if row else None
    finally:
        cur.close()
