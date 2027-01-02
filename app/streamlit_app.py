"""Capstone app: data-quality review (problems, decisions, approvals).

Layout: sidebar (context) · status strip · tabs following the workflow
(1 Problems → 2 Decide → 3 Approve) · Log.

Run locally from the repo root:
    uv run --env-file dbt/.env streamlit run app/streamlit_app.py
"""
import uuid

import pandas as pd
import streamlit as st

import queries
import steward
from config import QUARANTINE_THRESHOLD_PCT
from connection import call_value, execute, run_query

st.set_page_config(page_title="Contract data quality", layout="wide")

STATUS_COLOR = {"FINAL": "green", "PRELIMINARY": "orange", "BLOCKED": "red", "REOPENED": "blue"}
OPEN_STATES = ["OPEN", "APPROVED · still failing"]
PENDING_BUILD = "APPROVED · effective after next build"
APPLY_CMD = "dbt build --select source:ops.dq_decisions+ --exclude tag:published"


def _v(x):
    """Database value from a DataFrame cell: NaN/None/empty -> None."""
    if x is None or (not isinstance(x, str) and pd.isna(x)):
        return None
    x = str(x)
    return x if x.strip() else None


def badge(status: str) -> str:
    return f":{STATUS_COLOR.get(status, 'gray')}-background[**{status}**]"


def safe_query(sql_fn):
    try:
        return run_query(sql_fn())
    except Exception:  # OPS table missing: dbt has not run yet
        return None



# Step colours: used for the selected tab and the banner at the top of each tab.
STEPS = [  # (tab colour, light background)
    ("#d33f49", "#fdecee"),   # 1 Problems  - red
    ("#e08a00", "#fff4e0"),   # 2 Decide    - orange
    ("#2e9d5b", "#e8f6ee"),   # 3 Approve   - green
    ("#5b6b7f", "#eef1f5"),   # Log         - grey
]

_tab_css = "\n".join(
    f"""div[data-baseweb="tab-list"] button:nth-child({i + 1})[aria-selected="true"] {{
            background:{bg}; border-bottom:4px solid {fg} !important; }}
        div[data-baseweb="tab-list"] button:nth-child({i + 1})[aria-selected="true"] p {{ color:{fg}; }}"""
    for i, (fg, bg) in enumerate(STEPS)
)
st.markdown(f"""<style>
    div[data-baseweb="tab-list"] {{ gap: 0.5rem; }}
    div[data-baseweb="tab-list"] button {{
        padding: 0.6rem 1.2rem; border-radius: 0.5rem 0.5rem 0 0; }}
    div[data-baseweb="tab-list"] button p {{ font-size: 1.1rem; font-weight: 600; }}
    div[data-baseweb="tab-highlight"] {{ display: none; }}
    {_tab_css}
</style>""", unsafe_allow_html=True)


def banner(step: int, title: str, text: str) -> None:
    """Coloured banner at the top of a tab, so it is obvious where you are."""
    fg, bg = STEPS[step]
    st.markdown(
        f"""<div style="background:{bg};border-left:6px solid {fg};border-radius:0.4rem;
                        padding:0.7rem 1rem;margin:0.4rem 0 1rem 0">
              <div style="color:{fg};font-size:1.35rem;font-weight:700">{title}</div>
              <div style="color:#333;font-size:0.95rem">{text}</div>
            </div>""",
        unsafe_allow_html=True,
    )


# ================================================================== data
rel = safe_query(queries.latest_release)
r = None if rel is None or rel.empty else rel.iloc[0]
k = run_query(queries.kpis()).iloc[0]
q = run_query(queries.quarantine())
items = safe_query(queries.review_items)
proposals = safe_query(queries.proposed_decisions)

contracts_total = int(k["contracts_total"])
contracts_q = contracts_total - int(k["contracts_valid"])
cashflows_total = int(k["cashflows_total"])
cashflows_q = cashflows_total - int(k["cashflows_valid"])
share = contracts_q / contracts_total * 100 if contracts_total else 0.0

