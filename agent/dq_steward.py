"""Data-quality steward agent - EXPERIMENTAL (see agent/README.md).

The production steward is the Cortex Agent DQ_STEWARD_AGENT (feature 10).
This Python version is kept as a baseline for comparison.

Reads the open items of the review queue, groups them into patterns, asks an LLM
(Snowflake Cortex AI_COMPLETE) for a proposal per pattern, checks the proposal
against hard guardrails and writes it as PROPOSED into OPS.DQ_DECISIONS.
The agent never approves; a person decides in the app.

Run from the repo root:
    uv run --env-file dbt/.env python agent/dq_steward.py --dry-run     # print only
    uv run --env-file dbt/.env python agent/dq_steward.py               # write proposals
    uv run --env-file dbt/.env python agent/dq_steward.py --eval        # evaluation run

--eval runs the agent on the test cases of the ground truth (seed
dq_expected_defects), whatever their decision status, and records the answers in
OPS.AGENT_PROPOSALS only: the review queue (DQ_DECISIONS) is not touched. Compare
runs in the app section "Agent evaluation" (dbt model mart_agent_evaluation).
"""
import argparse
import difflib
import json
import os
import re
import uuid
from collections import defaultdict
from pathlib import Path

import db
import guardrails

AGENT = "DQ_AGENT"
MODEL = os.getenv("DQ_AGENT_MODEL", "claude-sonnet-4-5")
PROMPT = (Path(__file__).parent / "prompts" / "dq_steward.md").read_text(encoding="utf-8")


# ------------------------------------------------------------------- inputs
def open_items(eval_mode: bool = False) -> list[dict]:
    """Quarantine items (contract x rule).

    Normal run: items without a valid decision.
    Eval run: the items listed in the ground truth, whatever their decision status.
    """
    if eval_mode:
        selection = f"""
        select i.*
        from items i
        where exists (
            select 1 from {db.table('dq_expected_defects')} g
            where g.rule_id = i.rule_id
              and equal_null(nullif(trim(g.contract_id), ''), nullif(trim(i.contract_id), ''))
              and equal_null(nullif(trim(g.source_system), ''), nullif(trim(i.source_system), ''))
        )
        order by i.rule_id, i.failed_value"""
    else:
        selection = """
        select i.*
        from items i
        left join latest l on i.item_key = l.item_key
        where l.status is null
           or l.status = 'REJECTED'
           or (l.status = 'APPROVED' and l.decision_type <> 'TICKET' and i.detected_at > l.decided_at)
        order by i.rule_id, i.failed_value"""
    return db.query(f"""
        with items as (
            select item_key, contract_key, contract_id, source_system, rule_id, rule_description,
                   reporting_date,
                   any_value(record_type)                     as record_type,
                   count(*)                                   as records,
                   min(column_name)                           as column_name,
                   min(failed_value)                          as failed_value,
                   max(detected_at)                           as detected_at
            from {db.table('int_dq_quarantine')}
            group by 1, 2, 3, 4, 5, 6, 7
        ),
        latest as (
            select * from {db.ops_table('dq_decisions')}
            qualify row_number() over (partition by item_key order by proposed_at desc) = 1
        )
        {selection}
    """)


def rules() -> dict[str, dict]:
    rows = db.query(f"select * from {db.table('dq_rules')}")
    return {r["rule_id"]: r for r in rows}


def allowed_values(rule: dict) -> list[str]:
    if rule.get("check_type") != "allowed_values" or not rule.get("reference_seed"):
        return []
    col = rule["column_name"]
    rows = db.query(f"select {col} as v from {db.table(rule['reference_seed'])}")
    return sorted(str(r["v"]).upper() for r in rows if r["v"] is not None)


