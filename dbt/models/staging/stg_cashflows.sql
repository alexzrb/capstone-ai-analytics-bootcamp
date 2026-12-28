{#-
  Staging model for the scheduled cash flows.
  Expected grain: one row per contract x source system x cash-flow date
  (checked by tests/assert_stg_cashflows_unique_grain.sql). Because several
  cash flows can fall on the same date, cash_flow_seq numbers them per date,
  so every row has a unique key.
  Only renaming, trimming and type conversion; no business logic.
  The raw date and amount text is kept so data-quality findings can show it.
  Raw columns keep the case of the CSV header, so they are quoted.
-#}

with source as (

    select * from {{ source('raw', 'capstone_raw_cashflows') }}

),

renamed as (

    select
        -- load metadata
        {{ reporting_date() }}                                             as reporting_date,

        -- keys
        trim("CMSContractNumber")                                          as contract_id,
        trim("SourceSystem")                                               as source_system,

        -- date
        try_to_date(trim("CashFlowDate"), '{{ var("raw_date_format") }}')  as cash_flow_date,

        -- amount
        {{ parse_decimal('"CashFlowAmount"') }}                            as cash_flow_amount,

        -- raw text as delivered (for data-quality findings)
        "CashFlowDate"                                                     as cash_flow_date_raw,
        "CashFlowAmount"                                                   as cash_flow_amount_raw

    from source

),

numbered as (

    select
        *,
        row_number() over (
            partition by contract_id, source_system, cash_flow_date
            order by cash_flow_amount, cash_flow_amount_raw
        )                                                                  as cash_flow_seq
    from renamed

)

select * from numbered
