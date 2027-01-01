{#-
  Registers a release after a successful dbt build:
      dbt build
      dbt run-operation register_release

  - Creates the OPS schema and tables if they do not exist yet
    (schema: <target schema>_OPS, override with var ops_schema).
  - Refuses a new release for a reporting date that is already FINAL.
  - Next version per reporting date: <reporting_date>_v<n>.
  - Status BLOCKED when the quarantine share exceeds var quarantine_threshold_pct;
    FINAL when no open item is left; otherwise PRELIMINARY.
  - Open item = quarantine item (contract x rule) without an approved TICKET.
    Approved exceptions and corrections leave the quarantine on the next build.
  - Stores a snapshot of the triggered rules per source system (trend in the app).
-#}
{% macro register_release() %}

    {%- set ops = ops_schema() -%}
    {%- set threshold = var('quarantine_threshold_pct', 1.0) | float -%}

    {# ---- OPS objects ---- #}
    {% do create_ops_tables() %}

    {# ---- reporting date and version ---- #}
    {%- set rd = run_query("select to_varchar(" ~ reporting_date() ~ ", 'YYYY-MM-DD')").rows[0][0] -%}

    {%- set finals = run_query("select count(*) from " ~ ops ~ ".releases
                                where reporting_date = '" ~ rd ~ "' and status = 'FINAL'").rows[0][0] -%}
    {% if finals | int > 0 %}
        {{ exceptions.raise_compiler_error("Reporting date " ~ rd ~ " is already FINAL. No new release is allowed for it.") }}
    {% endif %}

    {%- set version = run_query("select coalesce(max(version), 0) + 1 from " ~ ops ~ ".releases
                                 where reporting_date = '" ~ rd ~ "'").rows[0][0] | int -%}
    {%- set release_id = rd ~ '_v' ~ version -%}

    {# ---- figures ---- #}
    {%- set m = run_query("
        select
            (select count(*) from " ~ ref('int_contracts_corrected') ~ "),
            (select count(*) from " ~ ref('int_contracts_valid') ~ "),
            (select count(distinct q.item_key)
               from " ~ ref('int_dq_quarantine') ~ " q
              where not exists (
                    select 1 from " ~ source('ops', 'dq_decisions') ~ " d
                     where d.item_key = q.item_key
                       and d.decision_type = 'TICKET'
                       and d.status = 'APPROVED'))
    ").rows[0] -%}
    {%- set total = m[0] | int -%}
    {%- set quarantined = total - (m[1] | int) -%}
    {%- set open_items = m[2] | int -%}
    {%- set share = ((quarantined / total * 100) if total > 0 else 0) | round(4) -%}

    {%- if share > threshold -%}
        {%- set status = 'BLOCKED' -%}
        {%- set gate = 'quarantine share ' ~ share ~ ' % above threshold ' ~ threshold ~ ' %' -%}
    {%- elif open_items == 0 -%}
        {%- set status = 'FINAL' -%}
        {%- set gate = 'passed, all items decided: quarantine share ' ~ share ~ ' % within threshold ' ~ threshold ~ ' %' -%}
    {%- else -%}
        {%- set status = 'PRELIMINARY' -%}
        {%- set gate = 'passed: quarantine share ' ~ share ~ ' % within threshold ' ~ threshold ~ ' %' -%}
    {%- endif -%}

    {# ---- write release ---- #}
    {% do run_query("
        insert into " ~ ops ~ ".releases
            (release_id, reporting_date, version, status, contracts_total, contracts_quarantined,
             quarantine_share_pct, threshold_pct, open_items, gate_result,
             published_at, published_by, finalised_at, finalised_by, dbt_invocation_id)
        select '" ~ release_id ~ "', '" ~ rd ~ "', " ~ version ~ ", '" ~ status ~ "', "
               ~ total ~ ", " ~ quarantined ~ ", " ~ share ~ ", " ~ threshold ~ ", " ~ open_items ~ ", '"
               ~ gate ~ "', current_timestamp()::timestamp_ntz, current_user(), "
               ~ ("current_timestamp()::timestamp_ntz, current_user()" if status == 'FINAL' else "null, null")
               ~ ", '" ~ invocation_id ~ "'") %}

    {# ---- snapshot of triggered rules ---- #}
    {% do run_query("
        insert into " ~ ops ~ ".release_dq_snapshot
        with failures as (
            select * from " ~ ref('int_dq_contract_failures') ~ "
            union all
            select * from " ~ ref('int_dq_cashflow_failures') ~ "
        ),
        per_source as (
            select source_system, count(*) as contracts
            from " ~ ref('int_contracts_corrected') ~ "
            group by 1
        )
        select
            '" ~ release_id ~ "', '" ~ rd ~ "',
            f.rule_id, r.record_type, r.action, f.source_system,
            count(distinct coalesce(f.contract_id || '|' || f.source_system, f.record_id)),
            count(distinct case when f.record_type = 'cashflow' then f.record_id end),
            round(count(distinct coalesce(f.contract_id || '|' || f.source_system, f.record_id)) * 100.0
                  / nullif(max(p.contracts), 0), 4),
            current_timestamp()::timestamp_ntz
        from failures f
        join " ~ ref('dq_rules') ~ " r on f.rule_id = r.rule_id
        left join per_source p on f.source_system = p.source_system
        group by f.rule_id, r.record_type, r.action, f.source_system") %}

    {{ log("Registered release " ~ release_id ~ " | status " ~ status ~ " | quarantine share "
           ~ share ~ " % | open items " ~ open_items, info=True) }}

{% endmacro %}
