# Project Specification: Contract Document Check & DQ Steward Agent

Snowflake + dbt bootcamp capstone. This document initiates the project: it fixes scope, architecture, data design and rules. The repository structure, dbt models, agent code and app are derived from it. Proposal status: approved (grade A).

---

## 1. Purpose

Downstream processes (accounting, interest income, collections, reporting, refinancing) run on the copy of each leasing or financing contract in the contract management system, not on the signed document. Manual data entry, migrations, mistakes in data extraction or transformations, undocumented restructurings and wrongly filed documents make the two diverge. Today this is found through periodic, manual, sample-based reviews.

The project builds a pipeline that:

1. validates more than 1M contract cash flows,
2. reconciles contract data with terms extracted from the signed contract PDFs,
3. releases only audited data (Write-Audit-Publish),
4. hands validated results to an AI agent that opens the right review task or closes the case as explained,
5. diagnoses failed data-quality checks and proposes fixes for human approval,
6. shows results, data quality, agent actions and a natural-language chat in a Streamlit app.

**Target users:** data-quality analysts, reconciliation and audit teams, contract operations (corrections), finance controllers.

**Business value:** full coverage instead of samples; continuous data-quality reviews with root causes; audit evidence per contract (document, extracted and system values, decision, approver).

---

## 2. Capstone requirements and how they are met

| Requirement | Solution | Acceptance criterion |
| --- | --- | --- |
| Snowflake + dbt | raw → staging → intermediate → marts; run instructions in README | `dbt build` runs end to end from a clean account using README steps |
| ≥1M rows | >1M cash flows at grain contract × payment | `select count(*) from fct_cashflow` ≥ 1,000,000; uniqueness test on (contract_id, payment_date, order_number) passes |
| Data quality | generic + custom dbt tests, record-level quarantine, batch-level WAP gate | passing run shown; injected bad record quarantined; systemic defect blocks publish |
| Agentic action | agent decides per deviation and writes tasks / correction proposals | rows in REVIEW_QUEUE / DQ_CORRECTIONS and AGENT_ACTION_LOG after a run |
| Frontend | Streamlit app | shows pipeline results, last refresh / last publish time, agent action history |
| Variety | contract PDFs extracted with Cortex and reconciled | extracted fields change agent decisions; fallback extraction table provided |

---

## 3. Scope

**In scope (core)**
- Source data (contracts, cash flows, contract PDFs, ground truth) delivered as files in the repo
- Snowflake load, dbt models and tests, quarantine
- WAP: audit schema, release gate, publish via schema swap
- PDF extraction (Cortex) and reconciliation model
- Agent skill 1: document check
- Streamlit app: pipeline status, data-quality dashboard, review queue, agent log
- Semantic view + AI chat (Cortex Analyst)
- Orchestration with Airflow

**In scope (extension, minimal version acceptable)**
- Agent skill 2: data-quality steward (1–2 failure patterns)
- Iceberg format for 2–3 output tables
- MCP server exposing the semantic view and agent tools

**Out of scope**
- Real or employer data
- Contract history / snapshots (SCD2)
- End-of-term retention and refinancing logic
- Real-time / velocity ingestion
- Sending anything outside a sandbox

---

## 4. Architecture

```
Source files (Parquet, PDFs)
   │  PUT + COPY INTO
   ▼
Snowflake RAW ──► Cortex extraction (PDF fields + signals)
   │
   ▼  dbt build  --target audit           (WRITE)
AUDIT schema: staging → intermediate → marts
   │  dbt tests + release gate            (AUDIT)
   ├── fail ──► publish blocked, alert, previous PROD stays live
   ▼ pass
PROD schema (schema swap)                 (PUBLISH)
   │
   ├──► Agent skill 1 (document check)   ──► REVIEW_QUEUE
   ├──► Agent skill 2 (DQ steward)       ──► DQ_CORRECTIONS ──► approved fixes re-enter via dbt overlay
   ├──► Semantic view ──► Cortex Analyst ──► AI chat
   └──► Streamlit app (reads PROD + operational tables only)
```

**Orchestration (Airflow DAG):** load files → Cortex extraction → `dbt build` (audit) → release gate → publish or block → agent run → app reflects new publish timestamp.

