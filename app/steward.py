"""Chat with the DQ steward (Cortex Agent) via SNOWFLAKE.CORTEX.DATA_AGENT_RUN.

The SQL function runs the agent object and returns the whole answer as JSON, so the
chat uses the app's normal connection: no REST call, no extra token, works locally
and in Streamlit in Snowflake. The conversation is kept in the Streamlit session and
sent as message history on every call.

The agent can only propose (status PROPOSED, guardrail in propose_decision);
approving stays a human step in tab 3 · Approve.
"""
import json

from config import DQ_AGENT
from connection import call_value


def ask(history: list[dict]) -> dict:
    """history: [{"role": "user"|"assistant", "text": str}, ...], last one from the user.

    Returns {"text": str, "tools": [tool names], "warnings": [str]}.
    """
    body = {
        "messages": [
            {"role": m["role"], "content": [{"type": "text", "text": m["text"]}]}
            for m in history
        ]
    }
    agent = DQ_AGENT.replace("'", "''")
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
    warnings = [w.get("message", "") for w in resp.get("warnings", []) or []]
    return {"text": "\n\n".join(texts) or "(no answer)", "tools": tools, "warnings": warnings}