counts = items["item_status"].value_counts() if items is not None else pd.Series(dtype=int)
n_open = int(sum(counts.get(s, 0) for s in OPEN_STATES))
n_proposed = 0 if proposals is None else len(proposals)
n_pending = int(counts.get(PENDING_BUILD, 0))

# ------------------------------------------------ decide: form and steward chat
def propose_form(item) -> None:
    key_complete = _v(item["contract_id"]) is not None and _v(item["source_system"]) is not None
    dtypes = ["EXCEPTION", "TICKET"]
    if item["rule_id"] in queries.CORRECTABLE_RULES and key_complete:
        dtypes.insert(0, "CORRECTION")
    decision_type = st.radio(
        "Decision", dtypes, horizontal=True,
        help="CORRECTION: set the right value · EXCEPTION: accept the record as valid · "
             "TICKET: wrong but not fixable here, stays in quarantine")

    with st.form("propose", clear_on_submit=True, border=False):
        column_name = old_value = new_value = None
        valid_until = None
        if decision_type == "CORRECTION":
            cols = [x.strip() for x in str(item["columns"]).split(",")]
            column_name = st.selectbox("Column", cols)
            old_value = _v(item["failed_values"])
            hint = "YYYY-MM-DD" if column_name in ("start_date", "end_date") else "allowed code"
            st.caption(f"Current value: `{old_value}`")
            new_value = st.text_input(f"New value ({hint})")
        if decision_type == "EXCEPTION":
            if st.checkbox("Limit validity"):
                valid_until = st.date_input("Valid until")
        reason = st.text_area("Reason (mandatory)")
        submitted = st.form_submit_button("Propose", type="primary", use_container_width=True)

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
            st.toast("Proposal saved — see tab 3 · Approve.")
            st.rerun()


def _send(chat_key: str, text: str) -> None:
    """Add the user message, ask the agent, store the answer."""
    history = st.session_state.setdefault("chats", {}).setdefault(chat_key, [])
    history.append({"role": "user", "text": text})
    with st.spinner("The steward is reviewing…"):
        try:
            before = int(call_value(queries.count_open_proposals()) or 0)
            ans = steward.ask(history)
            new = int(call_value(queries.count_open_proposals()) or 0) - before
        except Exception as exc:
            history.pop()
            st.error(f"The steward could not be reached: {exc}")
            return
    history.append({"role": "assistant", "text": ans["text"], "tools": ans["tools"],
                    "warnings": ans["warnings"], "new_proposals": max(new, 0)})
    if new:
        st.cache_data.clear()  # new proposals: refresh counts and tab 3
    st.rerun()


def steward_chat(chat_key: str, first_prompt: str) -> None:
    history = st.session_state.setdefault("chats", {}).setdefault(chat_key, [])
    if not history:
        st.caption("Ask the steward to review this item: it checks the rule, the business "
                   "definitions and the contract, and proposes a decision if one is clear.")
        if st.button(f"▶ {first_prompt}", type="primary", use_container_width=True,
                     key=f"start_{chat_key}"):
            _send(chat_key, first_prompt)

    for m in history:
        with st.chat_message(m["role"], avatar="🤖" if m["role"] == "assistant" else "👤"):
            st.markdown(m["text"])
            if m.get("tools"):
                st.caption("Tools used: " + ", ".join(dict.fromkeys(m["tools"])))
            if m.get("new_proposals"):
                n = m["new_proposals"]
                st.success(f"{n} proposal{'s' if n > 1 else ''} saved · waiting in 3 · Approve")
            for w in m.get("warnings") or []:
                st.warning(w)

    if history:
        with st.form(f"ask_{chat_key}", clear_on_submit=True, border=False):
            q1, q2 = st.columns([5, 1])
            text = q1.text_input("Message", placeholder="Ask a follow-up, e.g. why not an exception?",
                                 label_visibility="collapsed")
            sent = q2.form_submit_button("Send", use_container_width=True)
        if sent and text.strip():
            _send(chat_key, text.strip())
        if st.button("Clear conversation", key=f"clear_{chat_key}"):
            st.session_state["chats"][chat_key] = []
            st.rerun()


