-- =============================================================================
-- 05_agent_tools.sql
-- Custom tools of the Cortex Agent DQ_STEWARD_AGENT (feature 10), as stored
-- procedures. Safe to re-run (CREATE OR REPLACE).
--
-- The procedures run with owner's rights, so unqualified table names resolve to
-- the schema they are created in (the dbt schema). The OPS schema is derived as
-- <schema>_OPS, the same convention as the dbt macro ops_schema().
--
-- Before running: set the database, schema and warehouse below (placeholders in
-- the repo version), and run dbt build once (seeds, models, column comments).
-- =============================================================================

SET db_name     = '<YOUR_DATABASE>';
SET schema_name = '<YOUR_SCHEMA>';
SET wh_name     = '<YOUR_WAREHOUSE>';

USE WAREHOUSE IDENTIFIER($wh_name);
USE DATABASE  IDENTIFIER($db_name);
USE SCHEMA    IDENTIFIER($schema_name);


-- -----------------------------------------------------------------------------
-- Tool 1: get_rule_context(rule_id)
-- Everything the agent needs to understand a rule:
--   rule      : description, check type, the column it checks, reference seed
--   allowed   : allowed values with their names (allowed_values rules only)
--   fields    : business definition of each related column (dbt column
--               descriptions, persisted as Snowflake column comments)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE get_rule_context(rule_id VARCHAR)
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'run'
COMMENT = 'DQ agent tool: rule description, allowed values and business definitions of the related fields'
AS
$$
import re

# Columns whose definitions matter for a rule, beyond the checked column itself:
# the fields a value can be derived from (business definitions in stg_contracts.yml).
RELATED = {
    "C01": ["end_date", "delinquent_amount", "delinquent_days"],          # status from end date + overdue
    "C02": ["balloon_residual_value", "rv_guarantee_flag"],               # leasing vs standard financing
    "C03": ["borrower_country_code"],                                     # currency of the borrower country
    "C04": ["number_of_restructurings"],                                  # flag from number of restructurings
    "C05": ["delinquent_days"],
    "C06": ["financial_product_group_code", "balloon_residual_value"],    # N for standard financing
    "C07": ["rating_code", "score", "risk_scorecard", "customer_group_id"],  # borrower type from risk fields
    "C10": ["list_price"],                                                # used vehicles have no list price
    "C11": ["contract_id", "source_system"],
    "C12": ["start_date", "end_date", "acquisition_date"],
    "C15": ["contract_id", "source_system"],
    "F01": ["contract_id", "source_system"],
    "F02": ["cash_flow_date", "cash_flow_amount"],
}
IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def run(session, rule_id):
    rule_id = (rule_id or "").strip().upper()
    rows = session.sql(
        "select rule_id, record_type, column_name, check_type, reference_seed, action, description "
        "from dq_rules where upper(rule_id) = ?", params=[rule_id]).collect()
    if not rows:
        return {"error": f"Unknown rule {rule_id}. Known rules are in table dq_rules."}
    rule = {k.lower(): v for k, v in rows[0].as_dict().items()}

    # allowed values from the reference seed (code + name)
    allowed = []
    seed, col = rule.get("reference_seed"), rule.get("column_name")
    if rule.get("check_type") == "allowed_values" and seed and col \
            and IDENT.match(seed) and IDENT.match(col):
        seed_cols = [c.name.lower() for c in session.table(seed).schema.fields]
        name_col = next((c for c in seed_cols if c != col.lower()), None)
        sql = f"select {col} as code" + (f", {name_col} as name" if name_col else "") + f" from {seed} order by 1"
        allowed = [{k.lower(): v for k, v in r.as_dict().items()} for r in session.sql(sql).collect()]

    # business definitions from the column comments of the staging models
    model = "STG_CASHFLOWS" if rule.get("record_type") == "cashflow" else "STG_CONTRACTS"
    columns = [col] + [c for c in RELATED.get(rule_id, []) if c != col]
    placeholders = ", ".join("?" for _ in columns)
    defs = session.sql(
        "select lower(column_name) as column_name, comment from information_schema.columns "
        f"where table_schema = current_schema() and table_name = ? "
        f"and lower(column_name) in ({placeholders})",
        params=[model] + [c.lower() for c in columns]).collect()
    found = {r["COLUMN_NAME"]: r["COMMENT"] for r in defs}
    fields = [{"column": c, "definition": found.get(c.lower()) or "(no description yet)"} for c in columns]

    return {"rule": rule, "allowed_values": allowed, "fields": fields, "source_model": model.lower()}
