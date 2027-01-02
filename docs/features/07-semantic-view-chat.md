# Feature 07: Semantic view and AI chat

## Goal
Business users ask plain-language questions about the contract portfolio (exposure, book value, delinquencies, new business, concentration) and get correct answers, with the SQL shown. The business meaning (metrics, labels, product type, rules) lives in one Snowflake semantic view that Cortex Analyst reads.

## Approach
- Snowflake semantic view, defined in dbt with the package `Snowflake-Labs/dbt_semantic_view` (materialization `semantic_view`), as in the bootcamp's class 4 extra material. Model: `dbt/models/semantic/sv_contract_portfolio.sql`. Built by `dbt build`, in version control, with lineage from the marts.
- Not dbt's MetricFlow: Cortex Analyst reads Snowflake semantic views; defining metrics twice would drift.

## Tables in the view
| Logical table | Source | Key |
|---|---|---|
| contracts | `fct_contract` | contract_key |
| customers | `dim_customer` | customer_id |
| customer_groups | `sv_grain_customer_group` (technical helper, key only) | customer_group_id |
| dealers | `sv_grain_dealer` (technical helper, key only) | dealer_id |
| product_groups, statuses, segments, new_used, borrower_types | code-list seeds (labels) | code |

Relationships: contracts -> customers -> customer_groups; customers -> borrower_types; contracts -> dealers and the four contract code lists.

## Metrics (active = contract_status_code 0)
| Metric | Definition | Contracts |
|---|---|---|
| total_net_book_value | SUM(net_book_value) | active only (delivered NBV of inactive contracts is not reliable) |
| total_delinquent_amount | SUM(delinquent_amount) | all (inactive contracts are delivered because they hold unpaid amounts) |
| total_exposure | SUM(exposure); exposure = NBV + delinquent for active, delinquent only for inactive (column in `fct_contract`) | all |
| active_contracts | COUNT | active |
| active_customers | COUNT DISTINCT customer | active |
| acquisition_volume | SUM(financed_amount), by acquisition month | active |
| weighted_avg_customer_rate | SUM(rate x financed amount) / SUM(financed amount) | active |
| total_nominal_margin, payment_multiple | customer payments vs financed amount (feature 11) | active |
| hhi_customer_group_exposure | Herfindahl index of exposure over customer groups: SUM(group share^2) | all |
| hhi_dealer_acquisition_volume | Herfindahl index of acquisition volume over dealers | active |

Dimensions: product group (code, label), product type (STFIN = financing, else leasing; defined in the view), status, segment, new/used, currency, brand, RV guarantee, restructuring flag, maturity bucket, start/end year, acquisition month, start/end/acquisition/reporting date, customer, customer group, borrower type (code, label), country, dealer.

## Known limits (stated in the view's instructions)
- Amounts summed across currencies without conversion.
- The data is a portfolio snapshot: acquisitions of older months are understated (ended, paid-off contracts are not delivered), so acquisition metrics describe the current book by vintage.
- One reporting date per build.

## Acceptance criteria
- [ ] Package installed; `sv_contract_portfolio` built by `dbt build`
- [ ] `fct_contract.exposure` follows the inactive rule; test `assert_exposure_rule` passes
- [ ] Every metric returns the same number via `semantic_view(...)` as a plain SQL check
- [ ] Herfindahl indices checked against a plain SQL calculation
- [ ] Synonyms and comments on tables, dimensions and metrics; custom instructions for Cortex Analyst
- [ ] At least 5 verified example questions
- [ ] Cortex Analyst answers the example questions in Snowsight
- [ ] Business-chat agent (Cortex Agent with Cortex Analyst as a tool) and chat page in the app, with the generated SQL shown

## Tasks
1. [x] `fct_contract.exposure` rule, dealer test, grain helpers `sv_grain_customer_group`, `sv_grain_dealer` (written; to be built)
2. [x] Package and semantic view model (written; to be built)
3. [ ] Checks: metrics vs plain SQL
4. [ ] Verified queries
5. [ ] Cortex Analyst / agent `PORTFOLIO_CHAT_AGENT` (definition `snowflake/agents/portfolio_chat_agent.md`) and chat page

## Decisions
- 2027-01-01: Snowflake semantic view via `dbt_semantic_view` (as in the bootcamp extra material), not MetricFlow.
- 2027-01-01: Metrics and scopes as in the table above; Herfindahl per customer group on exposure and per dealer on acquisition volume. No delinquency share, no total financed amount.
- 2027-01-01: Exposure rule for inactive contracts in `fct_contract` (one definition for view, app and SQL); delivered NBV kept on the fact unchanged.
- 2027-01-01: Backlog data-quality rules: inactive contracts with NBV > 0; acquisitions not flagged active.
- MCP exposure is optional (feature 09).
- 2027-01-01: The Herfindahl index needs tables at customer-group and dealer grain. They are technical helpers of the semantic view (`models/semantic/sv_grain_*`, key only), not dimensions; the marts stay `fct_contract` and `dim_customer`.
- 2027-01-01: Facts of another table are aggregated as semantic expressions (facts), not physical columns (`contracts.exposure_amount`).
- 2027-01-01: Every chat answer starts with the release status of the reporting date (PRELIMINARY / FINAL / BLOCKED / no release), from the custom tool `get_release_status`, incl. open items, contracts held back and a stale-status warning when the data was rebuilt after the release.
- 2027-01-01: `get_release_status` dropped: the marts only receive FINAL months (feature 04), so every figure is final. The view holds one snapshot per reporting month (key contract_key + reporting_date); without a named month the latest one is used.
- 2027-01-02: The portfolio chat is also in the Streamlit app, as page Portfolio chat (see feature 06). It calls PORTFOLIO_CHAT_AGENT with `DATA_AGENT_RUN` and shows the generated SQL and its result under each answer.
