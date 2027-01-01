# agent/ - Python DQ steward (EXPERIMENTAL)

> **Status: experimental, not maintained as the production path.**
> The data-quality steward in production is the **Cortex Agent `DQ_STEWARD_AGENT`**
> (feature 10): tools in `snowflake/05_agent_tools.sql`, definition in
> `snowflake/agents/dq_steward_agent.md`.

This folder holds the first version of the steward: a fixed Python loop that groups
open review items into patterns, asks Cortex `AI_COMPLETE` for one proposal per
pattern and checks it against `guardrails.py`. It is kept as a baseline to compare
with the Cortex Agent (both write to `OPS.AGENT_PROPOSALS`, so
`mart_agent_evaluation` scores either).

Known limits:
- sees only the failing value and the allowed values, not the contract's other
  fields or the business definitions, so derivable cases become tickets;
- guardrails duplicate those in the `propose_decision` procedure and may drift;
- runs from a laptop, not in Snowflake.

Run (from the repo root):
    uv run --env-file dbt/.env python agent/dq_steward.py --dry-run