$$;

-- Test:
-- CALL get_rule_context('C07');
-- CALL get_rule_context('C12');
-- CALL get_rule_context('F02');
-- CALL get_rule_context('X99');   -- unknown rule -> error message


-- -----------------------------------------------------------------------------
-- Tool 2: get_contract_context(contract_id, source_system)
-- The contract's fields (all rows, so a duplicate key shows both), a summary of
-- its cash flows, and how many contracts its customer group has (fleet hint).
-- Values come from the staging models as delivered (typed; a value that could
-- not be parsed is NULL).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE get_contract_context(contract_id VARCHAR, source_system VARCHAR)
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'run'
COMMENT = 'DQ agent tool: the contract fields, a cash-flow summary and the size of its customer group'
AS
$$
from datetime import date, datetime
from decimal import Decimal


def _clean(row):
    out = {}
    for k, v in row.as_dict().items():
        if isinstance(v, Decimal):
            v = float(v)
        elif isinstance(v, (date, datetime)):
            v = v.isoformat()
        out[k.lower()] = v
    return out


def run(session, contract_id, source_system):
    cid = (contract_id or "").strip()
    src = (source_system or "").strip()
    if not cid or not src:
        return {"error": "contract_id and source_system are both required. "
                         "A contract with an empty key cannot be looked up: that is a ticket to the source system."}

    contracts = [_clean(r) for r in session.sql(
        "select * from stg_contracts where contract_id = ? and source_system = ?",
        params=[cid, src]).collect()]
    if not contracts:
        return {"error": f"No contract {cid} in source system {src}.",
                "hint": "Cash flows without a contract (F01) cannot be repaired from the contract side: ticket."}

    flows = _clean(session.sql("""
        select count(*)                                as cash_flows,
               min(cash_flow_date)                     as first_cash_flow_date,
               max(cash_flow_date)                     as last_cash_flow_date,
               sum(cash_flow_amount)                   as total_amount,
               count_if(cash_flow_date is null)        as unparsable_dates,
               count_if(cash_flow_amount is null)      as unparsable_amounts
        from stg_cashflows
        where contract_id = ? and source_system = ?""", params=[cid, src]).collect()[0])

    group_id = contracts[0].get("customer_group_id")
    group = None
    if group_id:
        group = _clean(session.sql("""
            select count(*)                     as contracts_in_customer_group,
                   count(distinct customer_id)  as customers_in_customer_group
            from stg_contracts where customer_group_id = ?""", params=[group_id]).collect()[0])

    return {
        "contract": contracts[0],
        "rows_with_this_key": len(contracts),
        "other_rows_with_this_key": contracts[1:],
        "cash_flows": flows,
        "customer_group": group,
    }
$$;

-- Test (use a test contract and a real one):
-- CALL get_contract_context('TEST-0008', 'CMS');   -- borrower type CX: look at rating, score, risk_scorecard
-- CALL get_contract_context('TEST-0005', 'CMS');   -- restructuring flag: look at number_of_restructurings
-- CALL get_contract_context('TEST-9999', 'CMS');   -- unknown contract -> error


-- -----------------------------------------------------------------------------
-- Tool 3: get_open_items(max_items, rule_filter)
-- Review items (contract x rule) that are waiting for a decision: no decision
-- yet, rejected, or an approved correction that still fails. Items with an open
-- proposal are left out, so the agent never proposes twice.
-- Same logic as the app's review queue and agent/dq_steward.py.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE get_open_items(max_items NUMBER DEFAULT 20, rule_filter VARCHAR DEFAULT '')
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'run'
COMMENT = 'DQ agent tool: review items waiting for a decision (optionally for one rule)'
AS
$$
import uuid
from datetime import date, datetime
from decimal import Decimal