---

## 5. Data

All data is synthetic. Existing test files are reused and reduced. Field names are generic; customer numbers, VINs, dealer names and similar values are replaced with made-up values.

### 5.1 Sources

| Source | Grain | Volume | Format |
| --- | --- | --- | --- |
| contracts | one row per contract | ~25k | Parquet |
| cashflows | one row per contract × scheduled payment | >1M | Parquet |
| contract PDFs | one document per sampled contract | 50–100 | PDF (financing, leasing, old template) |
| ground_truth | one row per injected defect | ~20% of PDFs + structural defects | CSV |
| pdf_extractions_fallback | one row per PDF | = PDFs | CSV (used when Cortex is unavailable) |
| demo_bad_records | a few rows | small | CSV / dbt seed, injected only during the demo |

### 5.2 Reduction rule

Sample **by contract, not by row**: select contracts (random or stratified by product, source system, status), keep **all** cash flows of those contracts. Check that cash flows remain >1M; otherwise add contracts. Reduction is done once with DuckDB; the script is kept in `generator/`.

### 5.3 Key contract fields (subset)

contract_id, source_system, status, product_type (leasing / financing), start_date, end_date, term_months, currency, financed_amount, down_payment, balloon_rv, installment, installment_count, customer_rate, fix_variable, next_fixing, restructuring_flag, date_of_last_restructuring, number_restructurings, delinquent_days, pd, lgd, written_off_flag, credit_impaired, customer_id, borrower_type, borrower_country, vehicle_brand, vehicle_model, new_used, vin, dealer_id.

### 5.4 Cash-flow fields

contract_id, source_system, payment_date, order_number, period, installment, redemption, interest.

### 5.5 PDF fields to extract

contract_number, customer_number, vehicle make and type, financed amount, monthly installment, customer interest rate, balloon / residual value (leasing and balloon financing).

### 5.6 Defect catalogue (ground truth)

| Defect | Where injected | Expected outcome |
| --- | --- | --- |
| clean match | — | no task |
| rounding difference within tolerance | PDF vs system | NO_ACTION_EXPLAINED |
| value keyed in wrong (balloon, amount, rate) | system data | DISCREPANCY_REVIEW |
| deviation explained by restructuring | system data + restructuring fields | NO_ACTION_EXPLAINED |
| wrong document attached | PDF | DISCREPANCY_REVIEW (high priority) |
| poor scan / field cut off / page missing | PDF | DOCUMENT_VERIFICATION |
| structural defect (broken key, installment ≠ redemption + interest) | contracts / cash flows | quarantine (never reaches agent) |
| systemic defect (file loaded twice, truncated file) | demo only | WAP gate blocks publish |

---

## 6. Snowflake objects

- Database `CAPSTONE`; schemas `RAW`, `AUDIT`, `PROD`, `OPS`
- Stage for Parquet files and PDFs
- `OPS` holds operational tables written by the agent and app: REVIEW_QUEUE, DQ_CORRECTIONS, AGENT_ACTION_LOG, DQ_RUN_RESULTS, PUBLISH_LOG
- Native tables throughout; Iceberg (Snowflake-managed) optionally for 2–3 PROD output tables, if an external volume is available
- Credentials only via environment variables / local profiles, never committed

---

## 7. dbt design

### 7.1 Layers and key models

| Layer | Models |
| --- | --- |
| staging | stg_contracts, stg_cashflows, stg_pdf_extractions |
| intermediate | int_contracts_corrected, int_cashflows_corrected (staging + approved DQ_CORRECTIONS overlay), int_dq_quarantine, int_cashflow_agg_by_contract, int_contract_reconciliation |
| marts | fct_contract, dim_customer (sums in the semantic view), mart_doc_check_candidates (agent input); evaluation views mart_agent_evaluation, mart_doc_check_evaluation. fct_cashflow possibly later |

### 7.2 Agent input mart (mart_doc_check_candidates)

One row per validated contract with a PDF: contract_id; system values and extracted values per field; absolute and relative deviation per field; extraction signal flags; rule pass/fail flags; restructuring fields; pdf_extraction_id.

### 7.3 Tests

