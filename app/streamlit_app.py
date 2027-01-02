"""Capstone app: entry point with two pages.

- Data quality (dq_review.py): problems, decisions, approvals, DQ steward chat.
- Portfolio chat (portfolio_chat.py): questions on the published (FINAL) data.

Run locally from the repo root:
    uv run --env-file dbt/.env streamlit run app/streamlit_app.py
"""
import streamlit as st

st.set_page_config(page_title="Capstone contracts", layout="wide")

pages = st.navigation([
    st.Page("dq_review.py", title="Data quality", icon="🛡️", default=True),
    st.Page("portfolio_chat.py", title="Portfolio chat", icon="💬"),
])
pages.run()