# ------------------------------------------------------------------ patterns
def build_patterns(items: list[dict], rule_catalogue: dict) -> list[dict]:
    groups = defaultdict(list)
    for it in items:
        groups[(it["rule_id"], it["column_name"], it["failed_value"])].append(it)

    seeds_cache = {}
    patterns = []
    for (rule_id, column, value), group in groups.items():
        rule = rule_catalogue.get(rule_id, {})
        if rule_id not in seeds_cache:
            seeds_cache[rule_id] = allowed_values(rule)
        allowed = seeds_cache[rule_id]
        closest = (difflib.get_close_matches(str(value).upper(), allowed, n=3, cutoff=0.4)
                   if allowed and value else [])
        patterns.append({
            "pattern_key": f"{rule_id}|{column}|{value}",
            "rule_id": rule_id,
            "rule_description": rule.get("description"),
            "check_type": rule.get("check_type"),
            "record_type": group[0]["record_type"],
            "column_name": column,
            "failed_value": value,
            "items": len(group),
            "example_contracts": [g["contract_key"] for g in group[:5]],
            "allowed_values": allowed,
            "closest_allowed_values": closest,
            "correctable": rule_id in guardrails.CORRECTABLE_RULES,
            "keys_complete": all(g["contract_id"] and g["source_system"] for g in group),
            "reporting_date": str(group[0]["reporting_date"]),
            "_items": group,
        })
    return patterns


# ----------------------------------------------------------------------- LLM
def _parse_llm(raw) -> dict | None:
    """Extract the JSON object from an AI_COMPLETE answer.

    Handles a plain string, a JSON-encoded string ("{\\"a\\": 1}"), code fences
    (```json ... ```) and an already parsed dict.
    """
    if isinstance(raw, dict):
        return raw
    text = str(raw).strip()
    # unwrap a JSON-encoded string, possibly twice
    for _ in range(2):
        if text.startswith('"') and text.endswith('"'):
            try:
                text = json.loads(text).strip()
            except json.JSONDecodeError:
                break
    text = re.sub(r"^```(?:json)?\s*|\s*```$", "", text, flags=re.IGNORECASE)
    match = re.search(r"\{.*\}", text, re.DOTALL)
    if not match:
        return None
    try:
        return json.loads(match.group(0))
    except json.JSONDecodeError:
        return None


def ask_llm(pattern: dict) -> tuple[dict | None, str]:
    visible = {k: v for k, v in pattern.items() if not k.startswith("_")}
    prompt = PROMPT.format(pattern=json.dumps(visible, ensure_ascii=False, default=str, indent=2))
    if not re.fullmatch(r"[A-Za-z0-9._-]+", MODEL):
        raise SystemExit(f"Invalid model name: {MODEL!r}")
    raw = db.query(f"select ai_complete('{MODEL}', ?) as r", [prompt])[0]["r"]
    text = raw if isinstance(raw, str) else json.dumps(raw)
    return _parse_llm(raw), text


# -------------------------------------------------------------------- writes
def write_proposals(pattern: dict, proposal: dict) -> dict[str, str]:
    """Insert one PROPOSED decision per item; return item_key -> decision_id."""
    ids = {}
    conf = proposal.get("confidence")
    reason = f"[{AGENT}, confidence {conf}] {proposal['reason'].strip()}"
    new_value = proposal.get("new_value") if proposal["decision_type"] == "CORRECTION" else None
    for it in pattern["_items"]:
        ids[it["item_key"]] = decision_id = str(uuid.uuid4())
        db.execute(f"""
            insert into {db.ops_table('dq_decisions')}
                (decision_id, item_key, contract_key, contract_id, source_system, rule_id,
                 decision_type, column_name, old_value, new_value, reason, valid_until,
                 status, reporting_date, proposed_by, proposed_at)
            select ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, null, 'PROPOSED', ?, ?,
                   current_timestamp()::timestamp_ntz
        """, [decision_id, it["item_key"], it["contract_key"], it["contract_id"],
              it["source_system"], it["rule_id"], proposal["decision_type"], it["column_name"],
              it["failed_value"], new_value, reason, pattern["reporting_date"], AGENT])
    return ids


def record_proposals(run_id: str, mode: str, pattern: dict, proposal: dict | None,
                     ok: bool, details: str, decision_ids: dict[str, str]) -> None:
    """One row per item in OPS.AGENT_PROPOSALS: the basis of the agent evaluation."""
    p = proposal or {}
    for it in pattern["_items"]:
        db.execute(f"""
            insert into {db.ops_table('agent_proposals')}
                (proposal_id, run_id, run_mode, agent, llm_model, reporting_date, item_key,
                 contract_key, contract_id, source_system, rule_id, column_name, failed_value,
                 pattern_key, classification, decision_type, new_value, confidence, reason,
                 guardrail_result, guardrail_details, decision_id, created_at)
            select ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
                   current_timestamp()::timestamp_ntz
        """, [str(uuid.uuid4()), run_id, mode, AGENT, MODEL, pattern["reporting_date"],
              it["item_key"], it["contract_key"], it["contract_id"], it["source_system"],
              it["rule_id"], it["column_name"], it["failed_value"], pattern["pattern_key"],
              p.get("classification"), (p.get("decision_type") or "").upper() or None,
              p.get("new_value") if (p.get("decision_type") or "").upper() == "CORRECTION" else None,
              _num(p.get("confidence")), p.get("reason"),
              "PASSED" if ok else "FAILED", details, decision_ids.get(it["item_key"])])