- **Generic:** unique, not_null, relationships, accepted_values
- **Custom (examples):** installment = redemption + interest (tolerance 0.01); sum of redemptions + balloon ≈ financed amount; cash-flow count = installment_count; end_date ≈ start_date + term; PD and LGD in [0, 1]; PDF installment matches annuity recalculated from extracted terms
- `store_failures` enabled; run results loaded into OPS.DQ_RUN_RESULTS after each run

---

## 8. Data quality and WAP

**Record level (quarantine):** failing records are written to `int_dq_quarantine` with record_type, record_id, rule_id, failure_reason, first_seen_at, status. They never reach the agent input mart.

**Batch level (release gate):** the load is published only if all hold:
- key integrity intact (no duplicate keys, no orphaned cash flows)
- quarantine share ≤ threshold (1% of contracts)
- row count within ±10% of the previous published load

**Publish:** `ALTER SCHEMA AUDIT SWAP WITH PROD`. Every attempt is logged in OPS.PUBLISH_LOG (timestamp, result, failed criteria).

**Correction loop:** agent proposal (PENDING_APPROVAL) → human approval in app → dbt overlay on next run → record re-tested → released from quarantine or returned.

---

## 9. Agent

**Principle:** rules decide what is deterministic; the LLM decides within a fixed action set; Python guardrails check every decision; people approve every change.

### 9.1 Skill 1: document check (core)

Input: `mart_doc_check_candidates` in PROD only. Steps: inspect row → call tools as needed → classify root cause → choose action → guardrail check → write task → log.

| Root cause | Action | Routing |
| --- | --- | --- |
| extraction unreliable | DOCUMENT_VERIFICATION | document management |
| value keyed in wrong | DISCREPANCY_REVIEW | contract administration, priority by amount |
| wrong document attached | DISCREPANCY_REVIEW | compliance, high priority |
| explained by restructuring or rounding | NO_ACTION_EXPLAINED | closed, logged |

### 9.2 Skill 2: data-quality steward (extension)

Input: quarantined records. Phase 1: group by rule + source_system + field. Allowed fix types only: derive from other columns (e.g. end_date from start_date + term, balloon from last cash flow), apply rounding rule, look up from reference table. Never invents a value; non-derivable cases become tickets.

### 9.3 Tools

get_cashflows(contract_id), get_restructuring_flags(contract_id), get_extraction_signals(pdf_id), get_document_text(pdf_id), create_review_task(...), propose_correction(...)

### 9.4 Hard guardrails

- action must be in the allowed enum
- failed extraction signals → DOCUMENT_VERIFICATION
- deviation above amount threshold cannot be NO_ACTION_EXPLAINED without a recorded restructuring
- corrections only of an allowed fix type, never on protected columns
- on violation: no action taken, GUARDRAIL_FAILED row in AGENT_ACTION_LOG

### 9.5 Operational tables (draft schemas)

- **REVIEW_QUEUE:** task_id, contract_id, action, root_cause, priority, team, evidence (variant), status, created_at, decided_by, decided_at
- **DQ_CORRECTIONS:** correction_id, record_type, record_id, column_name, old_value, new_value, fix_type, rule_id, status (PENDING_APPROVAL / APPROVED / REJECTED / APPLIED), proposed_at, approved_by, approved_at
- **AGENT_ACTION_LOG:** log_id, run_id, skill, contract_id / record_id, evidence (variant), llm_decision, guardrail_result, final_action, outcome, created_at

### 9.6 Evaluation

Join AGENT_ACTION_LOG to ground_truth: overall accuracy, accuracy per defect type, false positives (unnecessary reviews), false negatives (missed discrepancies).

---

## 10. Semantic layer and AI chat

- Semantic view over PROD marts, DQ results and agent log
- Entities: contract, cash flow, customer, vehicle, dealer
- Metrics: financed amount, balloon exposure, maturing volume, deviation rate, test failure rate, agent accuracy
- Synonyms (e.g. RV = residual value = balloon) and verified example queries
- Cortex Analyst answers plain-language questions; the app shows the answer and the generated SQL; questions and SQL are logged
- Example questions: deviation rate by source system and product; top 10 unresolved contracts by discrepancy amount; test failure rate by rule over the last 10 runs; balloon volume maturing next quarter by brand

