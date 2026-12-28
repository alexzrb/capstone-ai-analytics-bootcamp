# Feature 04: Write-Audit-Publish release gate

## Goal
Only audited loads reach PROD; a systemic problem never gets published, and the previous version stays live.

## Acceptance criteria
- [ ] dbt builds into the AUDIT schema; agent, app and semantic view read only PROD
- [ ] Load with a key-integrity violation → publish blocked
- [ ] Quarantine share > 2% of contracts → publish blocked
- [ ] Row count deviates > ±10% from the last published load → publish blocked
- [ ] Clean load → AUDIT swapped into PROD atomically
- [ ] Every attempt logged in OPS.PUBLISH_LOG (timestamp, result, failed criteria)
- [ ] A blocked publish leaves PROD unchanged
- [ ] Demo: a cash-flow file loaded twice is blocked by the gate

### Releases
- [ ] OPS.RELEASES: release_id, reporting_date, version, status, open_items, published_at, finalised_at, finalised_by, gate_result
- [ ] Each publish creates a new version per reporting date (`2026-12-31_v1`, `_v2`, ...) with status PRELIMINARY; a blocked attempt is logged as BLOCKED
- [ ] A release becomes FINAL when open items = 0 (every quarantine case and proposal decided) and the correction run has gone through
- [ ] A FINAL reporting date cannot be overwritten; changes only as a deliberate new version
- [ ] Agent results and quarantine entries carry release_id / reporting_date
- [ ] Each release stores a snapshot of quarantine figures per rule (count, share) for the trend in the app
- [ ] First version: release register written after a successful dbt build; full AUDIT/PROD gate and schema swap afterwards

### Reporting-date checks (batch level, severity error)
- [ ] reporting_date present
- [ ] Later: one date per file and contracts/cash flows matching (only if the files carry a date column)
- [ ] Later: plausible (not in the future, month-end if monthly) and consistent with release history

## Plan
dbt target `audit`; gate checks as SQL/macro reading audit models and OPS history; publish via `ALTER SCHEMA AUDIT SWAP WITH PROD` in a macro or script; orchestration in feature 08.

## Tasks
1. AUDIT/PROD targets and PUBLISH_LOG table
2. Gate check macro (three criteria)
3. Publish macro (swap) + logging
4. Test cases for each criterion (pass and block)
5. Demo injection script for the systemic defect

## Decisions
- Schema swap instead of Iceberg branches (native tables, simpler, atomic).
- Thresholds initial: 2% quarantine share, ±10% row count.
- 2026-12-28: Status (PRELIMINARY / FINAL / BLOCKED) lives in OPS.RELEASES, not in the data models; data carries release_id and reporting_date.
- 2026-12-28: Reporting date set centrally as dbt variable for now; later in OPS.LOAD_CONTROL with Airflow and the app.
- 2026-12-28: PROD holds only the current reporting date for now; reporting_date is part of the fact keys so monthly history can be added later.
- 2026-12-28: The PDF agent runs on preliminary releases.
