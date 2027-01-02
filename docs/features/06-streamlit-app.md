# Feature 06: Streamlit app

## Goal
Reviewers and users see pipeline results, data quality, tasks and agent actions, and can approve or reject in one app.

## Acceptance criteria
(Rewritten 2027-01-02 to the current scope; the original plan had a pipeline-status page
and DQ charts per rule and run, replaced by the decisions below.)
- [x] Reads only the dbt schema (PROD side) and OPS
- [x] Runs locally (`uv run --env-file dbt/.env streamlit run app/streamlit_app.py`) and in Streamlit in Snowflake (`snowflake/07_streamlit_app.sql`)
- [x] Page Data quality: release status, status strip, tabs 1 · Problems (quarantine, contract detail), 2 · Decide, 3 · Approve, Log
- [x] Approve / reject buttons update OPS.DQ_DECISIONS
- [ ] DQ steward chat and "review all" write proposals that appear in 3 · Approve
- [ ] Page Portfolio chat: answers with the generated SQL and its result
- [x] Local run instructions in README

## Plan
Streamlit with two pages (`st.navigation`); Snowflake connection from `dbt/.env` locally and the app's Snowpark session in Snowflake; Streamlit built-in charts; agents called with `SNOWFLAKE.CORTEX.DATA_AGENT_RUN`.

## Files
- `streamlit_app.py` entry point and page menu
- `dq_review.py` page Data quality
- `portfolio_chat.py` page Portfolio chat
- `agents.py` agent calls · `queries.py` all SQL · `connection.py` · `config.py` · `environment.yml` (Snowflake packages)

## Decisions
- 2026-12-28: Develop locally, deploy to Streamlit in Snowflake later with `snow streamlit deploy` (warehouse runtime, Python 3.11-compatible code).
- 2027-01-02: Deployed without the Snowflake CLI: files uploaded to stage CAPSTONE_APP, app created with `CREATE STREAMLIT` (`snowflake/07_streamlit_app.sql`), warehouse runtime, Streamlit pinned to 1.51.0.
- 2026-12-28: One code base for both: local connection from dbt/.env, in Snowflake the active session via st.connection("snowflake").
- 2026-12-28: Until PROD exists, the app reads the development schema; schema is configured in one place.
- AI chat is feature 07 (separate page).
- 2027-01-01: The app focuses on the review work: problems (release status, key figures, quarantine, contract detail), decisions (propose) and approvals (approve / reject), plus agent log and recent decisions. Removed: triggered rules, trend per release, agent evaluation, reviewer acceptance (the evaluation stays available as `mart_agent_evaluation` / `mart_doc_check_evaluation` in SQL).
- 2027-01-01: Layout redesigned with Streamlit built-ins only (no custom CSS, so it also runs in Streamlit in Snowflake): sidebar with reporting month, release badge, refresh and a how-it-works note; bordered status strip (contracts, held back, quarantine share vs threshold, open items); tabs following the workflow `1 · Problems`, `2 · Decide`, `3 · Approve` (counts in the tab titles) and `Log`. Proposals are shown as cards (who proposed, old → new value, reason, Approve/Reject); a hint shows when approved decisions still need the apply build.
- 2027-01-01: Each workflow step has its own colour (Problems red, Decide orange, Approve green, Log grey), used for the selected tab and for a banner at the top of the tab, so it is obvious where you are. This is the one piece of custom CSS (tab selectors `data-baseweb="tab"`); if a Streamlit upgrade changes them, the tabs fall back to the default look and the banners still work.
- 2027-01-01: Chat with the DQ steward in tab 2 · Decide. The selected item's box has a switch (👤 Propose myself / 🤖 Ask the steward) and, next to it, a "Review all N open items" button. The chat calls the agent object with `SNOWFLAKE.CORTEX.DATA_AGENT_RUN` over the app's normal connection (`app/steward.py`), so it works locally and in Streamlit in Snowflake without a REST token; the conversation is kept in the Streamlit session and sent as history. The agent only proposes; "proposal saved" is shown only when the number of PROPOSED decisions actually went up (a guardrail rejection writes nothing). Agent name configurable with `APP_DQ_AGENT` (default `<database>.<schema>.DQ_STEWARD_AGENT`).
- 2027-01-02: Decide tab reworked (replaces the switch): counts and a "Let the steward review all N" button on one row, with a summary banner after a batch run (corrections, tickets, left open, per-item details); the item table at full width; below it the selected item with 👤 Your decision (form) and 🤖 Steward (chat) side by side, both always visible.
- 2027-01-02: The app has two pages (`st.navigation`): Data quality (`dq_review.py`) and Portfolio chat (`portfolio_chat.py`); `streamlit_app.py` is only the entry point. Both chats call their agent with `DATA_AGENT_RUN` through `app/agents.py` (renamed from `steward.py`). The portfolio page shows the published reporting months, sample questions, the answer, and per answer the generated SQL with its result (read only, max 1,000 rows, bar chart when the result is one category plus numbers). Agent name configurable with `APP_PORTFOLIO_AGENT`.
