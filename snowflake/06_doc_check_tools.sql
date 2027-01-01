-- =============================================================================
-- 06_doc_check_tools.sql
-- Custom tools of the Cortex Agent DOC_CHECK_AGENT (feature 05), as stored
-- procedures. Safe to re-run (CREATE OR REPLACE).
--
-- Owner's rights: unqualified names resolve to the schema the procedures are
-- created in (the dbt schema); OPS is <schema>_OPS (dbt macro ops_schema()).
-- Until the WAP gate exists (feature 04) they read the dev schema.
--
-- Before running: set the placeholders, run dbt build once (mart, OPS.REVIEW_QUEUE).
-- =============================================================================

SET db_name     = '<YOUR_DATABASE>';
SET schema_name = '<YOUR_SCHEMA>';
SET wh_name     = '<YOUR_WAREHOUSE>';

USE WAREHOUSE IDENTIFIER($wh_name);
USE DATABASE  IDENTIFIER($db_name);
USE SCHEMA    IDENTIFIER($schema_name);


-- -----------------------------------------------------------------------------
-- Tool 1: get_doc_check_cases(max_items, status_filter)
-- Candidates that need a decision: candidate_status other than MATCH and no
-- task in OPS.REVIEW_QUEUE yet. Hands out a run_id for create_review_task.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE get_doc_check_cases(max_items NUMBER DEFAULT 10, status_filter VARCHAR DEFAULT '')
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'run'
COMMENT = 'Doc-check agent tool: contracts whose PDF does not match the system and that have no task yet'
AS
$$
import json
import uuid


def run(session, max_items, status_filter):
    limit = max(1, min(int(max_items or 10), 50))
    status = (status_filter or "").strip().upper()
    ops = f"{session.get_current_database()}.{session.get_current_schema().strip(chr(34))}_OPS"
    rows = session.sql(f"""
        select m.pdf_file, m.contract_id, m.source_system, m.candidate_status,
               m.deviation_fields, m.rounding_fields, m.extraction_issue,
               m.financial_product_group_code as product
        from mart_doc_check_candidates m
        where m.candidate_status <> 'MATCH'
          and (? = '' or m.candidate_status = ?)
          and not exists (select 1 from {ops}.review_queue q where q.pdf_file = m.pdf_file)
        order by case m.candidate_status when 'EXTRACTION_UNRELIABLE' then 1
                                         when 'DEVIATION' then 2 else 3 end, m.pdf_file
        limit {limit}
    """, params=[status, status]).collect()
    open_total = session.sql(f"""
        select count(*) as n from mart_doc_check_candidates m
        where m.candidate_status <> 'MATCH'
          and not exists (select 1 from {ops}.review_queue q where q.pdf_file = m.pdf_file)
    """).collect()[0]["N"]
    cases = []
    for r in rows:
        d = {k.lower(): v for k, v in r.as_dict().items()}
        for k in ("deviation_fields", "rounding_fields"):
            d[k] = json.loads(d[k]) if isinstance(d[k], str) else d[k]
        cases.append(d)
    return {"run_id": str(uuid.uuid4()), "cases": cases, "returned": len(cases),
            "open_cases_without_task": open_total,
            "note": "Call get_case_detail for each case before deciding. Pass run_id to create_review_task."}
$$;


-- -----------------------------------------------------------------------------
-- Tool 2: get_case_detail(pdf_file)
-- Everything about one case: system vs PDF per field with deviations, the
-- extraction signals, restructuring and contract context (validated data), and
-- the cash flows over time (distinct instalment amounts with their periods).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE get_case_detail(pdf_file VARCHAR)
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'run'
COMMENT = 'Doc-check agent tool: system vs PDF values, extraction signals, restructuring and cash flows of one case'
AS
$$
import json
from datetime import date, datetime
from decimal import Decimal


def _clean(row):
    out = {}
    for k, v in row.as_dict().items():
        if isinstance(v, Decimal):
            v = float(v)
        elif isinstance(v, (date, datetime)):
            v = v.isoformat()
        elif isinstance(v, str) and v[:1] in "[{":
            try:
                v = json.loads(v)
            except ValueError:
                pass
        out[k.lower()] = v
    return out


FIELDS = ["contract_number", "customer_number", "financed_amount", "monthly_installment",
          "customer_rate", "balloon_rv"]