def _clean(row):
    out = {}
    for k, v in row.as_dict().items():
        if isinstance(v, Decimal):
            v = float(v)
        elif isinstance(v, (date, datetime)):
            v = v.isoformat()
        out[k.lower()] = v
    return out


def run(session, max_items, rule_filter):
    limit = max(1, min(int(max_items or 20), 100))
    rule = (rule_filter or "").strip().upper()
    db = session.get_current_database()
    ops = f"{db}.{session.get_current_schema().strip(chr(34))}_OPS"

    rows = session.sql(f"""
        with items as (
            select item_key, contract_key, contract_id, source_system, rule_id, rule_description,
                   reporting_date,
                   any_value(record_type)  as record_type,
                   count(*)                as records,
                   min(column_name)        as column_name,
                   min(failed_value)       as failed_value,
                   max(detected_at)        as detected_at
            from int_dq_quarantine
            group by 1, 2, 3, 4, 5, 6, 7
        ),
        latest as (
            select * from {ops}.dq_decisions
            qualify row_number() over (partition by item_key order by proposed_at desc) = 1
        )
        select i.item_key, i.rule_id, i.rule_description, i.record_type, i.column_name,
               i.failed_value, i.contract_id, i.source_system, i.contract_key, i.records,
               i.reporting_date,
               case when l.status is null      then 'NEW'
                    when l.status = 'REJECTED' then 'REJECTED'
                    else 'APPROVED_STILL_FAILING' end as review_status,
               l.decision_type as previous_decision_type,
               l.reason        as previous_reason
        from items i
        left join latest l on i.item_key = l.item_key
        where (l.status is null
               or l.status = 'REJECTED'
               or (l.status = 'APPROVED' and l.decision_type <> 'TICKET' and i.detected_at > l.decided_at))
          and (? = '' or upper(i.rule_id) = ?)
        order by i.rule_id, i.failed_value, i.item_key
        limit {limit}
    """, params=[rule, rule]).collect()

    total = session.sql(f"""
        select count(distinct q.item_key) as n
        from int_dq_quarantine q
        where not exists (
            select 1 from {ops}.dq_decisions d
            where d.item_key = q.item_key and d.status in ('PROPOSED', 'APPROVED'))
    """).collect()[0]["N"]

    return {
        "run_id": str(uuid.uuid4()),
        "items": [_clean(r) for r in rows],
        "returned": len(rows),
        "open_items_without_decision": total,
        "note": "Pass run_id to every propose_decision call of this request. "
                "REJECTED and APPROVED_STILL_FAILING items: read previous_decision_type and previous_reason before proposing again.",
    }
$$;

-- Test:
-- CALL get_open_items();             -- first 20 open items
-- CALL get_open_items(5, 'C07');     -- open items of one rule


