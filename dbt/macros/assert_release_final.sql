{#-
  Publish guard (feature 04, WAP): stops the build of a published model unless the
  current reporting date has a FINAL release in OPS.RELEASES. A stopped build leaves
  the existing mart tables unchanged, so only FINAL data is ever published.
  Used as pre-hook of the models tagged `published`.
-#}
{% macro assert_release_final() %}
    {%- if execute -%}
        {%- set rd = run_query("select to_varchar(" ~ reporting_date() ~ ", 'YYYY-MM-DD')").rows[0][0] -%}
        {%- set finals = run_query("select count(*) from " ~ ops_schema() ~ ".releases
                                    where reporting_date = '" ~ rd ~ "' and status = 'FINAL'").rows[0][0] -%}
        {%- if finals | int == 0 -%}
            {{ exceptions.raise_compiler_error(
                "Publish refused: reporting date " ~ rd ~ " has no FINAL release. "
                ~ "Decide the open items, dbt build, dbt run-operation register_release, then publish again.") }}
        {%- endif -%}
    {%- endif -%}
    select 1
{% endmacro %}