def run(session, pdf_file):
    f = (pdf_file or "").strip()
    rows = session.sql("select * from mart_doc_check_candidates where pdf_file = ?", params=[f]).collect()
    if not rows:
        return {"error": f"{f} is not in mart_doc_check_candidates (unknown file, contract not validated, or not extracted)."}
    m = _clean(rows[0])

    fields = []
    for name in FIELDS:
        item = {"field": name, "system": m.get(f"system_{name}"), "pdf": m.get(f"pdf_{name}"),
                "status": m.get(f"{name}_status")}
        if f"{name}_abs_deviation" in m:
            item["absolute_deviation"] = m.get(f"{name}_abs_deviation")
            item["relative_deviation"] = m.get(f"{name}_rel_deviation")
        fields.append(item)

    contract = _clean(session.sql("""
        select customer_id, borrower_type_code, financial_product_group_code, currency_code,
               start_date, end_date, sales_price, down_payment, balloon_residual_value,
               customer_rate, restructuring_flag, number_of_restructurings, contract_status_code
        from int_contracts_valid where contract_id = ? and source_system = ?""",
        params=[m["contract_id"], m["source_system"]]).collect()[0])

    amounts = [_clean(r) for r in session.sql("""
        select cash_flow_amount as amount, count(*) as cash_flows,
               min(cash_flow_date) as first_date, max(cash_flow_date) as last_date
        from int_cashflows_valid where contract_id = ? and source_system = ?
        group by cash_flow_amount order by first_date""",
        params=[m["contract_id"], m["source_system"]]).collect()]

    return {
        "pdf_file": f,
        "contract_id": m["contract_id"],
        "source_system": m["source_system"],
        "candidate_status": m["candidate_status"],
        "deviation_fields": m.get("deviation_fields"),
        "rounding_fields": m.get("rounding_fields"),
        "fields": fields,
        "extraction": {
            "reliable": m.get("extraction_reliable"),
            "issue": m.get("extraction_issue"),
            "missing_key_fields": m.get("missing_key_fields"),
            "low_score_fields": m.get("low_score_fields"),
            "pages": m.get("pages"),
            "page_missing": m.get("page_missing"),
            "installment_consistent_with_own_terms": m.get("installment_consistent"),
            "installment_from_own_terms": m.get("installment_from_own_terms"),
        },
        "contract": contract,
        "cash_flow_amounts_over_time": amounts,
        "hints": [
            "Extraction unreliable: the document cannot be trusted; nothing else can be concluded.",
            "Contract number on the PDF differs from the attached contract: the document belongs to another contract.",
            "A document consistent in itself that differs from the system points to a value keyed in wrong in the system.",
            "A recorded restructuring and/or several instalment amounts over time can explain a different instalment.",
        ],
    }
$$;


-- -----------------------------------------------------------------------------
-- Tool 3: get_document_text(pdf_file)
-- The parsed text of the document (AI_PARSE_DOCUMENT), page by page.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE get_document_text(pdf_file VARCHAR)
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'run'
COMMENT = 'Doc-check agent tool: the text of a contract PDF as read by Cortex'
AS
$$
def run(session, pdf_file):
    f = (pdf_file or "").strip()
    rows = session.sql("select pages, characters, document_text from stg_pdf_parses where pdf_file = ?",
                       params=[f]).collect()
    if not rows:
        return {"error": f"No parsed text for {f}."}
    r = rows[0]
    return {"pdf_file": f, "pages": r["PAGES"], "characters": r["CHARACTERS"],
            "text": (r["DOCUMENT_TEXT"] or "")[:20000],
            "note": "Text read by OCR/layout parsing; on poor scans it can contain misread characters."}
$$;

-- -----------------------------------------------------------------------------
-- Tool 4: create_review_task(pdf_file, root_cause, action, confidence, reason, run_id)
-- The only tool that writes. Checks the guardrails in code (feature 05,
-- PROJECT_SPEC 9.4); team, priority and status are derived here from the root
-- cause, not chosen by the LLM. Accepted -> one row in OPS.REVIEW_QUEUE.
-- Every call (accepted or not) -> OPS.AGENT_ACTION_LOG.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE create_review_task(
    pdf_file    VARCHAR,
    root_cause  VARCHAR,
    action      VARCHAR,
    confidence  FLOAT   DEFAULT NULL,
    reason      VARCHAR DEFAULT '',
    run_id      VARCHAR DEFAULT ''
)
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'run'
COMMENT = 'Doc-check agent tool: write the decision for one case; guardrails enforced in code'
AS
$$
import json
import uuid
from datetime import date, datetime
from decimal import Decimal

