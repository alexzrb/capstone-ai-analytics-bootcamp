{#-
  Staging model for contracts.
  Grain: one row per contract (contract_id x source_system).
  1:1 with the source: only renaming to generic snake_case, trimming and
  type conversion. Codes stay codes (labels come later from seeds).
  Raw columns keep the case of the CSV header, so they are quoted.
-#}

with source as (

    select * from {{ source('raw', 'capstone_raw_contracts') }}

),

renamed as (

    select
        -- load metadata
        {{ reporting_date() }}                                                as reporting_date,

        -- keys
        trim("CMSContractNumber")                                             as contract_id,
        trim("SourceSystem")                                                  as source_system,
        trim("CustomerNumber")                                                as customer_id,
        trim("CustomerGroupNumber")                                           as customer_group_id,
        trim("Dealer")                                                        as dealer_id,

        -- contract attributes
        upper(trim("Status"))                                                 as contract_status_code,
        upper(trim("FinancialProductGroup"))                                  as financial_product_group_code,
        upper(trim("ABSCode"))                                                as securitisation_code,
        upper(trim("Campaign"))                                               as campaign_code,
        upper(trim("ContractCurrency"))                                       as currency_code,

        -- dates
        try_to_date(trim("StartDate"), '{{ var("raw_date_format") }}')        as start_date,
        try_to_date(trim("EndDate"), '{{ var("raw_date_format") }}')          as end_date,
        try_to_date(trim("AcquisitionDate"), '{{ var("raw_date_format") }}')  as acquisition_date,

        -- amounts
        {{ parse_decimal('"SalesPrice"') }}                                   as sales_price,
        {{ parse_decimal('"DownPayment"') }}                                  as down_payment,
        {{ parse_decimal('"BalloonRV"') }}                                    as balloon_residual_value,
        {{ parse_decimal('"Commission"') }}                                   as commission,
        {{ parse_decimal('"Fee"') }}                                          as fee,
        {{ parse_decimal('"IDC"') }}                                          as initial_direct_costs,
        {{ parse_decimal('"Subsidy"') }}                                      as subsidy,
        {{ parse_decimal('"NBVLocalCMS"') }}                                  as net_book_value,
        {{ parse_decimal('"DelinquentAmount"') }}                             as delinquent_amount,

        -- rates and risk parameters
        {{ parse_decimal('"CMSIR"', 6) }}                                     as customer_rate,
        {{ parse_decimal('"PD"', 6) }}                                        as probability_of_default,
        {{ parse_decimal('"LGD"', 6) }}                                       as loss_given_default,
        upper(trim("Rating"))                                                 as rating_code,
        {{ parse_decimal('"Scoring"', 4) }}                                   as score,
        trim("RModelScorecard")                                               as risk_scorecard,
        trim("RModelScorecardVersion")                                        as risk_scorecard_version,

        -- delinquency and restructuring
        try_to_number(trim("DelinquentDaysContract"))::integer                as delinquent_days,
        try_to_number(trim("NumberRestructurings"))::integer                  as number_of_restructurings,

        -- flags (kept as codes until the raw values are confirmed)
        upper(trim("RestructuringFlag"))                                      as restructuring_flag,
        upper(trim("TriggeringEventFlag"))                                    as triggering_event_flag,
        upper(trim("RVGuaranteeFlag"))                                        as rv_guarantee_flag,

        -- borrower
        upper(trim("BorrowerType"))                                           as borrower_type_code,
        upper(trim("BorrowerCountry"))                                        as borrower_country_code,

        -- vehicle / asset
        upper(trim("VIN"))                                                    as vin,
        upper(trim("Brand"))                                                  as brand_code,
        upper(trim("AssetTypeSegment"))                                       as asset_type_segment_code,
        upper(trim("NewUsed"))                                                as new_used_code,
        try_to_date(trim("AssetModelDate"), '{{ var("raw_date_format") }}')   as asset_model_date,
        {{ parse_decimal('"ListPrice"') }}                                    as list_price

    from source

)

select * from renamed
