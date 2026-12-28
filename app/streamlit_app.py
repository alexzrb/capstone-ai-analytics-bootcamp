"""Capstone app: data-quality page (v1).

Run locally from the repo root:
    uv run --env-file dbt/.env streamlit run app/streamlit_app.py
"""
import altair as alt
import streamlit as st

import queries
from connection import run_query

st.set_page_config(page_title="Contract data quality", layout="wide")
st.title("Contract data quality")

# ---------------------------------------------------------------- key figures
k = run_query(queries.kpis()).iloc[0]
st.caption(f"Reporting date: {k['reporting_date']} · last check: {k['last_check'] or 'no findings yet'}")

c1, c2, c3, c4 = st.columns(4)
contracts_q = int(k["contracts_total"]) - int(k["contracts_valid"])
cashflows_q = int(k["cashflows_total"]) - int(k["cashflows_valid"])
share = contracts_q / k["contracts_total"] * 100 if k["contracts_total"] else 0
c1.metric("Contracts", f"{int(k['contracts_total']):,}")
c2.metric("Contracts in quarantine", f"{contracts_q:,}", f"{share:.2f} %", delta_color="inverse")
c3.metric("Cash flows", f"{int(k['cashflows_total']):,}")
c4.metric("Cash flows held back", f"{cashflows_q:,}")

# ------------------------------------------------------------ failures by rule
st.subheader("Failures by rule")
rules = run_query(queries.failures_by_rule())
rules["label"] = rules["rule_id"] + " · " + rules["description"]
chart = (
    alt.Chart(rules)
    .mark_bar()
    .encode(
        x=alt.X("failures:Q", title="Failures"),
        y=alt.Y("label:N", sort=None, title=None),
        color=alt.Color("record_type:N", title="Record type"),
        tooltip=["rule_id", "description", "action", "failures"],
    )
)
st.altair_chart(chart, use_container_width=True)

# ----------------------------------------------------------------- quarantine
st.subheader("Quarantine")
q = run_query(queries.quarantine())
if q.empty:
    st.success("No records in quarantine.")
else:
    f1, f2, f3 = st.columns(3)
    types = f1.multiselect("Record type", sorted(q["record_type"].unique()))
    rule_ids = f2.multiselect("Rule", sorted(q["rule_id"].unique()))
    sources = f3.multiselect("Source system", sorted(q["source_system"].dropna().unique()))
    view = q
    if types:
        view = view[view["record_type"].isin(types)]
    if rule_ids:
        view = view[view["rule_id"].isin(rule_ids)]
    if sources:
        view = view[view["source_system"].isin(sources)]
    st.dataframe(view, use_container_width=True, hide_index=True)

    # ------------------------------------------------------------ drill-down
    st.subheader("Contract detail")
    keys = (
        view.dropna(subset=["contract_id", "source_system"])[["contract_id", "source_system"]]
        .drop_duplicates()
    )
    if keys.empty:
        st.info("No contract with a complete key in the current selection.")
    else:
        options = [f"{r.contract_id} | {r.source_system}" for r in keys.itertuples()]
        choice = st.selectbox("Select a quarantined contract", options)
        cid, src = [p.strip() for p in choice.split("|")]
        st.markdown("**Findings**")
        st.dataframe(
            q[(q["contract_id"] == cid) & (q["source_system"] == src)][
                ["record_type", "rule_id", "rule_description", "column_name", "failed_value"]
            ],
            use_container_width=True,
            hide_index=True,
        )
        st.markdown("**Contract record**")
        detail = run_query(queries.contract_detail(cid, src))
        st.dataframe(detail.T.rename(columns={0: "value"}), use_container_width=True)