def review_all(n_open_items: int) -> None:
    """Batch run: the steward reviews every open item; keep a summary for the banner."""
    st.cache_data.clear()
    before = run_query(queries.proposed_decisions())
    before_ids = set(before["decision_id"]) if not before.empty else set()
    with st.spinner(f"The steward is reviewing {n_open_items} open items… this can take a few minutes"):
        try:
            ans = steward.ask([{"role": "user", "text": "Review all open items."}])
        except Exception as exc:
            st.session_state["batch_result"] = {"error": str(exc)}
            st.rerun()
    st.cache_data.clear()
    after = run_query(queries.proposed_decisions())
    new = after[~after["decision_id"].isin(before_ids)] if not after.empty else after
    st.session_state["batch_result"] = {
        "reviewed": n_open_items,
        "corrections": int((new["decision_type"] == "CORRECTION").sum()) if not new.empty else 0,
        "tickets": int((new["decision_type"] == "TICKET").sum()) if not new.empty else 0,
        "exceptions": int((new["decision_type"] == "EXCEPTION").sum()) if not new.empty else 0,
        "left_open": max(n_open_items - len(new), 0),
        "new": new,
        "text": ans["text"],
        "warnings": ans["warnings"],
    }
    st.rerun()


def batch_banner() -> None:
    res = st.session_state.get("batch_result")
    if not res:
        return
    if "error" in res:
        st.error(f"The steward could not be reached: {res['error']}")
        return
    parts = [f"{res['corrections']} correction(s)", f"{res['tickets']} ticket(s)"]
    if res["exceptions"]:
        parts.append(f"{res['exceptions']} exception(s)")
    msg = (f"🤖 **Reviewed {res['reviewed']} items:** " + " and ".join([", ".join(parts[:-1]), parts[-1]])
           + f" proposed, {res['left_open']} left open. → Review them in **3 · Approve**")
    st.info(msg)
    with st.expander("What the steward did"):
        if not res["new"].empty:
            st.dataframe(res["new"][["contract_id", "source_system", "rule_id", "decision_type",
                                     "column_name", "old_value", "new_value", "reason"]],
                         use_container_width=True, hide_index=True)
        st.markdown(res["text"])
        for w in res["warnings"]:
            st.warning(w)
    if st.button("Dismiss summary"):
        st.session_state.pop("batch_result", None)
        st.rerun()


# ================================================================ sidebar
with st.sidebar:
    st.markdown("### Reporting month")
    st.markdown(f"**{k['reporting_date']}**")
    st.caption(f"Last check: {k['last_check'] or 'no findings yet'}")

    st.markdown("### Release")
    if r is None:
        st.caption("No release registered yet.\n\n`dbt run-operation register_release`")
    else:
        st.markdown(f"{badge(r['status'])} · v{int(r['version'])}")
        st.caption(f"{int(r['open_items'])} open item(s) at registration\n\n"
                   f"Registered {r['published_at']} by {r['published_by']}")
        if r["status"] == "FINAL" and r["finalised_at"] is not None:
            st.caption(f"Final since {r['finalised_at']}")
        if r["status"] == "BLOCKED":
            st.caption(f"Gate: {r['gate_result']}")

    st.divider()
    if st.button("↻ Refresh", use_container_width=True):
        st.rerun()

    st.divider()
    st.markdown("### How it works")
    st.caption(
        "1. **Problems** — what is held back and why\n"
        "2. **Decide** — propose a correction, exception or ticket\n"
        "3. **Approve** — approve or reject proposals (yours and the agent's)\n\n"
        f"Then apply: `{APPLY_CMD}`\n\n"
        "and register: `dbt run-operation register_release`"
    )

# ================================================================= header
h1, h2 = st.columns([4, 1])
h1.title("Contract data quality")
if r is not None:
    h2.markdown(f"#### {badge(r['status'])} · v{int(r['version'])}")

