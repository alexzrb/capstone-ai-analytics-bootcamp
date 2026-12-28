# Feature 07: Semantic view and AI chat

## Goal
Users ask plain-language questions about contracts, data quality and agent results and get correct answers with the SQL shown.

## Acceptance criteria
- [ ] Semantic view over PROD marts, DQ results and agent log
- [ ] Entities: contract, cash flow, customer, vehicle, dealer
- [ ] Metrics: financed amount, balloon exposure, maturing volume, deviation rate, test failure rate, agent accuracy
- [ ] Synonyms (e.g. RV = residual value = balloon) and at least 5 verified example queries
- [ ] Chat page answers via Cortex Analyst and shows the generated SQL
- [ ] 5 example questions selectable in the app and listed in README
- [ ] Questions, generated SQL and status logged

## Plan
Semantic view defined in `snowflake/semantic_view.sql` (or YAML); Streamlit page calls Cortex Analyst.

## Tasks
1. Confirm Cortex Analyst / semantic view access on the account
2. Define semantic view
3. Verified queries and synonyms
4. Chat page
5. Query logging

## Decisions
- MCP exposure is optional (feature 09).
