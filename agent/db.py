"""Snowflake access for the agents (same key-pair login as dbt, values from dbt/.env)."""
import os

import snowflake.connector

snowflake.connector.paramstyle = "qmark"

DATABASE = os.environ["SNOWFLAKE_DATABASE"]
SCHEMA = os.environ["SNOWFLAKE_SCHEMA"]
OPS_SCHEMA = os.getenv("APP_OPS_SCHEMA", f"{SCHEMA}_OPS")


def table(name: str) -> str:
    return f"{DATABASE}.{SCHEMA}.{name}"


def ops_table(name: str) -> str:
    return f"{DATABASE}.{OPS_SCHEMA}.{name}"


_conn = None


def connection():
    global _conn
    if _conn is None:
        _conn = snowflake.connector.connect(
            account=os.environ["SNOWFLAKE_ACCOUNT"],
            user=os.environ["SNOWFLAKE_USER"],
            private_key_file=os.environ["SNOWFLAKE_PRIVATE_KEY_PATH"],
            private_key_file_pwd=os.environ["SNOWFLAKE_PRIVATE_KEY_PASSPHRASE"],
            role=os.environ["SNOWFLAKE_ROLE"],
            warehouse=os.environ["SNOWFLAKE_WAREHOUSE"],
            database=DATABASE,
            schema=SCHEMA,
        )
    return _conn


def query(sql: str, params=None) -> list[dict]:
    cur = connection().cursor(snowflake.connector.DictCursor)
    try:
        cur.execute(sql, params or [])
        return [{k.lower(): v for k, v in row.items()} for row in cur.fetchall()]
    finally:
        cur.close()


def execute(sql: str, params=None) -> None:
    cur = connection().cursor()
    try:
        cur.execute(sql, params or [])
    finally:
        cur.close()
