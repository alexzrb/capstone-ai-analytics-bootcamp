{#-
  Failure query for an allowed-values rule: returns every contract whose value
  in `column` does not exist in the reference seed. NULL values are not checked
  here (mandatory-field rules handle them).

  Output columns (same for every rule, so results can be combined with union all):
    reporting_date, record_type, record_id, contract_id, source_system,
    rule_id, column_name, failed_value
-#}
{% macro dq_allowed_values(rule_id, column, seed, model='int_contracts_corrected') %}
    select
        m.reporting_date,
        'contract'                               as record_type,
        m.contract_id || '|' || m.source_system  as record_id,
        m.contract_id,
        m.source_system,
        '{{ rule_id }}'                          as rule_id,
        '{{ column }}'                           as column_name,
        to_varchar(m.{{ column }})               as failed_value
    from {{ ref(model) }} as m
    left join {{ ref(seed) }} as s
        on m.{{ column }} = s.{{ column }}
    where m.{{ column }} is not null
      and s.{{ column }} is null
{% endmacro %}