AGENT = "DOC_CHECK_AGENT"
ACTION_FOR = {                      # root cause -> the only allowed action (PROJECT_SPEC 9.1)
    "EXTRACTION_UNRELIABLE": "DOCUMENT_VERIFICATION",
    "VALUE_KEYED_WRONG": "DISCREPANCY_REVIEW",
    "WRONG_DOCUMENT": "DISCREPANCY_REVIEW",
    "EXPLAINED_BY_RESTRUCTURING": "NO_ACTION_EXPLAINED",
    "EXPLAINED_BY_ROUNDING": "NO_ACTION_EXPLAINED",
}
TEAM_FOR = {
    "EXTRACTION_UNRELIABLE": "document management",
    "VALUE_KEYED_WRONG": "contract administration",
    "WRONG_DOCUMENT": "compliance",
}
# VALUE_KEYED_WRONG is HIGH priority from these absolute deviations on
HIGH_PRIORITY_FROM = {"financed_amount": 1000, "balloon_rv": 1000,
                      "monthly_installment": 50, "customer_rate": 0.5}


def _plain(v):
    if isinstance(v, Decimal):
        return float(v)
    if isinstance(v, (date, datetime)):
        return v.isoformat()
    if isinstance(v, str) and v[:1] in "[{":
        try:
            return json.loads(v)
        except ValueError:
            return v
    return v


def _check(session, ops, case, f, root, action, reason, confidence):
    if case is None:
        return False, f"{f} is not in mart_doc_check_candidates"
    if case["candidate_status"] == "MATCH":
        return False, "the document matches the system: no task is needed"
    if session.sql(f"select 1 from {ops}.review_queue where pdf_file = ? limit 1", params=[f]).collect():
        return False, "this document already has a task"
    if root not in ACTION_FOR:
        return False, f"root_cause {root!r} not allowed; use one of {sorted(ACTION_FOR)}"
    if action != ACTION_FOR[root]:
        return False, f"root cause {root} requires action {ACTION_FOR[root]}, not {action!r}"
    if not reason:
        return False, "reason is empty: name the evidence (field = value)"
    if confidence is not None and not (0 <= confidence <= 1):
        return False, "confidence must be between 0 and 1"
    reliable = bool(case["extraction_reliable"])
    if not reliable and root != "EXTRACTION_UNRELIABLE":
        return False, f"the extraction is unreliable ({case['extraction_issue']}): only EXTRACTION_UNRELIABLE / DOCUMENT_VERIFICATION is allowed"
    if reliable and root == "EXTRACTION_UNRELIABLE":
        return False, "the extraction is reliable: EXTRACTION_UNRELIABLE does not apply"
    if root == "EXPLAINED_BY_ROUNDING" and case["candidate_status"] != "ROUNDING_ONLY":
        return False, f"deviations beyond rounding tolerance ({case['deviation_fields']}): cannot be closed as rounding"
    if root == "EXPLAINED_BY_RESTRUCTURING" and (case["restructuring_flag"] or "").upper() != "Y":
        return False, "no restructuring recorded on the contract: cannot be closed as explained by restructuring"
    if root == "WRONG_DOCUMENT" and case["contract_number_status"] != "DEVIATION":
        return False, "the contract number on the document matches the contract: not a wrong document"
    if root in ("VALUE_KEYED_WRONG", "EXPLAINED_BY_RESTRUCTURING") and case["contract_number_status"] == "DEVIATION":
        return False, "the contract number on the document differs: check WRONG_DOCUMENT first"
    if root == "VALUE_KEYED_WRONG" and case["candidate_status"] != "DEVIATION":
        return False, "no deviation beyond rounding: VALUE_KEYED_WRONG does not apply"
    return True, "passed"


def _priority(case, root):
    if root == "WRONG_DOCUMENT":
        return "HIGH"
    if root == "VALUE_KEYED_WRONG":
        for field, limit in HIGH_PRIORITY_FROM.items():
            dev = case.get(f"{field}_abs_deviation")
            if dev is not None and float(dev) >= limit:
                return "HIGH"
        return "NORMAL"
    if root == "EXTRACTION_UNRELIABLE":
        return "NORMAL"
    return None


