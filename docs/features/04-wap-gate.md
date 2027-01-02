# Feature 04: Write-Audit-Publish (release gate)

## Goal
Only audited data reaches the reporting layer. Data is written and audited on the working side (staging, overlay, checks, quarantine, review); the published marts receive a reporting month only when its release is **FINAL**. The marts keep one version per reporting month and the history of all months.

## Design
| Step | What | Where |
|---|---|---|
| **Write** | load RAW, `dbt build` staging, overlay, checks, quarantine, valid models, work marts | dbt schema; `dbt build` (default selector excludes published models) |
| **Audit** | dbt tests, quarantine rules, review loop (app, DQ steward, document check), release register with gate: quarantine share <= 1 % else BLOCKED; FINAL when no item is open | `dbt run-operation register_release`, OPS.RELEASES |
| **Publish** | write the reporting month into the published marts; refused unless the reporting date has a FINAL release | `dbt build --select tag:published`; guard macro `assert_release_final` |

- Published models (tag `published`): the semantic view `sv_contract_portfolio` and its grain helpers (built after the marts, because they read them), and the marts `fct_contract` (incremental, delete+insert per reporting month: a month is replaced as a whole, other months stay) and `dim_customer` (incremental upsert on customer: new customers added, attributes updated, nobody removed).
- Work marts (normal build, not published): `mart_doc_check_candidates`, evaluation views. They serve the review side.
- The semantic view and the portfolio chat read the published marts: every figure is final. `get_release_status` is dropped.
- Reopen (exception, manual): `update OPS.RELEASES set status = 'REOPENED' where reporting_date = ... and status = 'FINAL'`, then decide, build, register, publish again. `register_release` only locks on status FINAL, so a reopened date gets a new version; the republish replaces that month in the marts.

## Acceptance criteria
- [ ] `dbt build` (no selection) never writes the published marts (`selectors.yml`, default selector)
- [ ] `dbt build --select tag:published` fails without changing the marts when the reporting date is not FINAL
- [ ] With a FINAL release the month is written; publishing the same month again replaces it; other months stay
- [ ] `dim_customer` keeps customers of earlier months and updates attributes
- [ ] Release gate: quarantine share above 1 % -> BLOCKED (cannot become FINAL, so never published)
- [ ] Reopen procedure documented (README)
- [ ] Semantic view: key per month, instruction "figures are final; filter one reporting date unless a trend is asked"

## Tasks
1. [x] Threshold 1 % (dbt var, macro default, app default)
2. [x] `selectors.yml` default selector without `tag:published`
3. [x] Guard macro `assert_release_final` as pre-hook of the published models
4. [x] `fct_contract` incremental per month, `dim_customer` upsert, tests per month
5. [x] Semantic view key and instructions; drop `get_release_status`
6. [x] ~~First publish with `--full-refresh` after the next FINAL~~ not needed (see decisions, 2027-01-02)

## Decisions
- 2027-01-01: Publish = writing the published marts, triggered by a FINAL release (replaces the earlier AUDIT/PROD schema-swap plan: simpler, same WAP principle, no copies).
- 2027-01-01: History per reporting month in the marts, one version per month (the latest publish replaces the month).
- 2027-01-01: Quarantine threshold 1 % (was 2 %). Releases keep the threshold they were registered with.
- 2027-01-01: Corrections after FINAL are an exception: reopen by SQL (status REOPENED, kept as audit trail), then the normal cycle.
- 2027-01-01: Row-count and duplicate-load checks not built (not needed for the capstone).
- 2027-01-02: No `--full-refresh` for publishing. It was needed only once, to turn the existing `fct_contract` / `dim_customer` tables into incremental models. A first publish (or one after a reset) creates the tables; new columns are added by `on_schema_change='append_new_columns'`. A full refresh would rebuild `fct_contract` from the current month only and delete the published history.
