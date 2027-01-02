# Feature 09: Extensions

Each part is independent. Build only after features 01–08 work.

## 9a. Agent skill 2: data-quality steward (minimal)

> Archived 2027-01-02: this Python steward (`agent/`) was replaced by the Cortex Agent (feature 10) and removed from the repo; last state under the git tag `archive/python-dq-steward`.
Build order (2026-12-28): first manual approve/reject in the app (exceptions, corrections), then the agent proposing into the same list. Outcomes: correction, exception, rule/seed change, ticket.

- [ ] Later (idea, 2026-12-30): decision options by rule type. Allowed-value rules: rule change (seed) or source ticket as real fixes; correction only as an interim fix with a linked ticket; exception only with a validity date. Missing values: ticket, correction where derivable. Structural: ticket.
- [x] 2026-12-30: manual stage built: OPS.DQ_DECISIONS, review queue in the app (propose, approve, reject), exceptions and corrections applied by dbt, release FINAL when no open item is left

### Agent stage (2026-12-30)
- [ ] LLM via Snowflake Cortex AI_COMPLETE (data stays in Snowflake); model configurable, default claude-sonnet-4-5
- [ ] Input: open review items (no decision, rejected, or approved but still failing) with rule, column, failed value, allowed values
- [ ] Deterministic grouping into patterns (rule x failed value); closest allowed values computed in Python as evidence
- [ ] LLM returns JSON per pattern: classification, decision_type (CORRECTION or TICKET), new_value, confidence, reason
- [ ] Guardrails in code: never EXCEPTION; CORRECTION only for C01–C10/C12 with complete keys; corrected code must exist in the seed, date must be YYYY-MM-DD; agent never approves
- [ ] Writes PROPOSED decisions (proposed_by = DQ_AGENT) into OPS.DQ_DECISIONS; reviewed in the existing review queue
- [ ] Logs every pattern in OPS.AGENT_ACTION_LOG: evidence, model, response, guardrail result, action
- [ ] Dry-run mode prints proposals without writing
- [ ] App shows the agent log

### Agent evaluation (2026-12-30)
- [ ] Ground truth policy: correction only when exactly one right value is derivable from the bad value or the contract's other fields (business definitions in stg_contracts.yml); new legitimate values and ambiguous cases are tickets; no exceptions. `expected_new_value` for corrections
- [ ] Every agent answer stored per item in OPS.AGENT_PROPOSALS (run id, mode, model, decision, value, confidence, guardrail result, decision id)
- [ ] `--eval` mode: runs on the ground-truth cases whatever their decision status, writes AGENT_PROPOSALS and the log only, never DQ_DECISIONS
- [ ] `mart_agent_evaluation` (view): run x case with proposal state (PROPOSED/BLOCKED/MISSING), decision match, correction value match, unwanted correction, human status
- [ ] Agent evaluation in SQL (`mart_agent_evaluation`): coverage, decision agreement, correction accuracy, unwanted corrections; expected x agent; mismatches with reason; run comparison. (Was an app section; removed from the app 2027-01-01, feature 06.)
- [ ] Reviewer acceptance rate of live agent proposals (also on real data), in SQL on OPS.DQ_DECISIONS
- [ ] Business definitions of the checked and context fields in stg_contracts.yml, persisted to Snowflake column comments (persist_docs); agent reads them as context
- [ ] Later: second test delivery with different, unambiguous typos against overfitting; more correction cases for a meaningful correction accuracy

**Goal:** quarantined records are grouped into patterns, derivable fixes proposed for approval, the rest ticketed.

- [ ] Groups quarantine by rule + source_system + field
- [ ] Handles 1–2 failure patterns with allowed fix types only (derive from other columns, rounding rule, lookup)
- [ ] Never invents a value; non-derivable cases become tickets
- [ ] Proposals written to OPS.DQ_CORRECTIONS as PENDING_APPROVAL
- [ ] Approved fixes applied via `int_*_corrected` overlay; record re-tested and released
- [ ] Actions logged in AGENT_ACTION_LOG

## 9b. Iceberg output tables
**Goal:** verified outputs readable by other engines without copies.

- [ ] 2–3 PROD tables (e.g. fct_contract, verification status, quarantine) as Snowflake-managed Iceberg
- [ ] External volume configured; reason documented in README

## 9c. MCP server
**Goal:** the semantic view and agent tools are available to any MCP client as governed tools.

- [ ] Snowflake-managed MCP server exposing the semantic view (Cortex Analyst)
- [ ] 1–3 tools as stored procedures (e.g. get_verification_status, create_review_task)
- [ ] Guardrails enforced inside the procedures
- [ ] Demo: a question from an MCP client answered through the server

## Decisions
- Order: 9a, then 9c, then 9b.