def run(session, pdf_file, root_cause, action, confidence, reason, run_id):
    ops = f"{session.get_current_database()}.{session.get_current_schema().strip(chr(34))}_OPS"
    f = (pdf_file or "").strip()
    root = (root_cause or "").strip().upper()
    act = (action or "").strip().upper()
    reason = (reason or "").strip()
    run_id = (run_id or "").strip() or str(uuid.uuid4())

    rows = session.sql("select * from mart_doc_check_candidates where pdf_file = ?", params=[f]).collect()
    case = {k.lower(): _plain(v) for k, v in rows[0].as_dict().items()} if rows else None

    ok, details = _check(session, ops, case, f, root, act, reason, confidence)
    task_id, team, priority, status = None, None, None, None
    evidence = {}
    if case:
        evidence = {k: case.get(k) for k in (
            "candidate_status", "deviation_fields", "rounding_fields", "extraction_reliable",
            "extraction_issue", "installment_consistent", "restructuring_flag", "number_of_restructurings",
            "contract_number_status", "system_contract_number", "pdf_contract_number",
            "system_financed_amount", "pdf_financed_amount", "system_monthly_installment",
            "pdf_monthly_installment", "system_customer_rate", "pdf_customer_rate",
            "system_balloon_rv", "pdf_balloon_rv")}
    if ok:
        task_id = str(uuid.uuid4())
        team, priority = TEAM_FOR.get(root), _priority(case, root)
        status = "CLOSED" if act == "NO_ACTION_EXPLAINED" else "OPEN"
        session.sql(f"""
            insert into {ops}.review_queue
                (task_id, run_id, pdf_file, contract_id, source_system, root_cause, action, team,
                 priority, status, evidence, reason, confidence, created_by, created_at)
            select ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, parse_json(?), ?, ?, ?, current_timestamp()::timestamp_ntz
        """, params=[task_id, run_id, f, case["contract_id"], case["source_system"], root, act, team,
                     priority, status, json.dumps(evidence, default=str), reason, confidence, AGENT]).collect()

    session.sql(f"""
        insert into {ops}.agent_action_log
            (log_id, run_id, agent, reporting_date, pattern_key, rule_id, failed_value, items,
             evidence, llm_model, llm_response, classification, decision_type, new_value,
             confidence, guardrail_result, guardrail_details, action, created_at)
        select ?, ?, ?, ?, ?, null, null, 1, parse_json(?), 'cortex-agent', parse_json(?), ?, ?, null,
               ?, ?, ?, ?, current_timestamp()::timestamp_ntz
    """, params=[str(uuid.uuid4()), run_id, AGENT, (case or {}).get("reporting_date"), f,
                 json.dumps(evidence, default=str),
                 json.dumps({"root_cause": root, "action": act, "confidence": confidence, "reason": reason}),
                 root or None, act or None, confidence, "PASSED" if ok else "FAILED", details,
                 ("TASK_" + status) if ok else "GUARDRAIL_FAILED"]).collect()

    if ok:
        return {"result": "ACCEPTED", "task_id": task_id, "status": status, "team": team, "priority": priority,
                "message": "Closed as explained; a person can reopen it." if status == "CLOSED"
                           else f"Task opened for {team} (priority {priority})."}
    return {"result": "REJECTED", "guardrail": details,
            "message": "Nothing was written. Re-check the case and choose another root cause, or fix the reason."}
$$;

-- Tests:
-- CALL get_doc_check_cases();
-- CALL get_doc_check_cases(5, 'DEVIATION');
-- CALL get_case_detail('<pdf_file from get_doc_check_cases>');
-- CALL get_document_text('<pdf_file>');
-- CALL get_case_detail('nope.pdf');     -- error message
--
-- create_review_task guardrail tests (take file names from get_doc_check_cases):
-- CALL create_review_task('<poor scan>.pdf', 'VALUE_KEYED_WRONG', 'DISCREPANCY_REVIEW', 0.9, 'test');      -- REJECTED: extraction unreliable
-- CALL create_review_task('<rate deviation>.pdf', 'EXPLAINED_BY_ROUNDING', 'NO_ACTION_EXPLAINED', 0.9, 'test'); -- REJECTED: beyond rounding
-- CALL create_review_task('<rate deviation>.pdf', 'VALUE_KEYED_WRONG', 'NO_ACTION_EXPLAINED', 0.9, 'test');   -- REJECTED: wrong action for root cause
-- CALL create_review_task('<rate deviation>.pdf', 'EXPLAINED_BY_RESTRUCTURING', 'NO_ACTION_EXPLAINED', 0.9, 'test'); -- REJECTED if no restructuring
-- CALL create_review_task('<rate deviation>.pdf', 'WRONG_DOCUMENT', 'DISCREPANCY_REVIEW', 0.9, 'test');      -- REJECTED: contract number matches
-- CALL create_review_task('<rate deviation>.pdf', 'VALUE_KEYED_WRONG', 'DISCREPANCY_REVIEW', 0.9, '');       -- REJECTED: no reason
-- CALL create_review_task('<rate deviation>.pdf', 'VALUE_KEYED_WRONG', 'DISCREPANCY_REVIEW', 0.9, 'Rate: system 4.38, PDF 3.38; document consistent');  -- ACCEPTED
-- CALL create_review_task('<same file>.pdf', 'VALUE_KEYED_WRONG', 'DISCREPANCY_REVIEW', 0.9, 'again');      -- REJECTED: already has a task
-- Clean up test tasks afterwards:
-- DELETE FROM <YOUR_DATABASE>.<YOUR_SCHEMA>_OPS.REVIEW_QUEUE WHERE pdf_file = '<file>';