# ----------------------------------------------------------- status strip
with st.container(border=True):
    m = st.columns(4)
    m[0].metric("Contracts", f"{contracts_total:,}")
    m[1].metric("Held back", f"{contracts_q:,}",
                help="Contracts in quarantine: own findings or a quarantined cash flow.")
    m[2].metric("Quarantine share", f"{share:.3f} %",
                f"threshold {QUARANTINE_THRESHOLD_PCT:g} %",
                delta_color="normal" if share <= QUARANTINE_THRESHOLD_PCT else "inverse")
    m[3].metric("Open items", n_open,
                help="Items with no decision yet, a rejected one, or an approved correction that still fails.")
    if share > QUARANTINE_THRESHOLD_PCT:
        st.error(f"Quarantine share exceeds the {QUARANTINE_THRESHOLD_PCT:g} % threshold "
                 "— the release gate would block this load.")

# ================================================================== tabs
t_prob, t_dec, t_app, t_log = st.tabs([
    f"1 · Problems ({contracts_q})",
    f"2 · Decide ({n_open})",
    f"3 · Approve ({n_proposed})",
    "Log",
])

# -------------------------------------------------------------- problems
with t_prob:
    banner(0, "1 · Problems", "What is held back, and why. Pick a contract to see its findings and record.")
    s = st.columns(3)
    s[0].metric("…with own findings", f"{int(k['contracts_own_findings']):,}")
    s[1].metric("…held back via cash flows", f"{int(k['contracts_via_cashflows']):,}",
                help="Contract has no finding itself, but at least one of its cash flows is quarantined.")
    s[2].metric("Cash flows held back", f"{cashflows_q:,}", f"of {cashflows_total:,}", delta_color="off")

    if q.empty:
        st.success("No records in quarantine.")
    else:
        with st.container(border=True):
            st.markdown("#### Quarantine")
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

        with st.container(border=True):
            st.markdown("#### Contract detail")
            keys = (view.dropna(subset=["contract_id", "source_system"])[["contract_id", "source_system"]]
                    .drop_duplicates())
            if keys.empty:
                st.info("No contract with a complete key in the current selection.")
            else:
                options = [f"{row.contract_id} | {row.source_system}" for row in keys.itertuples()]
                choice = st.selectbox("Quarantined contract", options)
                cid, src = [p.strip() for p in choice.split("|")]
                left, right = st.columns([3, 2])
                left.markdown("**Findings**")
                left.dataframe(
                    q[(q["contract_id"] == cid) & (q["source_system"] == src)][
                        ["record_type", "rule_id", "rule_description", "column_name", "failed_value"]],
                    use_container_width=True, hide_index=True)
                right.markdown("**Contract record**")
                detail = run_query(queries.contract_detail(cid, src))
                right.dataframe(detail.T.rename(columns={0: "value"}), use_container_width=True)

# ---------------------------------------------------------------- decide
with t_dec:
    banner(1, "2 · Decide", "Let the steward review everything, then decide what is left — "
                            "yourself or together with the steward.")
    if items is None:
        st.warning("Review queue not available yet — run `dbt build` once.")
    elif items.empty:
        st.success("Quarantine is empty — nothing to decide.")
    else:
        open_items = items[items["item_status"].isin(OPEN_STATES)]

        # -- counts + batch review, one row
        c = st.columns([1, 1, 1, 1, 2.2])
        c[0].metric("Open", int(counts.get("OPEN", 0)))
        c[1].metric("Still failing", int(counts.get("APPROVED · still failing", 0)),
                    help="Approved, but the rule still fails after the build: decide again.")
        c[2].metric("Tickets", int(counts.get("TICKET", 0)))
        c[3].metric("Waiting for approval", n_proposed)
        with c[4]:
            st.write("")
            if st.button(f"🤖 Let the steward review all {len(open_items)}", type="primary",
                         use_container_width=True, disabled=open_items.empty,
                         help="The steward reviews every open item. Its proposals land in 3 · Approve."):
                review_all(len(open_items))
        batch_banner()

        # -- item table, full width
        with st.container(border=True):
            st.markdown("#### Items")
            only_open = st.toggle("Show open items only", value=True)
            view_items = open_items if only_open else items
            st.dataframe(
                view_items[["contract_id", "source_system", "rule_id", "rule_description", "columns",
                            "failed_values", "records", "item_status", "decision_type"]],
                use_container_width=True, hide_index=True)

        # -- selected item workspace: your decision | steward
        if open_items.empty:
            st.success("Every quarantine item has a decision.")
        else:
            with st.container(border=True):
                labels = {
                    row.item_key: f"{_v(row.contract_id) or '<missing>'} | "
                                  f"{_v(row.source_system) or '<missing>'} · {row.rule_id} · "
                                  f"{_v(row.failed_values) or ''}"
                    for row in open_items.itertuples()
                }
                item_key = st.selectbox("Selected item", list(labels), format_func=labels.get)
                item = open_items[open_items["item_key"] == item_key].iloc[0]
                st.markdown(f"### {_v(item['contract_id']) or '<missing>'} · "
                            f"{_v(item['source_system']) or ''} · rule {item['rule_id']}")
                st.caption(f"{item['rule_description']} · failed value(s): "
                           f"`{_v(item['failed_values']) or '∅'}` · {int(item['records'])} record(s)")

                mine, agent = st.columns(2, gap="large")
                with mine:
                    with st.container(border=True):
                        st.markdown("#### 👤 Your decision")
                        propose_form(item)
                with agent:
                    with st.container(border=True):
                        st.markdown("#### 🤖 Steward")
                        steward_chat(item_key, f"Review item {item_key}.")
        st.caption("One decision covers all records of a contract for one rule.")

