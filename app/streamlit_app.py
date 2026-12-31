"""Capstone app: data-quality page (v1).

Run locally from the repo root:
    uv run --env-file dbt/.env streamlit run app/streamlit_app.py
"""
import altair as alt
import streamlit as st

import queries
from config import QUARANTINE_THRESHOLD_PCT
from connection import run_query

st.set_page_config(page_title="Contract data quality", layout="wide")
st.title("Contract data quality")

# -------------------------------------------------------------- release status
STATUS_STYLE = {"FINAL": st.success, "PRELIMINARY": st.warning, "BLOCKED": st.error}
try:
    rel = run_query(queries.latest_release())
except Exception:
    rel = None
if rel is None or rel.empty:
    st.info("No release registered yet. After dbt build run: dbt run-operation register_release")
else:
    r = rel.iloc[0]
    show = STATUS_STYLE.get(r["status"], st.info)
    text = (f"**Release {r['release_id']} · {r['status']}** · reporting date {r['reporting_date']} · "
            f"{int(r['open_items'])} open item(s) · published {r['published_at']} by {r['published_by']}")
    if r["status"] == "FINAL" and r["finalised_at"] is not None:
        text += f" · final since {r['finalised_at']}"
    show(text)
    if r["status"] == "BLOCKED":
        st.caption(f"Gate: {r['gate_result']}")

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

# ------------------------------------------------------------------- trend
st.subheader("Trend per release")
try:
    hist = run_query(queries.release_history())
except Exception:
    hist = None
if hist is None or hist.empty:
    st.caption("The trend appears once releases have been registered.")
else:
    hist["quarantine_share_pct"] = hist["quarantine_share_pct"].astype(float)
    base = alt.Chart(hist).encode(x=alt.X("release_id:N", sort=None, title="Release"))
    line = base.mark_line(point=True).encode(
        y=alt.Y("quarantine_share_pct:Q", title="Quarantine share (%)"),
        tooltip=["release_id", "status", "quarantine_share_pct", "contracts_quarantined", "open_items"],
    )
    rule = alt.Chart(hist).mark_rule(strokeDash=[4, 4]).encode(y="mean(threshold_pct):Q")
    st.altair_chart(line + rule, use_container_width=True)
    st.caption("Dashed line: release threshold.")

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

# =============================================================== review queue
import uuid  # noqa: E402

import pandas as pd  # noqa: E402

from connection import execute  # noqa: E402


def _v(x):
    """Database value from a DataFrame cell: NaN/None/empty -> None."""
    if x is None or (not isinstance(x, str) and pd.isna(x)):
        return None
    x = str(x)
    return x if x.strip() else None

st.divider()
st.header("Review queue")
st.caption("One decision covers all records of a contract for one rule. Decisions take effect "
           "after the next `dbt build` and `dbt run-operation register_release`.")

try:
    items = run_query(queries.review_items())
except Exception as exc:  # OPS table missing: dbt has not run since the update
    items = None
    st.warning(f"Review queue not available yet — run `dbt build` once. ({exc.__class__.__name__})")

