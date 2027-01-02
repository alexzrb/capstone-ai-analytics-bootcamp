"""Chat with Cortex Agents via SNOWFLAKE.CORTEX.DATA_AGENT_RUN.

The SQL function runs an agent object and returns the whole answer as JSON, so the
chats use the app's normal connection: no REST call, no extra token, works locally
and in Streamlit in Snowflake. Conversations are kept in the Streamlit session and
sent as message history on every call.

- DQ steward (page Data quality): can only propose (status PROPOSED, guardrail in
  propose_decision); approving stays a human step in tab 3 · Approve.
- Portfolio chat (page Portfolio chat): Cortex Analyst on the semantic view, read only.
"""
import json

from config import DQ_AGENT, PORTFOLIO_AGENT
from connection import call_value


def _find_sql(node, found: list) -> None:
    """Collect every "sql" string anywhere in the response (Cortex Analyst tool results)."""
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "sql" and isinstance(value, str) and value.strip():
                found.append(value.strip())
            else:
                _find_sql(value, found)
    elif isinstance(node, list):
        for value in node:
            _find_sql(value, found)


def run_agent(agent_name: str, history: list[dict]) -> dict:
    """history: [{"role": "user"|"assistant", "text": str}, ...], last one from the user.

    Returns {"text", "tools": [tool names], "sql": [generated SQL], "warnings": [str]}.
    """
    body = {
        "messages": [
            {"role": m["role"], "content": [{"type": "text", "text": m["text"]}]}
            for m in history
        ]
    }
    agent = agent_name.replace("'", "''")
    raw = call_value(f"select snowflake.cortex.data_agent_run('{agent}', ?)", [json.dumps(body)])
    resp = json.loads(raw) if isinstance(raw, str) else (raw or {})
    if "content" not in resp and "message" in resp:  # error payload
        raise RuntimeError(resp.get("message"))

    texts, tools = [], []
    for part in resp.get("content", []):
        if part.get("type") == "text" and part.get("text"):
            texts.append(part["text"])
        elif part.get("type") == "tool_use":
            name = part.get("name") or part.get("tool_use", {}).get("name")
            if name:
                tools.append(name)
    sql: list = []
    _find_sql(resp.get("content", []), sql)
    warnings = [w.get("message", "") for w in resp.get("warnings", []) or []]
    return {"text": "\n\n".join(texts) or "(no answer)", "tools": tools,
            "sql": list(dict.fromkeys(sql)), "warnings": warnings}


def ask_steward(history: list[dict]) -> dict:
    return run_agent(DQ_AGENT, history)


def ask_portfolio(history: list[dict]) -> dict:
    return run_agent(PORTFOLIO_AGENT, history)
