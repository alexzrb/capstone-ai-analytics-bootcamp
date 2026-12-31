{#-
  Key of a contract as used for decisions and propagation:
  contract_id|source_system, or the record_id when the key is incomplete
  (e.g. '<missing>|CMS1' for a contract without a contract number).
-#}
{% macro contract_key(prefix='') -%}
    coalesce({{ prefix }}contract_id || '|' || {{ prefix }}source_system, {{ prefix }}record_id)
{%- endmacro %}
