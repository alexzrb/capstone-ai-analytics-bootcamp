# Feature 10: Data-quality steward as a Cortex Agent

## Goal
The data-quality steward runs inside Snowflake as a Cortex Agent. For an open review item it collects its own context with tools (rule, allowed values, business definition of the field, the contract's other fields), decides whether the right value can be derived, and proposes a CORRECTION or a TICKET. A person still approves or rejects every proposal in the app.

Replaced the Python orchestration of the former `agent/dq_steward.py` (feature 09a; archived 2027-01-02, git tag `archive/python-dq-steward`).

## Scope
In: contract rules C01–C12, C15 and cash-flow rules F01, F02 on open review items; proposals; logging; evaluation against the ground truth.
Out (for now): semantic view and business questions (feature 07), exceptions, rule changes, cash-flow corrections, automatic approval.

## Agent
- Object: Cortex Agent `DQ_STEWARD_AGENT` in the user's schema, created in Snowsight (AI & ML → Agents); its definition is kept in the repo as `snowflake/agents/dq_steward_agent.md` (model, instructions, tools).
- Model: `claude-sonnet-4-5` for orchestration.
- Orchestration instructions: how to work an item (see Flow), the decision policy, never guess.
- Response instructions: short answer per item - decision, value, evidence used, confidence; plain language for a reviewer.

## Tools (custom tools = stored procedures, Python)
| Tool | Input | Returns |
|---|---|---|
| `get_open_items` | `limit` | undecided review items: item_key, rule_id, column, failed value, contract key |
| `get_rule_context` | `rule_id` | rule description and check type, allowed values (seed), business definition of the column (column comment) |
| `get_contract_context` | `contract_id`, `source_system` | the contract's other fields, plus a cash-flow summary (count, first and last date, total) |
| `propose_decision` | `item_key`, `decision_type`, `new_value`, `confidence`, `reason` | `ACCEPTED` with decision id, or `REJECTED` with the guardrail that failed |

## Flow (per item)
1. `get_open_items` (or the item named in the request)
2. `get_rule_context` for its rule
3. `get_contract_context` when the definition says the value can be derived from other fields
4. Decide: CORRECTION only when exactly one value follows from the bad value or the contract's other fields; otherwise TICKET with what the source system must fix
5. `propose_decision`; if REJECTED, read the reason and either fix the proposal once or fall back to TICKET

## Guardrails (in code, inside `propose_decision`)
- Decision types CORRECTION and TICKET only; never EXCEPTION, never APPROVED
- Reason mandatory
- CORRECTION only with complete keys; a code must be in the seed, a date must be YYYY-MM-DD (no list of correctable rules: a person rejects an unsuitable correction)
- Item must exist in quarantine and have no open proposal or valid decision (no duplicates)
- Every call logged in OPS.AGENT_ACTION_LOG and OPS.AGENT_PROPOSALS, accepted or rejected

## Acceptance criteria
- [x] Role can create agents and procedures in the schema (checked in Snowsight)
- [x] Four procedures created from `snowflake/05_agent_tools.sql`, each callable on its own with `call ...`
- [x] `propose_decision` refuses every guardrail violation (one manual test per rule above)
- [x] Agent created with the four tools, model and instructions from `snowflake/agents/dq_steward_agent.md`
- [x] "Review item <item_key>" in Snowsight: the agent calls the tools, explains its evidence and writes one PROPOSED decision
- [ ] Derivable cases from the ground truth come out as corrections with the expected value (restructuring flag, borrower type, new/used, status)
- [ ] Proposals appear in the app review queue with proposed_by = DQ_AGENT; the agent log shows every tool call result
- [ ] Evaluation: a run over the ground-truth items is visible in `mart_agent_evaluation` (the app section was removed 2027-01-01, feature 06)

## Tasks
1. [x] Check privileges (Snowsight: AI & ML → Agents → Create agent)
2. [x] `get_rule_context` (simplest; reads column comments and seeds)
3. [x] `get_contract_context`
4. [x] `get_open_items`
5. [x] `propose_decision` with guardrails and logging
6. [x] Agent definition file and agent in Snowsight
7. [ ] Test on single items, then on all open items
8. [ ] Evaluation run (`mart_agent_evaluation`)

## Open points
- Country code: `BorrowerCountry` is `33`, not ISO2; until mapped, currency cases stay tickets.
- CLAUDE.md says the agent reads only PROD and OPS. Until the WAP gate exists the tools read the dev schema (quarantine, staging); switch to PROD with feature 04.
- Later: `run_dq_agent()` procedure calling the agent in batches (for Airflow or a Snowflake Task after dbt build); app button per item via the agent REST API, with the app deployment.

## Decisions
- 2026-12-30: Cortex Agent with custom tools instead of a fixed Python loop: the agent chooses which context it needs; data and model stay in Snowflake.
- 2026-12-30: No semantic view for this agent; it belongs to the business chat (feature 07).
- 2026-12-30: Business definitions come from the dbt column descriptions (persisted as column comments), not from a separate file.
- 2026-12-31: The agent is started by hand in Snowsight for now (step between dbt build and review in the app); automation follows with Airflow.
- 2026-12-31: The Cortex Agent is the production DQ steward. The Python steward (`agent/`) stays as an experimental baseline, marked in `agent/README.md`, its docstrings and its console output.
- 2027-01-02: The related fields per rule (the columns a value can be derived from) moved from a list in the code of `get_rule_context` to the seed `dq_rules` (column `related_columns`, separated by |). Rules are data only: a new or changed rule needs `dbt build`, no new run of `05_agent_tools.sql`.
- 2027-01-02: The list of correctable rules is dropped (app, `propose_decision`, `agent/guardrails.py`). A correction can be proposed for any rule when the contract key is complete; a person rejects an unsuitable one. Note: the overlay in `int_contracts_corrected` only applies corrections to the coded columns and the two mandatory dates; an approved correction on another column has no effect and the item shows "APPROVED · still failing".
- 2027-01-02: The experimental Python steward (`agent/`) is removed; its last state is kept under the git tag `archive/python-dq-steward`. The Cortex Agent is the only DQ steward; its guardrails live only in `propose_decision`. The Python-only eval mode (rerun over the ground-truth cases) goes with it; `mart_agent_evaluation` reads the LIVE proposals written by `propose_decision`.