def log(run_id, pattern, proposal, raw, ok, details, action) -> None:
    visible = {k: v for k, v in pattern.items() if not k.startswith("_")}
    p = proposal or {}
    db.execute(f"""
        insert into {db.ops_table('agent_action_log')}
            (log_id, run_id, agent, reporting_date, pattern_key, rule_id, failed_value, items,
             evidence, llm_model, llm_response, classification, decision_type, new_value,
             confidence, guardrail_result, guardrail_details, action, created_at)
        select ?, ?, ?, ?, ?, ?, ?, ?, parse_json(?), ?, try_parse_json(?), ?, ?, ?, ?, ?, ?, ?,
               current_timestamp()::timestamp_ntz
    """, [str(uuid.uuid4()), run_id, AGENT, pattern["reporting_date"], pattern["pattern_key"],
          pattern["rule_id"], pattern["failed_value"], pattern["items"],
          json.dumps(visible, default=str), MODEL, json.dumps(p) if p else json.dumps({"raw": raw}),
          p.get("classification"), p.get("decision_type"), p.get("new_value"),
          _num(p.get("confidence")), "PASSED" if ok else "FAILED", details, action])


def _num(x):
    try:
        return round(float(x), 2)
    except (TypeError, ValueError):
        return None


# ---------------------------------------------------------------------- main
def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--dry-run", action="store_true", help="print proposals, write nothing")
    ap.add_argument("--limit", type=int, default=0, help="process at most N patterns")
    ap.add_argument("--eval", action="store_true",
                    help="evaluation run on the ground-truth cases; writes AGENT_PROPOSALS only")
    args = ap.parse_args()
    if args.eval and args.dry_run:
        raise SystemExit("--eval and --dry-run cannot be combined")
    mode = "EVAL" if args.eval else "LIVE"

    print("EXPERIMENTAL: Python baseline steward. The production steward is the Cortex Agent DQ_STEWARD_AGENT.\n")
    items = open_items(eval_mode=args.eval)
    patterns = build_patterns(items, rules())
    if args.limit:
        patterns = patterns[: args.limit]
    run_id = str(uuid.uuid4())
    print(f"{len(items)} open item(s) in {len(patterns)} pattern(s) · model {MODEL}"
          f"{' · DRY RUN' if args.dry_run else ''}{' · EVAL (review queue untouched)' if args.eval else ''}\n")

    for pat in patterns:
        proposal, raw = ask_llm(pat)
        if proposal is None:
            ok, details, action = False, "LLM answer was not valid JSON", "ERROR"
        else:
            ok, details = guardrails.check(proposal, pat)
            action = "PROPOSED" if ok else "GUARDRAIL_FAILED"

        line = (f"{pat['pattern_key']:<45} {pat['items']:>3} item(s) → "
                f"{(proposal or {}).get('decision_type', '-'):<10} "
                f"{(proposal or {}).get('new_value') or '':<10} [{action}: {details}]")
        print(line)
        if proposal:
            print(f"    {proposal.get('classification')} · confidence {proposal.get('confidence')} · {proposal.get('reason')}")
        else:
            print(f"    raw answer: {raw[:400]!r}")

        if not args.dry_run:
            decision_ids = write_proposals(pat, proposal) if ok and mode == "LIVE" else {}
            if mode == "EVAL" and ok:
                action = "EVALUATED"
            log(run_id, pat, proposal, raw, ok, details, action)
            record_proposals(run_id, mode, pat, proposal, ok, details, decision_ids)

    if args.eval:
        print(f"\nDone. Eval run {run_id}. See 'Agent evaluation' in the app.")
    elif not args.dry_run:
        print(f"\nDone. Run id {run_id}. Review the proposals in the app.")


if __name__ == "__main__":
    main()
