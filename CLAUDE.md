# CLAUDE.md

Context and rules for working in this repository.

## Project
Snowflake + dbt bootcamp capstone: a pipeline that validates >1M leasing/financing cash flows, reconciles contract data with terms extracted from contract PDFs, releases only audited data (Write-Audit-Publish), and hands validated results to an AI agent that opens review tasks or closes cases as explained. A Streamlit app shows results, data quality, agent actions and a natural-language chat.

Full vision and design: `docs/PROJECT_SPEC.md`.

## Stack
Snowflake (native tables, Cortex extraction, Cortex Analyst, semantic views), dbt, Python, Streamlit, Airflow. Development on Windows.

## How we work (spec-driven)
- Every feature has a spec before code: `docs/features/NN-<name>.md` (goal, acceptance criteria, plan, tasks, decisions).
- Before implementing, read the feature spec and the relevant sections of `docs/PROJECT_SPEC.md`. Use plan mode for anything beyond a single small change.
- Implement one task at a time. After each task, check it against the acceptance criteria and tick the box.
- If a decision changes, update the feature spec (and PROJECT_SPEC if fundamental) first, then the code. Log it under "Decisions" with the date.
- Acceptance criteria should become dbt tests or evaluations wherever possible.

## Rules
- Synthetic and anonymised data only. Never real or employer data.
- Source data and anything derived from it (`data/`, the generated seeds `dq_expected_defects.csv` and `doc_check_ground_truth.csv`) is gitignored; regenerate it locally with the scripts in `generator/`.
- No credentials, keys or account identifiers in the repo. Use `.env` (gitignored) and `.env.example` with placeholders.
- Generic field names; snake_case in dbt.
- The agent and app read only from the PROD schema and the OPS tables.
- Agent guardrails live in code, not only in prompts: `agent/guardrails.py` (experimental Python agent) and the `propose_decision` procedure in `snowflake/05_agent_tools.sql` (Cortex Agent). Keep both in step.
- Every agent action and every publish attempt is logged.
- External actions stay in a sandbox or behind human approval.
- Raw data is never modified; corrections are applied as dbt overlays.

## Layout
- `data/` source files (semicolon CSV, PDFs, ground truth, test delivery); gitignored
- `generator/` defect delivery and contract PDFs with ground truth
- `snowflake/` numbered scripts 00-07 (reset, setup, loads, Cortex extraction, agent tools, Streamlit deployment) and agent definitions (`snowflake/agents/`)
- `dbt/` dbt project (staging, intermediate, marts, semantic, tests, macros, seeds)
- `agent/` **experimental** Python DQ steward (baseline only; production is the Cortex Agent, feature 10)
- `app/` Streamlit (pages Data quality and Portfolio chat)
- `airflow/dags/` orchestration
- `docs/` spec, feature specs, decisions, data-flow diagram
