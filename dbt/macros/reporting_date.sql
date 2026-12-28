{#-
  Returns the reporting date of the current run as a Snowflake DATE.

  Where the value comes from (first match wins):
    1. dbt variable, per run:   dbt build --vars "{reporting_date: 2026-12-31}"
    2. environment variable DBT_REPORTING_DATE, e.g. in dbt/.env
       (also read by the dbt VS Code extension)
  Format: YYYY-MM-DD. If neither is set, the run stops with a clear error.
  (Later the value will come from OPS.LOAD_CONTROL.)
-#}
{% macro reporting_date() %}
    {%- set rd = var('reporting_date', env_var('DBT_REPORTING_DATE', '')) -%}
    {%- if execute and (rd is none or rd | string | trim == '') -%}
        {{ exceptions.raise_compiler_error(
            "Missing reporting date. Set DBT_REPORTING_DATE in dbt/.env or run e.g.: dbt build --vars \"{reporting_date: 2026-12-31}\""
        ) }}
    {%- endif -%}
    to_date('{{ rd }}', 'YYYY-MM-DD')
{%- endmacro %}
