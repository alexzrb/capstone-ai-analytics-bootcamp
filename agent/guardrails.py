"""Hard rules for proposals of the EXPERIMENTAL Python steward (agent/README.md).

Enforced in code, independent of the prompt. The production rules live in the
propose_decision procedure (snowflake/05_agent_tools.sql); keep both in step.
"""
import re

CORRECTABLE_RULES = {"C01", "C02", "C03", "C04", "C05", "C06", "C07", "C08", "C09", "C10", "C12"}
DATE_COLUMNS = {"start_date", "end_date"}
ALLOWED_DECISIONS = {"CORRECTION", "TICKET"}  # the agent never proposes exceptions


def check(proposal: dict, pattern: dict) -> tuple[bool, str]:
    """Return (ok, details). A failed check means: no proposal is written."""
    decision = proposal.get("decision_type")
    if decision not in ALLOWED_DECISIONS:
        return False, f"decision_type {decision!r} not allowed for the agent (only CORRECTION or TICKET)"
    if not str(proposal.get("reason") or "").strip():
        return False, "reason is empty"

    if decision == "CORRECTION":
        if pattern["rule_id"] not in CORRECTABLE_RULES:
            return False, f"rule {pattern['rule_id']} cannot be corrected"
        if not pattern["keys_complete"]:
            return False, "correction needs a complete contract key for every item"
        new_value = str(proposal.get("new_value") or "").strip()
        if not new_value:
            return False, "correction without new_value"
        column = pattern["column_name"]
        if column in DATE_COLUMNS:
            if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", new_value):
                return False, f"new date {new_value!r} is not YYYY-MM-DD"
        else:
            allowed = pattern.get("allowed_values") or []
            if new_value.upper() not in allowed:
                return False, f"new value {new_value!r} is not in the allowed values"
    return True, "passed"
