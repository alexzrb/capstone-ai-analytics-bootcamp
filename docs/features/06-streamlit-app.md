# Feature 06: Streamlit app

## Goal
Reviewers and users see pipeline results, data quality, tasks and agent actions, and can approve or reject in one app.

## Acceptance criteria
- [ ] Navigation to all views; reads only PROD and OPS
- [ ] Pipeline status: last successful build, last publish and blocked attempts, row counts per layer, quarantined records, pending reviews
- [ ] Data-quality dashboard: bar chart failures by rule, line chart failure rate per run, filterable quarantine table, correction status
- [ ] Review: per task, system vs extracted values, PDF link, rule results, agent reasoning, approve / reject buttons that update OPS
- [ ] Agent log: action history, guardrail results, accuracy vs ground truth
- [ ] Local run instructions in README

## Plan
Multipage Streamlit app; Snowflake connection via env vars; simple charts with Streamlit/Altair.

## Build order (2026-12-28)
1. Data-quality page (v1): key figures, failures by rule, quarantine table, contract drill-down
2. Release status badge and trend (from OPS.RELEASES and quarantine snapshots per release)
3. Approve / reject of exceptions and corrections (feature 09a), first manual, then agent proposals

## Tasks
1. App skeleton and connection
2. Pipeline status page
3. Data-quality dashboard
4. Review page with approve/reject
5. Agent log page

## Decisions
- 2026-12-28: Develop locally, deploy to Streamlit in Snowflake later with `snow streamlit deploy` (warehouse runtime, Python 3.11-compatible code).
- 2026-12-28: One code base for both: local connection from dbt/.env, in Snowflake the active session via st.connection("snowflake").
- 2026-12-28: Until PROD exists, the app reads the development schema; schema is configured in one place.
- AI chat is feature 07 (separate page).
