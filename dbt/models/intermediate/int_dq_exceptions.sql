{#-
  Approved data-quality exceptions: a record is accepted as valid despite
  breaking a rule (one-off false positive, decided by a person).
  Grain: one row per record x rule.

  For now an empty placeholder with the final structure. Later it reads the
  approved rows from OPS.DQ_EXCEPTIONS, written by the Streamlit app.
-#}

select
    null::varchar        as record_id,
    null::varchar        as rule_id,
    null::varchar        as reason,
    null::varchar        as approved_by,
    null::timestamp_ntz  as approved_at,
    null::date           as valid_until
where false
