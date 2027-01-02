# Contract Document Check & DQ Steward Agent

Snowflake + dbt capstone. A pipeline that loads leasing and financing contracts and their
cash flows, checks and quarantines bad records, reconciles the contract data with terms
extracted from contract PDFs, and publishes only audited data (Write-Audit-Publish).
Three Cortex Agents work on the results: a data-quality steward, a document checker and a
portfolio chat. A Streamlit app shows data quality, the review queue and the releases.

- Design: [`docs/PROJECT_SPEC.md`](docs/PROJECT_SPEC.md), one spec per feature in [`docs/features/`](docs/features/)
- Data flow at a glance: [`docs/data-flow-dq.html`](docs/data-flow-dq.html)
- Decisions: [`docs/decisions.md`](docs/decisions.md)

## Prerequisites

- Snowflake account with a role that can create stages, tables, procedures, semantic views and
  Cortex Agents, and use Cortex AI functions (`AI_EXTRACT`, `AI_PARSE_DOCUMENT`, `AI_COMPLETE`)
- Key-pair authentication for your Snowflake user (private key file outside the repo)
- dbt 2.x (Fusion), [uv](https://docs.astral.sh/uv/), Python 3.12 or 3.13
- A contract extract and a cash-flow extract (semicolon CSV, decimal comma, dates DD.MM.YYYY).
  **Source data and everything derived from it stay out of git**; you point the generators at your files.

## One-time setup

1. **Python packages:** `uv sync`
2. **Credentials:** copy `dbt/.env.example` to `dbt/.env` and fill it in (account, user, key path,
   passphrase, role, warehouse, database, schema, `DBT_REPORTING_DATE`). `dbt/.env` is gitignored;
   dbt reads it automatically when run from `dbt/`.
3. **dbt packages:** `cd dbt` then `dbt deps` (installs `dbt_semantic_view`)
4. **SQL scripts:** in a Snowflake worksheet, set database, schema and warehouse at the top of each
   script before running it (the repo versions hold placeholders).

## Runbook

Steps 1-9 set everything up and run it once. The monthly cycle below repeats steps 10-15.
To start from scratch, first run `snowflake/00_reset_capstone.sql` (removes the capstone data; agents, tools and stages are kept).

### Load

| # | Step | How |
|---|---|---|
| 1 | Stage and file format | worksheet: `snowflake/01_setup.sql` |
| 2 | Upload the extracts to the stage | Snowsight (stage `CAPSTONE_SOURCE_DATA` -> + Files) into `contracts/` and `cashflows/`, or `snow stage copy` (see the script) |
| 3 | Load RAW (all columns as text, as delivered) | worksheet: `snowflake/02_load_raw.sql` |

### Test data and contract PDFs (optional, but needed for the demo and the evaluations)

Set `CONTRACTS_FILE` and `CASHFLOWS_FILE` at the top of both generators to your extracts. From the repo root:

| # | Step | How |
|---|---|---|
| 4 | Test delivery with planted defects + ground truth | `uv run python generator/make_defect_delivery.py` -> `data/test/`, seed `dq_expected_defects.csv` |
| 5 | Load the test delivery (appended to RAW) | upload `data/test/*.csv` to `@CAPSTONE_SOURCE_DATA/test/contracts/` and `/test/cashflows/`, then worksheet: `snowflake/03_load_test_delivery.sql` |
| 6 | Contract PDFs with planted defects + ground truth | `uv run python generator/make_contract_pdfs.py` -> `data/pdfs/`, `data/ground_truth/`, seed `doc_check_ground_truth.csv` |

Close the ground-truth CSVs in Excel before running a generator (Windows locks open files).

### Transform, extract, tools

| # | Step | How |
|---|---|---|
| 7 | Write and audit | `cd dbt` then `dbt seed` and `dbt build` (staging, checks, quarantine, valid models; the published marts are skipped on purpose) |
| 8 | Read the PDFs with Cortex | worksheet: `snowflake/04_extract_documents.sql` (creates stage `CAPSTONE_SOURCE_DOCS`; upload `data/pdfs/*.pdf` into `contracts/` in Snowsight; then run the rest). Then `dbt build` again for the document check |
| 9 | Agent tools and agents | worksheet: `snowflake/05_agent_tools.sql` (DQ steward) and `snowflake/06_doc_check_tools.sql` (document check). In Snowsight (AI & ML -> Agents) create the three agents from `snowflake/agents/*.md`: `DQ_STEWARD_AGENT`, `DOC_CHECK_AGENT`, `PORTFOLIO_CHAT_AGENT` (Cortex Analyst on `SV_CONTRACT_PORTFOLIO`) |

### Monthly cycle (per reporting date)

Set `DBT_REPORTING_DATE` in `dbt/.env` to the new month, load the month's files (steps 2-3), then:

| # | Step | How |
|---|---|---|
| 10 | Write and audit | `dbt build` |
| 11 | Register a release | `dbt run-operation register_release` -> BLOCKED (quarantine share above 1 %), PRELIMINARY (items open) or FINAL (all decided) |
| 12 | Review data quality | DQ steward in Snowsight: "Work through all open items." Then approve or reject the proposals in the app (exceptions are decided by a person) |
| 13 | Apply the decisions | `dbt build --select source:ops.dq_decisions+ --exclude tag:published` |
| 14 | Register again | `dbt run-operation register_release`; repeat 12-14 until **FINAL** |
| 15 | Publish | `dbt build --select tag:published` - writes the month into `fct_contract` and `dim_customer` and (re)builds the semantic view on them; refused unless the reporting date is FINAL. No `--full-refresh`: the first publish creates the tables, later ones replace only this month; a full refresh would delete the earlier published months |

**Selection and the published models:** a plain `dbt build` never builds the published models
(default selector in `dbt/selectors.yml`). As soon as you add `--select` or `--exclude`, the default
selector no longer applies, so add `--exclude tag:published` yourself, e.g.
`dbt build --select source:ops.dq_decisions+ --exclude tag:published`. Otherwise the publish guard
stops `fct_contract` with "Publish refused" (nothing is written, but the run reports an error).

Document check (any time after step 10): ask `DOC_CHECK_AGENT` to "work through the open
document-check cases". Portfolio questions: ask `PORTFOLIO_CHAT_AGENT` (final data only).

### App

```
uv run --env-file dbt/.env streamlit run app/streamlit_app.py
```

Two pages (menu in the sidebar):
- **Data quality:** release status, a status strip, and tabs that follow the workflow:
  1 · Problems (quarantine, contract detail), 2 · Decide (propose yourself, or ask the DQ steward agent), 3 · Approve (approve or reject), Log.
- **Portfolio chat:** questions on the published (FINAL) data via the portfolio chat agent, with the generated SQL, the result table and a chart. `R` refreshes.

**In Snowflake:** `snowflake/07_streamlit_app.sql` (warehouse runtime): upload the five files from
`app/` (incl. `environment.yml`) to the stage `CAPSTONE_APP`, then `CREATE STREAMLIT`. The app reads
the schema it is created in and `<schema>_OPS`.

## Checking results

```sql
-- release history
select * from <schema>_OPS.RELEASES order by reporting_date, version;
-- document check: agent vs ground truth
select count(*) documents, count_if(action_correct) correct,
       count_if(false_positive) false_positives, count_if(false_negative) false_negatives
from mart_doc_check_evaluation;
-- portfolio figures through the semantic view
select * from semantic_view(sv_contract_portfolio
  metrics total_exposure, active_contracts dimensions product_type);
```

dbt test failures are stored in the schema `<schema>_dbt_test__audit`.

## Reopening a FINAL month (exception)

A FINAL reporting date is locked. To correct it:

```sql
update <schema>_OPS.RELEASES set status = 'REOPENED'
 where reporting_date = '<YYYY-MM-DD>' and status = 'FINAL';
```

Then the normal cycle from step 12: decide, apply, register until FINAL, publish (replaces that month
in the marts). The REOPENED row stays as the audit trail.

## Repository layout

| Folder | Contents |
|---|---|
| `snowflake/` | numbered reset, setup, load, extraction and agent-tool scripts; agent definitions in `snowflake/agents/` |
| `generator/` | test delivery and contract PDF generators (read your extracts, never change them) |
| `dbt/` | staging, intermediate (checks, quarantine, valid), marts (published and work marts), semantic view, seeds, tests, macros (OPS tables, release, publish guard) |
| `app/` | Streamlit app |
| `docs/` | project spec, feature specs, decisions, data-flow page |
| `data/` | local only (gitignored): test delivery, PDFs, ground truth |
