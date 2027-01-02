# Feature 01: Data foundation

## Goal
Reproducible, anonymised source data in the repo and loaded into Snowflake RAW, with proof of more than 1M cash-flow input records.

## Acceptance criteria
- [ ] Contracts reduced by sampling contracts (not rows); all cash flows of sampled contracts kept
- [ ] No orphaned cash flows; every sampled contract has its full installment plan
- [ ] Cash flows ≥ 1,000,000 rows at grain contract × payment
- [ ] Customer numbers, VINs, dealer names and similar values replaced with made-up values; field names generic
- [ ] Files stored as semicolon CSV in `data/` (gitignored), each under 50 MB
- [ ] `data/DATA_DICTIONARY.md` describes every column, grain and source
- [ ] Snowflake setup script creates database, schemas (RAW, AUDIT, PROD, OPS) and stage
- [ ] Load script puts files into RAW tables; `select count(*)` on RAW cash flows matches the file
- [ ] No credentials committed; `.env.example` lists required variables

## Plan
DuckDB script in `generator/` reads the existing test files, samples contracts, anonymises, writes semicolon CSV. `snowflake/01_setup.sql` creates stage and file format; `snowflake/02_load_raw.sql` runs COPY INTO (files uploaded in Snowsight).

## Tasks
1. Inspect existing test files and map columns to the generic schema (PROJECT_SPEC 5.3, 5.4) — done when mapping table is in DATA_DICTIONARY
2. Reduction + anonymisation script — done when output passes the row-count and orphan checks
3. Write CSV, check file sizes — done when all files < 50 MB
4. `snowflake/01_setup.sql` — done when it runs clean on an empty account
5. Load script — done when RAW counts match the files
6. Count proof query (in `snowflake/02_load_raw.sql`, section 4)

## Decisions
- Reuse existing test files instead of a full generator; script kept for reproducibility.
- Native Snowflake tables (no Iceberg in RAW).
- 2027-01-02: Source files are semicolon CSV (file format `CSV_SEMI_CONTRACT_CASHFLOW`), not Parquet; all RAW columns VARCHAR, typed in dbt staging.