# --------------------------------------------------------------- approve
with t_app:
    banner(2, "3 · Approve", "Approve or reject the proposals — yours and the agent's.")
    if proposals is None:
        st.warning("Decisions table not available yet — run `dbt build` once.")
    elif proposals.empty:
        st.success("No proposals waiting for approval.")
    else:
        for p in proposals.itertuples():
            by_agent = "AGENT" in str(p.proposed_by).upper()
            who = f"🤖 {p.proposed_by}" if by_agent else f"👤 {p.proposed_by}"
            with st.container(border=True):
                info, change, act = st.columns([3, 3, 1.3])
                info.markdown(f"**{_v(p.contract_id) or '<missing>'}** · {_v(p.source_system) or ''}  \n"
                              f"Rule **{p.rule_id}** · :blue-background[{p.decision_type}]")
                info.caption(f"{who} · {p.proposed_at}")
                if p.decision_type == "CORRECTION":
                    change.markdown(f"`{p.column_name}`: ~~{_v(p.old_value) or '∅'}~~ → **{p.new_value}**")
                elif p.decision_type == "EXCEPTION":
                    until = f" until {p.valid_until}" if _v(p.valid_until) else ""
                    change.markdown(f"Accept the record as valid{until}")
                else:
                    change.markdown("Open a ticket — record stays in quarantine")
                change.caption(f"Reason: {p.reason}")
                if act.button("Approve", key=f"ok_{p.decision_id}", type="primary",
                              use_container_width=True):
                    execute(queries.decide(), ["APPROVED", p.decision_id])
                    st.rerun()
                if act.button("Reject", key=f"no_{p.decision_id}", use_container_width=True):
                    execute(queries.decide(), ["REJECTED", p.decision_id])
                    st.rerun()

    if n_pending:
        st.info(f"**{n_pending} approved decision(s) not applied yet.** Apply and register:\n\n"
                f"`{APPLY_CMD}`\n\n`dbt run-operation register_release`")

# ------------------------------------------------------------------- log
with t_log:
    banner(3, "Log", "Recent decisions and everything the agent did.")
    with st.container(border=True):
        st.markdown("#### Recent decisions")
        rd = safe_query(queries.recent_decisions)
        if rd is None or rd.empty:
            st.caption("No decisions yet.")
        else:
            st.dataframe(rd, use_container_width=True, hide_index=True)
    with st.container(border=True):
        st.markdown("#### Agent log")
        alog = safe_query(queries.agent_log)
        if alog is None:
            st.caption("Agent log not available yet — run dbt build once.")
        elif alog.empty:
            st.caption("The agent has not run yet.")
        else:
            st.dataframe(alog, use_container_width=True, hide_index=True)
