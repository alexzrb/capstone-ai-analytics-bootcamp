# Feature 02: dbt transformation, tests and quarantine

## Goal
Clean, typed models from RAW to marts, where failing records are quarantined with a reason and never reach the agent input. Allowed values and rules are defined once and used by tests and quarantine alike.

## Acceptance criteria

### Staging
- [x] `stg_contracts` and `stg_cashflows`: 1:1 with the source, generic snake_case names, types converted, codes kept as codes, no filtering
- [x] Amounts follow one documented format (digits, optional decimal comma, no thousands separator); other values become NULL
- [x] ~~`assert_raw_cashflow_amount_format` reports raw amounts that do not match the format~~ replaced by rule F02 (2027-01-02)
- [x] Allowed values live in seeds (10 code lists, all columns `varchar`); rules C01–C10 check them (the earlier staging `relationships` tests were removed 2027-01-02)
- [x] Record-level problems are DQ rules (quarantine), not dbt tests; dbt tests check the pipeline (`error`) or cases no rule covers (`warn`)
- [ ] Every staging model carries `reporting_date` from the dbt variable `reporting_date`; dbt stops with a clear error when it is missing

### Quarantine
- [ ] `int_contracts_corrected`, `int_cashflows_corrected`: staging plus approved corrections (pass-through until feature 09)
- [x] `dq_rules.csv` rule catalogue: rule_id, record_type, column, check type, reference seed, action (`quarantine`), description, related columns
- [ ] `int_dq_contract_failures`, `int_dq_cashflow_failures`: one row per record x broken rule
- [ ] Contract rules: C01–C10 code not in seed, C11 key empty, C12 mandatory date empty or unreadable, C13 end date not after start date, C15 duplicate contract key
- [ ] Cash-flow rules: F01 no matching contract, F02 date or amount empty or unreadable, F03 date outside contract term
- [ ] `int_dq_quarantine` holds only IDs, rule, column, failed value, reporting_date, detected_at (not the whole record); approved exceptions are skipped
- [ ] Propagation: a failing cash flow quarantines its contract; a quarantined contract takes all its cash flows with it
- [ ] `int_contracts_valid`, `int_cashflows_valid` = corrected minus quarantine; everything downstream builds on these
- [ ] Safety tests: no valid record is in quarantine; every quarantine rule_id exists in `dq_rules`
- [ ] Smoke check: valid + quarantined = staging, for contracts and cash flows

### Marts and run results
- [ ] `fct_contract`: one row per validated contract (key: contract_id + source_system, per reporting date); measures net book value, delinquent amount, exposure (= net book value + delinquent amount), sales price, financed amount, balloon/RV, rate; contract attributes as codes, incl. rating and score (contract-level, depend on signing date); derived date columns (start/end year, remaining term, maturity bucket)
- [ ] `dim_customer`: one row per customer, descriptive only: customer group, borrower type, borrower country (no rating, no sums)
- [ ] Sums (net book value, delinquencies, exposure per customer, group, borrower type) are computed in the semantic view (feature 07), not stored in the marts
- [ ] Run results loaded into OPS.DQ_RUN_RESULTS for the dashboard trend
- [ ] `dbt build` passes end to end on clean data

## Plan
Layers: RAW (all VARCHAR) → staging (1:1, typed) → corrected (overlay) → failures → quarantine → valid → marts. Rules for allowed values come from seeds through the macro `dq_allowed_values`. Tests on staging report; the quarantine routes. The WAP gate (feature 04) decides on the whole load.

## Tasks
1. dbt project setup, profiles via env vars (done)
2. Staging models, seeds and relationships tests (done)
3. Reporting date: variable, macro, column in staging
4. Correction layer as pass-through
5. Rule catalogue and contract rules C01–C10
6. Contract rules C11–C13, C15
7. Cash-flow rules F01–F03
8. Quarantine model with propagation
9. Valid models and safety tests
10. Marts: `fct_contract`, `dim_customer`
11. Run-results loading into OPS

## Open
- Cash-flow grain: several cash flows on the same date (duplicates or legitimate?)
- PD / LGD / customer rate: percent or decimal
- Negative amounts (C14): allowed for which columns, e.g. subsidy
- Labels for empty seed entries
- Consistency rules with the available fields: cash-flow count vs term, last cash flow vs balloon, sum vs financed amount (financed amount = sales price − down payment, to confirm)

## Decisions
- 2026-12-28: Record-level quarantine here; batch-level release gate is feature 04.
- 2026-12-28: RAW loaded as VARCHAR; types set in staging.
- 2026-12-28: Allowed values in seeds instead of `accepted_values` lists; one definition used by tests, quarantine and labels.
- 2026-12-28: Cash-flow source has only CMSContractNumber, SourceSystem, CashFlowDate, CashFlowAmount; rules based on redemption/interest dropped.
- 2026-12-28: Quarantine stores IDs + rule + failed value, not the full record.
- 2026-12-28: A failing cash flow quarantines its contract, and vice versa.
- 2026-12-28: Publishing does not wait for decisions; quarantined records follow on a later run.
- 2026-12-31: Marts reduced to `fct_contract` and `dim_customer`. No `fct_cashflow` for now (maybe later), no `dim_vehicle`, `dim_dealer`, `dim_date` (dates handled by semantic-view time dimensions and derived columns on the fact). `int_cashflow_agg_by_contract` dropped.
- 2026-12-31: Exposure = net book value + delinquent amount. Amounts summed across currencies without conversion (known simplification). Inactive contracts included.
- 2026-12-31: Rating and score stay on the fact (they depend on when the contract was signed). Borrower type is one per customer (checked; only generated test contracts differ).
- 2026-12-31: Product type (financing vs leasing, from the product group) is defined in the semantic view, not stored on the fact.
- 2026-12-31: The marts hold codes only. The code-list seeds (contract_statuses, financial_product_groups, asset_type_segments, new_used_types, borrower_types) are used directly as dimensions in the semantic view for the labels.
- 2027-01-02: Removed the dbt tests that duplicated DQ rules: `relationships` on the 10 code fields of `stg_contracts` (C01–C10), `not_null` / `relationships` on the cash-flow keys, date and amount (F01, F02), and `assert_raw_cashflow_amount_format` (F02). Remaining warn tests cover cases no rule covers (duplicate cash-flow dates, customer with several borrower types, gaps in the marts).
- 2027-01-02: Removed the warn test `assert_stg_cashflows_unique_grain` (several cash flows on one date are numbered by cash_flow_seq; not a pipeline check). Added key checks with severity error on `int_contracts_valid` (contract_id, source_system not null; combination unique) and `int_cashflows_valid` (contract_id, source_system, cash_flow_date, cash_flow_seq not null; combination unique): after the quarantine every key must be clean, checked in the normal build before publishing.
- 2027-01-02: New rules C16 (dealer number empty) and C17 (customer number empty), check type mandatory_value, quarantine; both not derivable, always a ticket. After the quarantine `int_contracts_valid` checks dealer_id and customer_id not null (error). Removed all remaining dbt warn tests: customer with several borrower types (no rule: `dim_customer` takes the most frequent type), `dealer_id` not null and the `customer_id` relationship on `fct_contract` (replaced by C16/C17), `maturity_bucket` values (cannot fail). dbt tests are now pipeline checks only (error); every check of the delivered data is a DQ rule.
- 2027-01-02: Action `warn_only` dropped: every rule quarantines and waits for a decision; a finding without a decision would be a warning nobody acts on.
