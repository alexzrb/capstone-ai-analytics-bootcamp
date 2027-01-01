# Decisions

Key design decisions and why. Feature-specific decisions are also logged in `docs/features/`.

| Date | Decision | Reason |
| --- | --- | --- |
| 2026-12-25 | Spec-driven development without Spec Kit; Spec Kit only for agent skill 1 | Lean feature specs fit a one-person project; Spec Kit's clarify/analyze pays off on the agent's decision logic |
| 2026-12-27 | Reuse existing CSV source files instead of a full generator | Less effort; files are synthetic, field names made generic in staging |
| 2026-12-27 | RAW loaded with all columns VARCHAR | Load never fails on types; conversion is visible, testable logic in staging |
| 2026-12-27 | dbt v2 (Fusion), no dbt-snowflake package | Snowflake adapter is built into the dbt v2 binary |
| 2026-12-27 | Credentials only in `dbt/.env` (gitignored), key-pair auth | No secrets in the repo; dbt v2 and the VS Code extension load `.env` automatically |
| 2026-12-28 | One documented amount format (digits, optional decimal comma, no thousands separator) | Removes ambiguity; deviations show up as data-quality failures instead of being guessed |
| 2026-12-28 | Allowed values in seeds, tests via `relationships` | One definition for tests, quarantine and labels; codes stay codes |
| 2026-12-28 | Record-level tests `warn`, structural tests `error` | A single bad record must not stop the pipeline; quarantine routes it |
| 2026-12-28 | Quarantine as own intermediate models; stores IDs + rule + value | dbt has no built-in quarantine; audit tables are replaced per run and lack record IDs |
| 2026-12-28 | Checks run on a correction overlay; approved exceptions are skipped | Prepares the data-quality agent (correction, exception, rule change, ticket) without rebuilding later |
| 2026-12-28 | Publish does not wait for decisions; releases PRELIMINARY → FINAL | Good data flows immediately; FINAL marks that every case is decided, like a financial close |
| 2026-12-28 | Reporting date as dbt variable, added as column in staging | Central control now; moves to OPS.LOAD_CONTROL later |
| 2026-12-28 | Loading files into RAW stays outside dbt (manual now, Airflow later) | dbt transforms; uploading and COPY are ingestion |
| 2026-12-30 | Test data as a separate defect delivery (`data/test/`, generator script) appended to RAW, with ground truth seed and test | RAW stays as delivered; defects switch on/off by reloading; every rule is tested automatically |
| 2026-12-30 | Decision unit = contract x rule (`item_key`), one table OPS.DQ_DECISIONS for exceptions, corrections and tickets | One decision covers all records of a contract for a rule; one table keeps the audit trail simple |
| 2026-12-30 | Corrections only for contract columns (codes C01–C10, dates C12); cash-flow findings decided as exception or ticket | Cash flows have no stable key in the source; keeps the overlay simple |
| 2026-12-30 | Release FINAL when no open item is left (open = quarantine item without approved ticket) | Exceptions and corrections leave quarantine on the next build; tickets stay quarantined but count as decided |
| 2026-12-30 | DQ steward agent proposes via Cortex AI_COMPLETE (claude-sonnet-4-5), guardrails in code, never EXCEPTION, never approves | Data stays in Snowflake; a person decides; wrong corrections are costlier than extra tickets |
| 2026-12-30 | Agent evaluation against the ground truth per run (eval mode, OPS.AGENT_PROPOSALS, mart_agent_evaluation) plus reviewer acceptance rate | Measures prompt/model changes instead of judging by feel; acceptance rate also works on real data |
| 2026-12-30 | Ground truth: correction only when one value is derivable from the bad value; ambiguous and new values are tickets | Matches the agent policy; an ambiguous fix needs business input, not a guess |
| 2026-12-30 | Business definitions in the dbt column descriptions, persisted as Snowflake column comments | One source in git, visible in the Horizon Catalog, readable by the agent and later the semantic view |
| 2026-12-30 | Derivable from other fields: status (end date, delinquent amount), currency (borrower country), borrower type (rating, score, scorecard), restructuring flag (number of restructurings), RV guarantee N for standard financing, demo -> used | Business rules from the domain owner; turns tickets into corrections the reviewer can approve |
| 2026-12-31 | No Spec Kit; the document check (feature 05) is specified like the other features | One way of working across the project |
| 2026-12-31 | Contract PDFs generated from validated contracts with planted defects; system-side errors simulated on the document, source untouched | Raw data is never modified; every case has a ground truth with the expected action |
| 2026-12-31 | Source data and all derived data (test delivery, PDFs, ground truth, generated seeds) excluded from git, also from history | Safe side: the numbers come from the source extract |
| 2026-12-31 | Marts: fct_contract + dim_customer only; sums in the semantic view; no dim_vehicle, dim_dealer, dim_date; fct_cashflow possibly later | Lean model for the semantic view and chat; dates via time dimensions and derived columns |
| 2027-01-01 | Semantic view via dbt_semantic_view; exposure for inactive contracts = overdue amount only; Herfindahl per customer group (exposure) and dealer (acquisition volume) | Business meaning in one Snowflake object Cortex Analyst reads; matches the business rules of the domain owner |
| 2027-01-01 | WAP: publish = writing the marts, only for reporting months with a FINAL release (guard macro, tag `published`, default selector); history per month; threshold 1 % | Simple and strict: reporting only ever sees final data, no schema copies |
