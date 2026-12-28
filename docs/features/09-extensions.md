# Feature 09: Extensions

Each part is independent. Build only after features 01–08 work.

## 9a. Agent skill 2: data-quality steward (minimal)
Build order (2026-12-28): first manual approve/reject in the app (exceptions, corrections), then the agent proposing into the same list. Outcomes: correction, exception, rule/seed change, ticket.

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
