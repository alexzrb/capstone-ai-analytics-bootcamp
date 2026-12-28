{#-
  Cash flows after applying approved data-quality corrections.
  Grain: one row per cash flow, same as stg_cashflows.

  For now a pass-through. In feature 09 the approved rows of OPS.DQ_CORRECTIONS
  will be applied here as an overlay (column value replaced, raw data untouched).
  Corrections change values only; they never add or remove rows.
-#}

select * from {{ ref('stg_cashflows') }}
