"""One Snowflake connection for local runs and Streamlit in Snowflake.

- Streamlit in Snowflake: st.connection("snowflake") uses the session of the signed-in user.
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
        df = st.connection("snowflake").query(sql, ttl=0)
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