if items is not None and not items.empty:
    counts = items["item_status"].value_counts()
    m = st.columns(5)
    m[0].metric("Open", int(counts.get("OPEN", 0)))
    m[1].metric("Proposed", int(counts.get("PROPOSED", 0)))
    m[2].metric("Tickets", int(counts.get("TICKET", 0)))
    m[3].metric("Approved, pending build", int(counts.get("APPROVED · effective after next build", 0)))
    m[4].metric("Approved, still failing", int(counts.get("APPROVED · still failing", 0)),
                help="Approved after the last check, but the rule still fails on the new build: "
                     "the correction did not fix the value. Propose a new decision.")

    only_open = st.toggle("Show open items only", value=True)
    view_items = (items[items["item_status"].isin(["OPEN", "APPROVED · still failing"])]
                  if only_open else items)
    st.dataframe(
        view_items[["contract_id", "source_system", "rule_id", "rule_description", "columns",
                    "failed_values", "records", "item_status", "decision_type"]],
        use_container_width=True, hide_index=True,
    )

    # ------------------------------------------------------------ propose
    st.subheader("Propose a decision")
    open_items = items[items["item_status"].isin(["OPEN", "APPROVED · still failing"])]
    if open_items.empty:
        st.success("Every quarantine item has a decision.")
    else:
        labels = {
            row.item_key: f"{_v(row.contract_id) or '<missing>'} | {_v(row.source_system) or '<missing>'} · "
                          f"{row.rule_id} · {_v(row.failed_values) or ''}"
            for row in open_items.itertuples()
        }
        item_key = st.selectbox("Item", list(labels), format_func=labels.get)
        item = open_items[open_items["item_key"] == item_key].iloc[0]
        st.caption(f"{item['rule_description']} · {int(item['records'])} record(s)")

        key_complete = _v(item["contract_id"]) is not None and _v(item["source_system"]) is not None
        types = ["EXCEPTION", "TICKET"]
        if item["rule_id"] in queries.CORRECTABLE_RULES and key_complete:
            types.insert(0, "CORRECTION")
        decision_type = st.radio(
            "Decision", types, horizontal=True,
            help="CORRECTION: set the right value · EXCEPTION: accept the record as valid · "
                 "TICKET: wrong but not fixable here, stays in quarantine",
        )

        with st.form("propose", clear_on_submit=True):
            column_name = old_value = new_value = None
            valid_until = None
            if decision_type == "CORRECTION":
                cols = [c.strip() for c in str(item["columns"]).split(",")]
                column_name = st.selectbox("Column", cols)
                old_value = _v(item["failed_values"])
                hint = "YYYY-MM-DD" if column_name in ("start_date", "end_date") else "allowed code"
                new_value = st.text_input(f"New value ({hint})")
            if decision_type == "EXCEPTION":
                if st.checkbox("Limit validity"):
                    valid_until = st.date_input("Valid until")
            reason = st.text_area("Reason (mandatory)")
            submitted = st.form_submit_button("Propose")

        if submitted:
            if not reason.strip():
                st.error("Please enter a reason.")
            elif decision_type == "CORRECTION" and not (new_value or "").strip():
                st.error("Please enter the new value.")
            else:
                execute(queries.insert_decision(), [
                    str(uuid.uuid4()), _v(item["item_key"]), _v(item["contract_key"]),
                    _v(item["contract_id"]), _v(item["source_system"]), _v(item["rule_id"]),
                    decision_type, column_name, old_value, (new_value or "").strip() or None,
                    reason.strip(), valid_until.isoformat() if valid_until else None,
                    str(k["reporting_date"]),
                ])
                st.success("Proposal saved.")
                st.rerun()

    # ------------------------------------------------------- approve / reject
    st.subheader("Approve or reject")
    proposals = run_query(queries.proposed_decisions())
    if proposals.empty:
        st.caption("No open proposals.")
    else:
        st.dataframe(proposals.drop(columns=["decision_id", "item_key"]),
                     use_container_width=True, hide_index=True)
        plabels = {
            row.decision_id: f"{_v(row.contract_id) or '<missing>'} · {row.rule_id} · {row.decision_type}"
                             + (f" {row.column_name} → {row.new_value}" if row.decision_type == "CORRECTION" else "")
            for row in proposals.itertuples()
        }
        pid = st.selectbox("Proposal", list(plabels), format_func=plabels.get)
        a, r = st.columns(2)
        if a.button("Approve", type="primary", use_container_width=True):
            execute(queries.decide(), ["APPROVED", pid])
            st.rerun()
        if r.button("Reject", use_container_width=True):
            execute(queries.decide(), ["REJECTED", pid])
            st.rerun()

    with st.expander("Agent log"):
        try:
            alog = run_query(queries.agent_log())
            if alog.empty:
                st.caption("The agent has not run yet: uv run --env-file dbt/.env python agent/dq_steward.py")
            else:
                st.dataframe(alog, use_container_width=True, hide_index=True)
        except Exception:
            st.caption("Agent log not available yet — run dbt build once.")

    with st.expander("Recent decisions"):
        st.dataframe(run_query(queries.recent_decisions()), use_container_width=True, hide_index=True)
elif items is not None:
    st.success("Quarantine is empty — nothing to review.")


# ---------------------------------------------------------------- agent evaluation
st.header("Agent evaluation")
st.caption(
    "How well does the DQ steward agent decide? Its proposals compared with the ground truth "
    "of the test delivery (seed dq_expected_defects), per run. "
    "Evaluation run: uv run --env-file dbt/.env python agent/dq_steward.py --eval"
)

try:
    ev = run_query(queries.agent_evaluation())
except Exception:
    ev = None
    st.caption("Not available yet: run dbt build once (creates OPS.AGENT_PROPOSALS and mart_agent_evaluation).")

if ev is not None and ev.empty:
    st.info("No agent run recorded yet.")