-- -----------------------------------------------------------------------------
-- Tool 4: propose_decision(item_key, decision_type, new_value, confidence, reason, run_id)
-- The only tool that writes. Checks the guardrails in code; if they pass, writes
-- one PROPOSED decision per item into OPS.DQ_DECISIONS (the app's review queue).
-- Either way the call is logged in OPS.AGENT_ACTION_LOG and OPS.AGENT_PROPOSALS.
-- It never approves and never proposes an exception.
-- Same rules as agent/guardrails.py.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE propose_decision(
    item_key      VARCHAR,
    decision_type VARCHAR,
    new_value     VARCHAR DEFAULT '',
    confidence    FLOAT   DEFAULT NULL,
    reason        VARCHAR DEFAULT '',
    run_id        VARCHAR DEFAULT ''
)
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'run'
COMMENT = 'DQ agent tool: propose a CORRECTION or TICKET for one review item; guardrails enforced in code'
AS
$$
import json
import re
import uuid
from datetime import date

AGENT = "DQ_AGENT"                 # proposed_by in DQ_DECISIONS (same as the Python agent)
AGENT_NAME = "DQ_STEWARD_AGENT"    # which agent, in the logs
MODEL = "cortex-agent"
CORRECTABLE_RULES = {"C01", "C02", "C03", "C04", "C05", "C06", "C07", "C08", "C09", "C10", "C12"}
DATE_COLUMNS = {"start_date", "end_date"}
ALLOWED_DECISIONS = {"CORRECTION", "TICKET"}
IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def _ops(session):
    return f"{session.get_current_database()}.{session.get_current_schema().strip(chr(34))}_OPS"


def _item(session, item_key):
    rows = session.sql("""
        select item_key, any_value(contract_key) as contract_key, any_value(contract_id) as contract_id,
               any_value(source_system) as source_system, any_value(rule_id) as rule_id,
               any_value(reporting_date) as reporting_date, min(column_name) as column_name,
               min(failed_value) as failed_value, max(detected_at) as detected_at, count(*) as records
        from int_dq_quarantine where item_key = ? group by item_key""", params=[item_key]).collect()
    return {k.lower(): v for k, v in rows[0].as_dict().items()} if rows else None


def _still_open(session, ops, item):
    rows = session.sql(f"""
        select status, decision_type, decided_at from {ops}.dq_decisions
        where item_key = ? order by proposed_at desc limit 1""", params=[item["item_key"]]).collect()
    if not rows:
        return True, ""
    r = rows[0]
    if r["STATUS"] == "REJECTED":
        return True, ""
    if r["STATUS"] == "APPROVED" and r["DECISION_TYPE"] != "TICKET" \
            and r["DECIDED_AT"] is not None and item["detected_at"] > r["DECIDED_AT"]:
        return True, ""
    return False, f"item already has a {r['STATUS']} {r['DECISION_TYPE']} decision"


def _allowed_values(session, rule_id):
    rows = session.sql("select column_name, check_type, reference_seed from dq_rules where rule_id = ?",
                       params=[rule_id]).collect()
    if not rows or rows[0]["CHECK_TYPE"] != "allowed_values":
        return None
    col, seed = rows[0]["COLUMN_NAME"], rows[0]["REFERENCE_SEED"]
    if not (col and seed and IDENT.match(col) and IDENT.match(seed)):
        return None
    return {str(r["V"]).upper() for r in session.sql(f"select {col} as v from {seed}").collect() if r["V"] is not None}


def _check(session, ops, item, decision, new_value, reason, confidence):
    if item is None:
        return False, "item_key not found in quarantine (use get_open_items)"
    if decision not in ALLOWED_DECISIONS:
        return False, f"decision_type {decision!r} not allowed for the agent (only CORRECTION or TICKET)"
    if not reason:
        return False, "reason is empty: explain the evidence"
    if confidence is not None and not (0 <= confidence <= 1):
        return False, "confidence must be between 0 and 1"
    ok, why = _still_open(session, ops, item)
    if not ok:
        return False, why
    if decision == "CORRECTION":
        if item["rule_id"] not in CORRECTABLE_RULES:
            return False, f"rule {item['rule_id']} cannot be corrected: propose a TICKET"
        if not (item["contract_id"] and item["source_system"]):
            return False, "a correction needs a complete contract key: propose a TICKET"
        if not new_value:
            return False, "correction without new_value"
        if (item["column_name"] or "").lower() in DATE_COLUMNS:
            try:
                date.fromisoformat(new_value)
            except ValueError:
                return False, f"new date {new_value!r} is not a valid YYYY-MM-DD date"
        else:
            allowed = _allowed_values(session, item["rule_id"])
            if allowed is not None and new_value.upper() not in allowed:
                return False, f"new value {new_value!r} is not in the allowed values {sorted(allowed)}"
            if new_value.upper() == str(item["failed_value"] or "").upper():
                return False, "new value equals the failed value"
    return True, "passed"


def run(session, item_key, decision_type, new_value, confidence, reason, run_id):
    ops = _ops(session)
    item_key = (item_key or "").strip()
    decision = (decision_type or "").strip().upper()
    new_value = (new_value or "").strip() if decision == "CORRECTION" else ""
    reason = (reason or "").strip()
    run_id = (run_id or "").strip() or str(uuid.uuid4())
    item = _item(session, item_key) if item_key else None

    ok, details = _check(session, ops, item, decision, new_value, reason, confidence)
    decision_id = None
    if ok:
        decision_id = str(uuid.uuid4())
        stored_value = new_value.upper() if (item["column_name"] or "").lower() not in DATE_COLUMNS else new_value
        session.sql(f"""
            insert into {ops}.dq_decisions
                (decision_id, item_key, contract_key, contract_id, source_system, rule_id,
                 decision_type, column_name, old_value, new_value, reason, valid_until,
                 status, reporting_date, proposed_by, proposed_at)
            select ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, null, 'PROPOSED', ?, ?, current_timestamp()::timestamp_ntz
        """, params=[decision_id, item["item_key"], item["contract_key"], item["contract_id"],
                     item["source_system"], item["rule_id"], decision, item["column_name"],
                     item["failed_value"], stored_value or None,
                     f"[{AGENT}, confidence {confidence}] {reason}", item["reporting_date"], AGENT]).collect()

    i = item or {}
    request = {"item_key": item_key, "decision_type": decision, "new_value": new_value,
               "confidence": confidence, "reason": reason}
    session.sql(f"""
        insert into {ops}.agent_action_log
            (log_id, run_id, agent, reporting_date, pattern_key, rule_id, failed_value, items,
             evidence, llm_model, llm_response, classification, decision_type, new_value,
             confidence, guardrail_result, guardrail_details, action, created_at)
        select ?, ?, ?, ?, ?, ?, ?, ?, parse_json(?), ?, parse_json(?), null, ?, ?, ?, ?, ?, ?,
               current_timestamp()::timestamp_ntz
    """, params=[str(uuid.uuid4()), run_id, AGENT_NAME, i.get("reporting_date"), item_key,
                 i.get("rule_id"), i.get("failed_value"), i.get("records"),
                 json.dumps({"item_key": item_key}), MODEL, json.dumps(request),
                 decision or None, new_value or None, confidence,
                 "PASSED" if ok else "FAILED", details,
                 "PROPOSED" if ok else "GUARDRAIL_FAILED"]).collect()

    if item:
        session.sql(f"""
            insert into {ops}.agent_proposals
                (proposal_id, run_id, run_mode, agent, llm_model, reporting_date, item_key,
                 contract_key, contract_id, source_system, rule_id, column_name, failed_value,
                 pattern_key, classification, decision_type, new_value, confidence, reason,
                 guardrail_result, guardrail_details, decision_id, created_at)
            select ?, ?, 'LIVE', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, null, ?, ?, ?, ?, ?, ?, ?,
                   current_timestamp()::timestamp_ntz
        """, params=[str(uuid.uuid4()), run_id, AGENT_NAME, MODEL, item["reporting_date"], item_key,
                     item["contract_key"], item["contract_id"], item["source_system"], item["rule_id"],
                     item["column_name"], item["failed_value"], item_key,
                     decision or None, new_value or None, confidence, reason,
                     "PASSED" if ok else "FAILED", details, decision_id]).collect()

    if ok:
        return {"result": "ACCEPTED", "decision_id": decision_id, "status": "PROPOSED",
                "message": "Proposal written to the review queue; a person approves or rejects it."}
    return {"result": "REJECTED", "guardrail": details,
            "message": "Nothing was written. Fix the proposal once, or propose a TICKET."}
$$;

-- Tests (take item keys from CALL get_open_items();):
-- CALL propose_decision('<item_key>', 'EXCEPTION', '', 0.9, 'test');            -- REJECTED: no exceptions
-- CALL propose_decision('<item_key>', 'TICKET', '', 0.9, '');                   -- REJECTED: reason empty
-- CALL propose_decision('<C07 item_key>', 'CORRECTION', 'XYZ', 0.9, 'test');    -- REJECTED: not an allowed value
-- CALL propose_decision('<C07 item_key>', 'CORRECTION', 'RSB', 0.9, 'Rating 0 with score; scorecard SME');  -- ACCEPTED
-- CALL propose_decision('<same item_key>', 'TICKET', '', 0.9, 'again');         -- REJECTED: already proposed
-- After testing, reject or delete the test proposals in the app / DQ_DECISIONS.
