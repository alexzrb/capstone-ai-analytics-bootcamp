"""Capstone app: data-quality page (v1).

Run locally from the repo root:
    uv run --env-file dbt/.env streamlit run app/streamlit_app.py
"""
import streamlit as st

import queries
from config import QUARANTINE_THRESHOLD_PCT
from connection import run_query

st.set_page_config(page_title="Contract data quality", layout="wide")
st.title("Contract data quality")

# ---------------------------------------------------------------- key figures
k = run_query(queries.kpis()).iloc[0]
st.caption(f"Reporting date: {k['reporting_date']} · last check: {k['last_check'] or 'no findings yet'}")

contracts_total = int(k["contracts_total"])
contracts_q = contracts_total - int(k["contracts_valid"])
cashflows_total = int(k["cashflows_total"])
cashflows_q = cashflows_total - int(k["cashflows_valid"])
share = contracts_q / contracts_total * 100 if contracts_total else 0.0

r1 = st.columns(3)
r1[0].metric("Contracts", f"{contracts_total:,}")
r1[1].metric("Contracts in quarantine", f"{contracts_q:,}", f"{share:.3f} %", delta_color="inverse")
r1[2].metric("Valid contracts", f"{int(k['contracts_valid']):,}")

r2 = st.columns(3)
r2[0].metric("…with own findings", f"{int(k['contracts_own_findings']):,}")
r2[1].metric("…held back via cash flows", f"{int(k['contracts_via_cashflows']):,}",
             help="Contract has no finding itself, but at least one of its cash flows is quarantined.")
r2[2].metric("Cash flows held back", f"{cashflows_q:,}", f"of {cashflows_total:,}", delta_color="off")

if share <= QUARANTINE_THRESHOLD_PCT:
    st.success(f"Quarantine share {share:.3f} % is below the release threshold of {QUARANTINE_THRESHOLD_PCT:g} %.")
else:
    st.error(f"Quarantine share {share:.3f} % exceeds the release threshold of {QUARANTINE_THRESHOLD_PCT:g} % "
             "— this load would be blocked by the release gate.")

# ------------------------------------------------------------- triggered rules
st.subheader("Triggered rules")
trig = run_query(queries.triggered_rules())
if trig.empty:
    st.success("No rule was triggered.")
else:
    st.dataframe(
        trig,
        use_container_width=True,
        hide_index=True,
        column_config={
            "rule_id": "Rule",
            "description": "Description",
            "record_type": "Record type",
            "action": "Action",
            "source_system": "Source system",
            "affected_contracts": st.column_config.NumberColumn("Affected contracts", format="%d"),
            "pct_of_source_contracts": st.column_config.NumberColumn(
                "% of source system's contracts", format="%.3f %%"),
            "affected_cashflows": st.column_config.NumberColumn("Affected cash flows", format="%d"),
            "example_values": "Example values",
        },
    )
    st.caption("A contract can be affected by several rules, so the rows do not add up to the "
               "quarantine total. Rules with action 'warn_only' are reported here but do not quarantine.")

quiet = run_query(queries.rules_without_findings())
with st.expander(f"Rules without findings ({len(quiet)})"):
    st.dataframe(quiet, use_container_width=True, hide_index=True)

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