**Optional MCP:** Snowflake-managed MCP server exposing the semantic view and the agent tools (stored procedures), so any MCP client uses the same governed tools.

---

## 11. Frontend (Streamlit)

| View | Content |
| --- | --- |
| Pipeline status | last successful build, last publish (and blocked attempts), row counts per layer, quarantined records, pending reviews |
| Data-quality dashboard | failures by rule (bar), failure rate per run (line), quarantine table with drill-down, correction status |
| Review | per task: system vs extracted values, PDF link, rule results, agent reasoning, approve / reject |
| Agent log | action history, guardrail results, accuracy vs ground truth |
| AI chat | question box, example question picker, answer + generated SQL |

---

## 12. Rules and conventions

- No real or employer data, ever; synthetic and anonymised only
- No credentials in the repo; `.env.example` with placeholders
- Generic field names; snake_case in dbt
- Guardrails live in code, not only in prompts
- External actions stay in sandbox or behind human approval
- Every agent action and every publish attempt is logged
- Development on Windows with Claude Code

---

## 13. Repository structure

```
capstone/
├── README.md                  # summary, architecture, setup and run instructions
├── PROJECT_SPEC.md            # this document
├── CLAUDE.md                  # context and rules for Claude Code
├── .env.example
├── .gitignore                 # .env, profiles.yml, target/, logs/, __pycache__/
├── docs/
│   ├── proposal.pdf
│   ├── decisions.md           # design decisions and reasons
│   ├── defect_catalogue.md
│   ├── demo_script.md
│   └── backlog.md
├── data/
│   ├── contracts.parquet
│   ├── cashflows.parquet
│   ├── pdfs/
│   ├── ground_truth.csv
│   ├── pdf_extractions_fallback.csv
│   ├── demo_bad_records/
│   └── DATA_DICTIONARY.md
├── generator/                 # reduction / anonymisation / PDF rendering script
├── snowflake/                 # setup SQL: database, schemas, stages, OPS tables, semantic view
├── dbt/
│   ├── models/{staging,intermediate,marts}/
│   ├── tests/                 # custom singular tests
│   ├── macros/                # publish (schema swap), release gate checks
│   ├── seeds/
│   └── dbt_project.yml
├── agent/
│   ├── tools.py
│   ├── guardrails.py
│   ├── skill_document_check.py
│   ├── skill_dq_steward.py
│   └── prompts/
├── app/                       # Streamlit pages
├── airflow/dags/
└── scripts/                   # inject_bad_records, run_pipeline helpers
```

---

## 14. Phases

1. **Foundation:** repo, Snowflake setup, data reduction and anonymisation, load to RAW, count proof
2. **Transform and test:** staging, intermediate, marts, generic and custom tests, quarantine
3. **Documents:** PDF rendering with defects, Cortex extraction, fallback table, reconciliation model
4. **WAP:** audit/prod schemas, release gate, publish macro, publish log
5. **Agent skill 1:** tools, guardrails, decisions, REVIEW_QUEUE, log, evaluation vs ground truth
6. **App:** pipeline status, DQ dashboard, review, agent log
7. **Semantic view and chat**
8. **Orchestration:** Airflow DAG
9. **Extensions:** skill 2, Iceberg outputs, MCP
10. **Finish:** README, demo script and recording

---

## 15. Demo script

1. Clean run: `dbt build`, gate passes, publish; app shows counts and publish time
2. Inject a broken contract and an unreadable PDF: both quarantined; agent log shows them skipped
3. Inject a systemic defect (cash-flow file loaded twice): gate blocks publish; previous version stays live; publish log explains why
4. Agent run: tasks in review queue; approve one discrepancy review and one correction
5. Re-run: corrected record passes and is released; metrics update
6. AI chat: "What is the current deviation rate by source system?"

---

## 16. Open questions

- Is Cortex (extraction, Analyst, semantic views) available on the bootcamp account?
- Is an external volume available for Iceberg?
- Does Snowflake-managed Iceberg support branching, or stay with schema swap?
- Airflow runtime: local Docker / Astro CLI?
- Which LLM endpoint for the agent: Cortex or the bootcamp API key?
