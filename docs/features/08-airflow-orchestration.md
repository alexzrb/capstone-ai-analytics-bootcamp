# Feature 08: Airflow orchestration

## Goal
One DAG runs the whole pipeline in order, with the release gate as a visible branch.

## Acceptance criteria
- [ ] DAG tasks: load files → Cortex extraction → dbt build (audit) → gate → publish or block → agent run
- [ ] Gate branch: pass → publish; fail → block + alert/log, agent not run on new data
- [ ] Retries on transient failures; run history visible
- [ ] Runs locally (Docker / Astro CLI) with instructions in README
- [ ] No credentials in DAG code

## Plan
Python/Bash operators calling existing scripts and dbt; BranchPythonOperator for the gate.

## Tasks
1. Local Airflow setup
2. DAG with linear steps
3. Branching on gate result
4. End-to-end run, clean and blocked

## Decisions
- Fallback if Airflow is not feasible: `scripts/run_pipeline.py` with the same steps.
