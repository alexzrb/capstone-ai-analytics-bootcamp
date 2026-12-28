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