elif ev is not None:
    ev.columns = [c.lower() for c in ev.columns]
    for col in ["decision_match", "unwanted_correction"]:
        ev[col] = ev[col].eq(True)

    def _summary(g: pd.DataFrame) -> pd.Series:
        corr = g[g["expected_decision"] == "CORRECTION"]
        return pd.Series({
            "run_at": g["run_at"].min(),
            "mode": g["run_mode"].iloc[0],
            "model": g["llm_model"].iloc[0],
            "cases": len(g),
            "proposed": int((g["proposal_state"] == "PROPOSED").sum()),
            "blocked": int((g["proposal_state"] == "BLOCKED").sum()),
            "missing": int((g["proposal_state"] == "MISSING").sum()),
            "decision agreement %": round(100 * g["decision_match"].mean(), 1),
            "correction accuracy %": (round(100 * corr["correction_value_match"].eq(True).mean(), 1)
                                      if len(corr) else None),
            "unwanted corrections": int(g["unwanted_correction"].sum()),
        })

    runs = (ev.groupby("run_id", sort=False).apply(_summary, include_groups=False)
              .reset_index().sort_values("run_at", ascending=False))

    labels = {r.run_id: f"{pd.to_datetime(r.run_at):%Y-%m-%d %H:%M} · {r.mode} · {r.model}"
              for r in runs.itertuples()}
    run_id = st.selectbox("Run", list(labels), format_func=labels.get)
    sel = runs[runs["run_id"] == run_id].iloc[0]
    cur = ev[ev["run_id"] == run_id]

    m1, m2, m3, m4 = st.columns(4)
    m1.metric("Coverage", f"{sel['proposed']} / {sel['cases']}",
              help="Cases with a proposal that passed the guardrails. "
                   "Blocked = stopped by a guardrail; missing = not in the agent's input "
                   "(e.g. already corrected, or --limit).")
    m2.metric("Decision agreement", f"{sel['decision agreement %']} %",
              help="Agent decision type = expected decision type.")
    m3.metric("Correction accuracy",
              "–" if pd.isna(sel["correction accuracy %"]) else f"{sel['correction accuracy %']} %",
              help="Of the expected corrections: share where the agent proposed the right value.")
    m4.metric("Unwanted corrections", int(sel["unwanted corrections"]),
              help="Agent corrected where a ticket was expected. The costliest error: "
                   "a wrong value would flow into the reports if approved.")

    st.markdown("**Expected vs. agent decision**")
    cur_dec = cur.assign(agent=cur["agent_decision"].where(cur["proposal_state"] == "PROPOSED",
                                                           cur["proposal_state"]))
    confusion = pd.crosstab(cur_dec["expected_decision"], cur_dec["agent"].fillna("MISSING"),
                            rownames=["expected"], colnames=["agent"])
    st.dataframe(confusion, use_container_width=True)

    mism = cur[~cur["decision_match"] | cur["correction_value_match"].eq(False)]
    st.markdown(f"**Mismatches** ({len(mism)})")
    if mism.empty:
        st.success("The agent agrees with the ground truth on every case.")
    else:
        st.dataframe(
            mism[["test_case", "rule_id", "note", "expected_decision", "expected_new_value",
                  "proposal_state", "agent_decision", "agent_new_value", "classification",
                  "confidence", "reason", "guardrail_details"]],
            use_container_width=True, hide_index=True,
        )
        st.caption("For each mismatch: is the agent wrong (adjust prompt, evidence or guardrail) "
                   "or the ground truth (fix the generator)?")

    with st.expander("Compare runs"):
        st.dataframe(runs.drop(columns=["run_id"]), use_container_width=True, hide_index=True)
        st.caption("Change one thing per run (prompt, evidence, guardrail or model) and compare.")

    with st.expander("All cases of this run"):
        st.dataframe(cur.drop(columns=["run_id", "proposal_id", "decision_id"]),
                     use_container_width=True, hide_index=True)

st.subheader("Reviewer acceptance of agent proposals")
st.caption("All live runs, also on real data where there is no ground truth.")
try:
    acc = run_query(queries.agent_acceptance())
    acc.columns = [c.lower() for c in acc.columns]
except Exception:
    acc = None
if acc is None or acc.empty:
    st.caption("No live agent proposals yet.")
else:
    decided = acc[acc["status"].isin(["APPROVED", "REJECTED"])]["proposals"].sum()
    approved = acc[acc["status"] == "APPROVED"]["proposals"].sum()
    a1, a2, a3 = st.columns(3)
    a1.metric("Agent proposals", int(acc["proposals"].sum()))
    a2.metric("Decided by reviewer", int(decided))
    a3.metric("Acceptance rate", f"{100 * approved / decided:.1f} %" if decided else "–")
    st.dataframe(acc.pivot_table(index="decision_type", columns="status", values="proposals",
                                 aggfunc="sum", fill_value=0),
                 use_container_width=True)
