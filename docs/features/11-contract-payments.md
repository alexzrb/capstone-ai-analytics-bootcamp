# Feature 11: Customer payments vs financed amount

## Goal
Show, per contract and for the portfolio, how much the captive finances (the investment) and how much the customer pays back over the contract: instalments plus residual value / balloon. Payments should exceed the investment; the difference is the nominal margin (interest income, before funding costs and without time value).

## Definitions
| Figure | Definition | Source |
|---|---|---|
| financed_amount (investment) | sales_price - down_payment | contract file (already in `fct_contract`) |
| total_instalments | SUM(cash_flow_amount) over the full schedule | cash flow file (`int_cashflows_valid`) |
| residual value / balloon | balloon_residual_value | contract file (already in `fct_contract`) |
| customer_payments | total_instalments + balloon_residual_value | derived |
| nominal_margin | customer_payments - financed_amount | derived |
| payment_multiple | customer_payments / financed_amount (e.g. 1.12x) | metric only (ratio of sums) |

Assumptions (stated by the user, 2027-01-02):
- The cash flow file holds only instalments, and the full schedule from the contract start.
- Down payment and residual value / balloon are in the contract file only, not in the cash flows.
- The residual value / balloon counts as paid by the customer.

Not in scope: funding costs, discounting / IRR, fees, currency conversion.

## Approach
- No new datamart and no new model. A CTE in `fct_contract` sums the valid cash flows per contract; `fct_contract` gets the columns; the semantic view gets the metrics, so the portfolio chat can answer with them.
- Quarantine needs no extra handling: contracts with a quarantined cash flow are not in `int_contracts_valid` (propagation), so every contract in `fct_contract` has a complete, valid schedule.

## Plan
1. `fct_contract`: CTE `instalments` on `int_cashflows_valid`, grouped by contract_id and source_system (total_instalments); left join.
2. `fct_contract`: columns total_instalments, customer_payments, nominal_margin.
3. Semantic view: metrics total_nominal_margin and payment_multiple (active contracts only), plus synonyms and comments; acquisition_volume gets the synonyms 'financed amount' / 'investment'.
4. Test `assert_customer_payments_rule`; `on_schema_change='append_new_columns'` so publishing adds the new columns without a full refresh.
5. Agent instructions / sample question for the portfolio chat, app sample question.

## Acceptance criteria
- [ ] `fct_contract.customer_payments = total_instalments + balloon_residual_value` and `nominal_margin = customer_payments - financed_amount` (singular test `assert_customer_payments_rule`)
- [ ] Sum of `total_instalments` in `fct_contract` equals the sum of `int_cashflows_valid` for the same contracts (checked once by hand after the build; not a dbt test, because `fct_contract` is only rebuilt on publish and would differ after a new delivery)
- [ ] Metrics return the same numbers via `semantic_view(...)` as a plain SQL check
- [ ] Portfolio chat answers "What is the payment multiple by product type?"

## Decisions
- 2027-01-02: Customer payments = instalments (cash flow file) + residual value / balloon (contract file), against the financed amount (sales price - down payment). No new datamart; columns in `fct_contract`, metrics in the semantic view.
- 2027-01-02: Instalments summed in a CTE in `fct_contract`, not in a separate intermediate model.
- 2027-01-02: Metrics count active contracts only. No check or warning on contracts whose payments are below the financed amount: the figures are only calculated.
- 2027-01-02: No separate metrics for instalments, residual value or customer payments in the semantic view; only total_nominal_margin and payment_multiple.
