# Feature 01: Data foundation

## Goal
Reproducible, anonymised source data in the repo and loaded into Snowflake RAW, with proof of more than 1M cash-flow input records.

## Acceptance criteria
- [ ] Contracts reduced by sampling contracts (not rows); all cash flows of sampled contracts kept
- [ ] No orphaned cash flows; every sampled contract has its full installment plan
- [ ] Cash flows ≥ 1,000,000 rows at grain contract × payment
- [ ] Customer numbers, VINs, dealer names and similar values replaced with made-up values; field names generic
- [ ] Files stored as Parquet in `data/`, each under 50 MB
- [ ] `data/DATA_DICTIONARY.md` describes every column, grain and source
- [ ] Snowflake setup script creates database, schemas (RAW, AUDIT, PROD, OPS) and stage
- [ ] Load script puts files into RAW tables; `select count(*)` on RAW cash flows matches the file
- [ ] No credentials committed; `.env.example` lists required variables

## Plan
DuckDB script in `generator/` reads the existing test files, samples contracts, anonymises, writes Parquet. `snowflake/01_setup.sql` creates objects. `scripts/load_raw.py` (or SQL) runs PUT + COPY INTO.

## Tasks
1. Inspect existing test files and map columns to the generic schema (PROJECT_SPEC 5.3, 5.4) — done when mapping table is in DATA_DICTIONARY
2. Reduction + anonymisation script — done when output passes the row-count and orphan checks
3. Write Parquet, check file sizes — done when all files < 50 MB
4. `snowflake/01_setup.sql` — done when it runs clean on an empty account
5. Load script — done when RAW counts match the files
6. Count proof query saved in `snowflake/checks.sql`

## Decisions
- Reuse existing test files instead of a full generator; script kept for reproducibility.
- Parquet, native Snowflake tables (no Iceberg in RAW).
