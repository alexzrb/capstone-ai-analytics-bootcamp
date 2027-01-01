# Feature 05: Agent skill 1, document check

## Goal
For every contract whose PDF does not match the system (`mart_doc_check_candidates`, status other than MATCH), a Cortex Agent finds the most likely root cause and takes one action from a fixed set: open a discrepancy review, request document verification, or close the case as explained. Every action is routed, prioritised, explained with evidence and logged; a person can overrule it in the app.

Same pattern as the DQ steward (feature 10): Cortex Agent in Snowflake, custom tools as stored procedures, guardrails in the write tool.

## Input
`mart_doc_check_candidates`, rows with `candidate_status` in EXTRACTION_UNRELIABLE, DEVIATION, ROUNDING_ONLY. MATCH rows never reach the agent (no task by design). Until the WAP gate exists (feature 04) the tools read the dev schema; they switch to PROD with feature 04.

## Root cause -> action (PROJECT_SPEC 9.1)
| Root cause | Action | Team | Priority | Status of the task |
|---|---|---|---|---|
| EXTRACTION_UNRELIABLE (poor scan, field cut off, page missing) | DOCUMENT_VERIFICATION | document management | NORMAL | OPEN |
| VALUE_KEYED_WRONG (document consistent in itself, system differs) | DISCREPANCY_REVIEW | contract administration | by amount (see guardrails) | OPEN |
| WRONG_DOCUMENT (document belongs to another contract) | DISCREPANCY_REVIEW | compliance | HIGH | OPEN |
| EXPLAINED_BY_RESTRUCTURING (original terms; contract restructured since) | NO_ACTION_EXPLAINED | - | - | CLOSED |
| EXPLAINED_BY_ROUNDING (differences within rounding tolerance) | NO_ACTION_EXPLAINED | - | - | CLOSED |

Team, priority and status are set in code from the root cause, not by the LLM.

## Tools (custom tools = stored procedures, `snowflake/06_doc_check_tools.sql`)
| Tool | Input | Returns |
|---|---|---|
| `get_doc_check_cases` | `max_items`, `status_filter` | open candidates without a task: file, contract, status, deviating fields; a `run_id` |
| `get_case_detail` | `pdf_file` | system vs PDF per field with deviations, extraction signals (incl. instalment consistent with the document's own terms), restructuring fields, product, and a cash-flow summary from the validated data (count, first/last date, distinct instalment amounts over time) |
| `get_document_text` | `pdf_file` | the parsed text of the document (Cortex AI_PARSE_DOCUMENT), to check what the document actually says |
| `create_review_task` | `pdf_file`, `root_cause`, `action`, `confidence`, `reason`, `run_id` | ACCEPTED with task id, or REJECTED with the guardrail that failed |

`get_case_detail` replaces reusing the steward's `get_contract_context`: the document check must see the validated data (corrections applied), the steward sees staging.

## Guardrails (in code, inside `create_review_task`; PROJECT_SPEC 9.4)
- `action` and `root_cause` from the enums above, and the pair must match the table
- PDF must be in the mart with a status other than MATCH, and have no task yet (no duplicates)
- `reason` mandatory; confidence 0-1
- Extraction unreliable -> only EXTRACTION_UNRELIABLE / DOCUMENT_VERIFICATION
- EXPLAINED_BY_ROUNDING only when the candidate is ROUNDING_ONLY
- EXPLAINED_BY_RESTRUCTURING only with a recorded restructuring (restructuring_flag = Y)
- WRONG_DOCUMENT only when the contract number deviates
- VALUE_KEYED_WRONG: priority HIGH above an amount threshold (dbt var / constant), else NORMAL
- Every call logged in OPS.AGENT_ACTION_LOG (accepted or GUARDRAIL_FAILED); accepted tasks in OPS.REVIEW_QUEUE

## OPS.REVIEW_QUEUE (created by `create_ops_tables`)
task_id, run_id, pdf_file, contract_id, source_system, root_cause, action, team, priority, status (OPEN / CLOSED / DONE / OVERRULED), evidence (variant), reason, confidence, created_by, created_at, decided_by, decided_at, decision_comment.

## Evaluation (PROJECT_SPEC 9.6)
`mart_doc_check_evaluation`: ground truth (`doc_check_ground_truth`) vs the latest task per PDF. Accuracy overall and per defect type; false positives (task where NO_TASK or NO_ACTION_EXPLAINED expected), false negatives (no review where a review was expected). MATCH documents count as correct NO_TASK without an agent call.

## Acceptance criteria
- [x] OPS.REVIEW_QUEUE created by `dbt build`
- [x] Four procedures created from `snowflake/06_doc_check_tools.sql`, each callable on its own
- [x] `create_review_task` refuses every guardrail violation (one manual test per rule)
- [x] Agent `DOC_CHECK_AGENT` created in Snowsight from `snowflake/agents/doc_check_agent.md`
- [x] Single cases: one per defect type gets the expected action
- [ ] Full run over all open candidates; every call logged
- [ ] `mart_doc_check_evaluation` shows accuracy overall and per defect type, false positives and false negatives
- [ ] App shows the review queue and lets a person close or overrule a task

## Tasks
1. [x] REVIEW_QUEUE in `create_ops_tables`
2. [x] `get_doc_check_cases`, `get_case_detail`, `get_document_text`
3. [x] `create_review_task` with guardrails and logging
4. [x] Agent definition file and agent in Snowsight
5. [ ] Tests on single cases, then the full run
6. [ ] Evaluation model (`mart_doc_check_evaluation` written; check after the full run)
7. [ ] App: review queue section

## Open points
- Cortex Search on the document text: not needed for single-document lookups (`get_document_text` returns the whole document, about 1,200 characters); keep it for the business chat (feature 07), where questions span all documents.
- Amount threshold for HIGH priority on VALUE_KEYED_WRONG: start with 1,000 (currency units) on the financed amount or balloon, 50 on the instalment, 0.5 percentage points on the rate; adjust later.

## Decisions
- 2026-12-31: Cortex Agent with custom tools, same pattern as the DQ steward; no Spec Kit.
- 2026-12-31: Team, priority and task status derived in code from the root cause; the LLM chooses root cause and action and explains them.
- 2026-12-31: NO_ACTION_EXPLAINED closes the case directly (status CLOSED, logged); a person can reopen it in the app.
