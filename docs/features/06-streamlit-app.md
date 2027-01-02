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
- 2027-01-01: The app focuses on the review work: problems (release status, key figures, quarantine, contract detail), decisions (propose) and approvals (approve / reject), plus agent log and recent decisions. Removed: triggered rules, trend per release, agent evaluation, reviewer acceptance (the evaluation stays available as `mart_agent_evaluation` / `mart_doc_check_evaluation` in SQL).
- 2027-01-01: Layout redesigned with Streamlit built-ins only (no custom CSS, so it also runs in Streamlit in Snowflake): sidebar with reporting month, release badge, refresh and a how-it-works note; bordered status strip (contracts, held back, quarantine share vs threshold, open items); tabs following the workflow `1 · Problems`, `2 · Decide`, `3 · Approve` (counts in the tab titles) and `Log`. Proposals are shown as cards (who proposed, old → new value, reason, Approve/Reject); a hint shows when approved decisions still need the apply build.
- 2027-01-01: Each workflow step has its own colour (Problems red, Decide orange, Approve green, Log grey), used for the selected tab and for a banner at the top of the tab, so it is obvious where you are. This is the one piece of custom CSS (tab selectors `data-baseweb="tab"`); if a Streamlit upgrade changes them, the tabs fall back to the default look and the banners still work.
- 2027-01-01: Chat with the DQ steward in tab 2 · Decide. The selected item's box has a switch (👤 Propose myself / 🤖 Ask the steward) and, next to it, a "Review all N open items" button. The chat calls the agent object with `SNOWFLAKE.CORTEX.DATA_AGENT_RUN` over the app's normal connection (`app/steward.py`), so it works locally and in Streamlit in Snowflake without a REST token; the conversation is kept in the Streamlit session and sent as history. The agent only proposes; "proposal saved" is shown only when the number of PROPOSED decisions actually went up (a guardrail rejection writes nothing). Agent name configurable with `APP_DQ_AGENT` (default `<database>.<schema>.DQ_STEWARD_AGENT`).
- 2027-01-02: Decide tab reworked (replaces the switch): counts and a "Let the steward review all N" button on one row, with a summary banner after a batch run (corrections, tickets, left open, per-item details); the item table at full width; below it the selected item with 👤 Your decision (form) and 🤖 Steward (chat) side by side, both always visible.
