-- Corrections may change values but never add or remove rows.
-- Fails if a corrected model has a different row count than its staging model.
with counts as (
    select 'contracts' as entity,
           (select count(*) from {{ ref('stg_contracts') }})            as staging_rows,
           (select count(*) from {{ ref('int_contracts_corrected') }})  as corrected_rows
    union all
    select 'cashflows',
           (select count(*) from {{ ref('stg_cashflows') }}),
           (select count(*) from {{ ref('int_cashflows_corrected') }})
)
select * from counts
where staging_rows <> corrected_rows
