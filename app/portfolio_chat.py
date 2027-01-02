"""Page "Portfolio chat": business questions on the published data.

The PORTFOLIO_CHAT_AGENT answers with Cortex Analyst on the semantic view
SV_CONTRACT_PORTFOLIO. Only reporting months with a FINAL release are in the marts
(WAP), so every answer is on final data. The page shows the agent's answer and,
under it, the SQL it generated with the result as a table (and a chart when the
result has one category and numbers). The SQL is read only and limited to 1,000 rows.
"""
import pandas as pd
import streamlit as st

import agents
import queries
from connection import run_query

SAMPLES = [
    "What is the total exposure by borrower type?",
    "How much new business did we acquire per month in 2024, and at what average rate?",
    "What is the net book value by product type and maturity?",
    "How concentrated is our exposure across customer groups, and our new business across dealers?",
    "Which 10 customer groups have the highest exposure?",
    "How much did we finance, and how much do customers pay back (payment multiple) by product type?",
]
FG, BG = "#185FA5", "#e6f1fb"  # blue: this page's colour


def result_block(sql_list: list, msg_idx: int) -> None:
    """Generated SQL with its result (table, and a bar chart when it fits)."""
    for i, sql in enumerate(sql_list):
        with st.expander("SQL and result" if len(sql_list) == 1 else f"SQL and result {i + 1}"):
            st.code(sql, language="sql")
            if not sql.lower().lstrip("( \n").startswith(("select", "with")):
                st.caption("Not a SELECT statement: not run.")
                continue
            try:
                df = run_query(queries.limited(sql))
            except Exception as exc:
                st.caption(f"Could not run the SQL: {exc}")
                continue
            st.dataframe(df, use_container_width=True, hide_index=True)
            numeric = [c for c in df.columns if pd.api.types.is_numeric_dtype(df[c])]
            other = [c for c in df.columns if c not in numeric]
            if len(other) == 1 and numeric and 1 < len(df) <= 50:
                st.bar_chart(df.set_index(other[0])[numeric[0]])


def send(text: str) -> None:
    history = st.session_state.setdefault("portfolio_chat", [])
    history.append({"role": "user", "text": text})
    with st.spinner("Looking it up…"):
        try:
            ans = agents.ask_portfolio([{"role": m["role"], "text": m["text"]} for m in history])
        except Exception as exc:
            history.pop()
            st.session_state["portfolio_error"] = str(exc)
            st.rerun()
    history.append({"role": "assistant", "text": ans["text"], "sql": ans["sql"],
                    "warnings": ans["warnings"]})
    st.rerun()


# ================================================================== page
st.markdown(
    f"""<div style="background:{BG};border-left:6px solid {FG};border-radius:0.4rem;
                    padding:0.7rem 1rem;margin:0.4rem 0 1rem 0">
          <div style="color:{FG};font-size:1.6rem;font-weight:700">💬 Portfolio chat</div>
          <div style="color:#333;font-size:0.95rem">Ask about exposure, book value, delinquencies,
          new business and concentration. Answers come from the published data only.</div>
        </div>""",
    unsafe_allow_html=True,
)

# -- which data the answers are on
try:
    months = run_query(queries.published_months())
except Exception:
    months = None

with st.sidebar:
    st.markdown("### Published data")
    if months is None or months.empty:
        st.caption("Nothing published yet. Publish a FINAL month with `dbt build --select tag:published`.")
    else:
        latest = months.iloc[0]
        st.markdown(f":green-background[**{latest['reporting_date']} · final**]")
        st.caption(f"{int(latest['contracts']):,} contracts · latest reporting month")
        if len(months) > 1:
            st.caption("Earlier months: " + ", ".join(str(d) for d in months["reporting_date"].iloc[1:]))
    st.divider()
    st.caption("Source: semantic view SV_CONTRACT_PORTFOLIO via the PORTFOLIO_CHAT_AGENT. "
               "Amounts are not currency-converted.")
    if st.session_state.get("portfolio_chat") and st.button("Clear conversation", use_container_width=True):
        st.session_state["portfolio_chat"] = []
        st.rerun()

if months is not None and months.empty:
    st.warning("No reporting month is published yet, so there is nothing to ask about.")

err = st.session_state.pop("portfolio_error", None)
if err:
    st.error(f"The portfolio agent could not be reached: {err}")

history = st.session_state.setdefault("portfolio_chat", [])

# -- sample questions to start
if not history:
    st.markdown("#### Try one of these")
    cols = st.columns(2)
    for i, q in enumerate(SAMPLES):
        if cols[i % 2].button(q, key=f"sample_{i}", use_container_width=True):
            send(q)

# -- conversation
for idx, m in enumerate(history):
    with st.chat_message(m["role"], avatar="💬" if m["role"] == "assistant" else "👤"):
        st.markdown(m["text"])
        if m.get("sql"):
            result_block(m["sql"], idx)
        for w in m.get("warnings") or []:
            st.warning(w)

prompt = st.chat_input("Ask a question about the portfolio")
if prompt:
    send(prompt)
