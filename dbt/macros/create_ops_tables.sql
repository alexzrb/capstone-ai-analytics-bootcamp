{#-
  Creates the OPS schema and its tables if they do not exist yet.
  OPS holds state that must survive dbt rebuilds and schema swaps:
  releases, release snapshots and data-quality decisions.

  Runs automatically at the start of every dbt run (on-run-start in
  dbt_project.yml) and inside register_release. Safe to run repeatedly.
-#}
{% macro ops_schema() -%}
    {{ target.database }}.{{ var('ops_schema', target.schema ~ '_OPS') }}
{%- endmacro %}

{% macro create_ops_tables() %}
    {% if execute %}
        {%- set ops = ops_schema() -%}
        {% do run_query("create schema if not exists " ~ ops) %}
        {% do run_query("
            create table if not exists " ~ ops ~ ".releases (
                release_id              varchar,
                reporting_date          date,
                version                 integer,
                status                  varchar,
                contracts_total         integer,
                contracts_quarantined   integer,
                quarantine_share_pct    number(9, 4),
                threshold_pct           number(9, 4),
                open_items              integer,
                gate_result             varchar,
                published_at            timestamp_ntz,
                published_by            varchar,
                finalised_at            timestamp_ntz,
                finalised_by            varchar,
                dbt_invocation_id       varchar
            )") %}
        {% do run_query("
            create table if not exists " ~ ops ~ ".release_dq_snapshot (
                release_id                varchar,
                reporting_date            date,
                rule_id                   varchar,
                record_type               varchar,
                action                    varchar,
                source_system             varchar,
                affected_contracts        integer,
                affected_cashflows        integer,
                pct_of_source_contracts   number(9, 4),
                snapshot_at               timestamp_ntz
            )") %}
        {% do run_query("
            create table if not exists " ~ ops ~ ".dq_decisions (
                decision_id       varchar,
                item_key          varchar,
                contract_key      varchar,
                contract_id       varchar,
                source_system     varchar,
                rule_id           varchar,
                decision_type     varchar,
                column_name       varchar,
                old_value         varchar,
                new_value         varchar,
                reason            varchar,
                valid_until       date,
                status            varchar,
                reporting_date    date,
                proposed_by       varchar,
                proposed_at       timestamp_ntz,
                decided_by        varchar,
                decided_at        timestamp_ntz
            )") %}
        {% do run_query("
            create table if not exists " ~ ops ~ ".agent_action_log (
                log_id             varchar,
                run_id             varchar,
                agent              varchar,
                reporting_date     date,
                pattern_key        varchar,
                rule_id            varchar,
                failed_value       varchar,
                items              integer,
                evidence           variant,
                llm_model          varchar,
                llm_response       variant,
                classification     varchar,
                decision_type      varchar,
                new_value          varchar,
                confidence         number(4, 2),
                guardrail_result   varchar,
                guardrail_details  varchar,
                action             varchar,
                created_at         timestamp_ntz
            )") %}
        {% do run_query("
            create table if not exists " ~ ops ~ ".agent_proposals (
                proposal_id        varchar,
                run_id             varchar,
                run_mode           varchar,
                agent              varchar,
                llm_model          varchar,
                reporting_date     date,
                item_key           varchar,
                contract_key       varchar,
                contract_id        varchar,
                source_system      varchar,
                rule_id            varchar,
                column_name        varchar,
                failed_value       varchar,
                pattern_key        varchar,
                classification     varchar,
                decision_type      varchar,
                new_value          varchar,
                confidence         number(4, 2),
                reason             varchar,
                guardrail_result   varchar,
                guardrail_details  varchar,
                decision_id        varchar,
                created_at         timestamp_ntz
            )") %}
        {% do run_query("
            create table if not exists " ~ ops ~ ".review_queue (
                task_id            varchar,
                run_id             varchar,
                pdf_file           varchar,
                contract_id        varchar,
                source_system      varchar,
                root_cause         varchar,
                action             varchar,
                team               varchar,
                priority           varchar,
                status             varchar,
                evidence           variant,
                reason             varchar,
                confidence         number(4, 2),
                created_by         varchar,
                created_at         timestamp_ntz,
                decided_by         varchar,
                decided_at         timestamp_ntz,
                decision_comment   varchar
            )") %}
    {% endif %}
    select 1
{% endmacro %}
