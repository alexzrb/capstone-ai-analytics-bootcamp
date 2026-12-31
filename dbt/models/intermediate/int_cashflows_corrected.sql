{#-
  Cash flows after applying approved data-quality corrections.
  Grain: one row per cash flow, same as stg_cashflows.

  For now a pass-through: corrections are implemented for contract columns only.
  Cash-flow findings (F01, F02) are decided as exception or ticket.
  Corrections change values only; they never add or remove rows.
-#}

select * from {{ ref('stg_cashflows') }}
